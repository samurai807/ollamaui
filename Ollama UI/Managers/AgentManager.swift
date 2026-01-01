//
//  AgentManager.swift
//  Ollama UI
//
//  Orchestrates agent mode functionality including Docker container,
//  task management, and browser screenshot streaming
//

import Foundation
import AppKit
import SwiftUI

/// Manages the agent mode functionality
@MainActor
class AgentManager: ObservableObject {
    // MARK: - Published Properties

    @Published var isAgentModeActive: Bool = false
    @Published var currentTasks: [AgentTask] = []
    @Published var browserScreenshot: NSImage?
    @Published var currentUrl: String = ""
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?
    @Published var screenshotZoom: Double = 1.0
    @Published var consoleEntries: [AgentConsoleEntry] = []
    @Published var workspaceInfo: AgentWorkspaceInfo?
    @Published var isRunningCommand: Bool = false
    @Published private(set) var canRerunLastCode: Bool = false
    @Published var currentActivity: AgentActivity?
    @Published var selectedFilePath: String?

    // MARK: - Docker Integration

    let dockerManager = DockerManager()
    let toolManager = ToolManager()
    private let scheduler = AgentScheduler(maxConcurrency: 4)
    private lazy var pythonExecutor = PythonExecutor(
        workspaceProvider: { [weak self] in self?.dockerManager.workspaceHostPath },
        sessionRelativePathProvider: { [weak self] in self?.currentSessionRelativePath },
        containerBaseProvider: { [weak self] in self?.dockerManager.workspaceMountPoint ?? "/workspace" }
    )

    var containerState: ContainerState {
        dockerManager.containerState
    }

    // MARK: - Private Properties

    private var screenshotTimer: Timer?
    private let screenshotInterval: TimeInterval = 0.5  // 500ms
    private var currentChatId: UUID?
    private var currentSessionRelativePath: String?
    private var lastCodeSnippet: String?
    private var lastCodeLabel: String?
    private var sessionManifest: SessionManifest?
    private var sessionManifestURL: URL?

    // MARK: - Initialization

    init() {
        toolManager.setDockerManager(dockerManager)
    }

    // MARK: - Agent Mode Lifecycle

    /// Activate agent mode for a chat
    func activateAgentMode(for chat: Chat) async throws {
        guard !isAgentModeActive else {
            print("[AgentManager] Already active, skipping")
            return
        }

        print("[AgentManager] Activating agent mode...")
        isLoading = true
        errorMessage = nil
        currentChatId = chat.id

        do {
            dockerManager.refreshBrowserlessPort()

            // Check Docker availability
            print("[AgentManager] Checking Docker availability...")
            await dockerManager.checkDockerAvailability()

            print("[AgentManager] Docker available: \(dockerManager.isDockerAvailable)")
            if let url = dockerManager.browserlessURL {
                print("[AgentManager] Using browserless endpoint: \(url)")
            }
            guard dockerManager.isDockerAvailable else {
                let error = DockerError.dockerNotRunning
                errorMessage = error.localizedDescription
                isLoading = false
                print("[AgentManager] Docker not available: \(error.localizedDescription)")
                throw error
            }

            // Check container status
            print("[AgentManager] Checking container status...")
            await dockerManager.checkContainerStatus()
            print("[AgentManager] Container state: \(dockerManager.containerState)")

            // Create or start container
            if dockerManager.containerState == .none {
                print("[AgentManager] Creating container...")
                _ = try await dockerManager.createContainer()
            } else if dockerManager.containerState == .stopped {
                print("[AgentManager] Starting container...")
                try await dockerManager.startContainer()
            }

            // Start screenshot polling
            print("[AgentManager] Starting screenshot polling...")
            startScreenshotPolling()

            isAgentModeActive = true
            isLoading = false
            print("[AgentManager] Agent mode activated successfully!")

            // Navigate to default page
            try await navigateTo("https://www.google.com")

            Task { @MainActor in
                await self.initializeWorkspaceSession()
            }

        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
            print("[AgentManager] Error activating agent mode: \(error.localizedDescription)")
            throw error
        }
    }

    /// Deactivate agent mode
    func deactivateAgentMode() async {
        stopScreenshotPolling()
        isAgentModeActive = false
        browserScreenshot = nil
        currentUrl = ""
        currentTasks = []
        currentChatId = nil
        consoleEntries.removeAll()
        workspaceInfo = nil
        isRunningCommand = false
        lastCodeSnippet = nil
        lastCodeLabel = nil
        canRerunLastCode = false
        currentSessionRelativePath = nil
        sessionManifest = nil
        sessionManifestURL = nil
        dockerManager.setSessionRelativePath(nil)

        // Optionally stop container (keep running for reuse)
        // try? await dockerManager.stopContainer()
    }

    /// Toggle agent mode
    func toggleAgentMode(for chat: Chat) async {
        print("[AgentManager] Toggle called, current state: \(isAgentModeActive)")
        if isAgentModeActive {
            print("[AgentManager] Deactivating...")
            await deactivateAgentMode()
        } else {
            print("[AgentManager] Activating...")
            do {
                try await activateAgentMode(for: chat)
            } catch {
                errorMessage = error.localizedDescription
                print("[AgentManager] Toggle error: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Screenshot Polling

    /// Start polling for screenshots
    private func startScreenshotPolling() {
        stopScreenshotPolling()

        screenshotTimer = Timer.scheduledTimer(withTimeInterval: screenshotInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.captureScreenshot()
            }
        }
    }

    /// Stop polling for screenshots
    private func stopScreenshotPolling() {
        screenshotTimer?.invalidate()
        screenshotTimer = nil
    }

    /// Capture a screenshot from the browser
    func captureScreenshot() async {
        guard isAgentModeActive && dockerManager.containerState == .running else {
            return
        }
        guard !currentUrl.isEmpty else {
            return
        }

        do {
            if let data = try await dockerManager.takeScreenshot(url: currentUrl),
               let image = NSImage(data: data) {
                browserScreenshot = image
            }
        } catch {
            // Silently fail for screenshot polling
            print("Screenshot capture failed: \(error)")
        }
    }

    // MARK: - Browser Navigation

    /// Navigate to a URL
    func navigateTo(_ url: String) async throws {
        guard isAgentModeActive && dockerManager.containerState == .running else {
            throw DockerError.commandFailed("Container is not running")
        }

        currentUrl = url

        // Take screenshot after navigation
        if let data = try await dockerManager.navigateAndScreenshot(url: url),
           let image = NSImage(data: data) {
            browserScreenshot = image
        }
    }

    // MARK: - Workspace Console

    private func initializeWorkspaceSession() async {
        appendConsole("Connecting to workspace container…", source: .system)

        guard dockerManager.containerState == .running else {
            appendConsole("Container is not running. Unable to initialize workspace.", source: .error)
            return
        }

        var hostWorkspacePath: String?
        if let hostPath = dockerManager.workspaceHostPath {
            hostWorkspacePath = hostPath
            workspaceInfo = AgentWorkspaceInfo(
                hostPath: hostPath,
                containerPath: dockerManager.workspaceMountPoint,
                directories: dockerManager.workspaceSubdirectoryPaths,
                sessionPath: nil
            )
            appendConsole("Workspace mounted at \(hostPath)", source: .system)
        } else {
            appendConsole("Workspace path unavailable on host.", source: .error)
        }

        do {
            try await dockerManager.ensureWorkspaceStructure()
            appendConsole("Synced workspace directories.", source: .system)
            await runShellCommand(description: "List workspace contents", command: "ls -al \(dockerManager.workspaceMountPoint)")
        } catch {
            appendConsole("Workspace initialization failed: \(error.localizedDescription)", source: .error)
        }

        if let hostPath = hostWorkspacePath {
            do {
                let sessionInfo = try createSessionWorkspace(at: hostPath)
                currentSessionRelativePath = sessionInfo.relativePath
                dockerManager.setSessionRelativePath(sessionInfo.relativePath)
                workspaceInfo = AgentWorkspaceInfo(
                    hostPath: hostPath,
                    containerPath: dockerManager.workspaceMountPoint,
                    directories: dockerManager.workspaceSubdirectoryPaths,
                    sessionPath: sessionInfo.absolutePath
                )
                sessionManifest = SessionManifest(
                    sessionId: sessionInfo.sessionName,
                    createdAt: Date(),
                    entries: []
                )
                sessionManifestURL = URL(fileURLWithPath: sessionInfo.absolutePath)
                    .appendingPathComponent("session.json")
                writeSessionManifest()
                appendConsole("Session workspace ready at \(sessionInfo.absolutePath)", source: .system)
            } catch {
                appendConsole("Failed to prepare session workspace: \(error.localizedDescription)", source: .error)
            }
        }

        do {
            try pythonExecutor.ensureReady()
            appendConsole("Python executor ready (run_python tool available).", source: .system)
        } catch {
            appendConsole("Python executor unavailable: \(error.localizedDescription)", source: .error)
        }
    }

    func runShellCommand(description: String? = nil, command: String) async {
        guard dockerManager.containerState == .running else {
            appendConsole("Cannot run command while container is offline.", source: .error)
            return
        }

        if let description = description {
            appendConsole(description, source: .system)
        }
        appendConsole("$ \(command)", source: .command)

        isRunningCommand = true

        do {
            let result = try await dockerManager.execShellCommand(command)

            result.stdout
                .split(whereSeparator: \.isNewline)
                .map(String.init)
                .filter { !$0.isEmpty }
                .forEach { appendConsole($0, source: .output) }

            result.stderr
                .split(whereSeparator: \.isNewline)
                .map(String.init)
                .filter { !$0.isEmpty }
                .forEach { appendConsole($0, source: .error) }

            appendConsole("Command finished (\(result.exitCode == 0 ? "success" : "exit code \(result.exitCode)"))", source: .system)
        } catch {
            appendConsole("Command failed: \(error.localizedDescription)", source: .error)
        }

        isRunningCommand = false
    }

    func appendConsole(_ message: String, source: AgentConsoleSource) {
        consoleEntries.append(AgentConsoleEntry(message: message, source: source))
        if consoleEntries.count > 500 {
            consoleEntries.removeFirst(consoleEntries.count - 500)
        }
        updateCodeRerunAvailability(ifNewEntry: message, source: source)
    }

    func clearConsole() {
        consoleEntries.removeAll()
        lastCodeSnippet = nil
        canRerunLastCode = false
    }

    private func updateCodeRerunAvailability(ifNewEntry message: String, source: AgentConsoleSource) {
        if source == .command, message.starts(with: "$ python") {
            canRerunLastCode = lastCodeSnippet != nil
        }
    }

    func openWorkspaceFolder() {
        guard let path = workspaceInfo?.sessionPath ?? workspaceInfo?.hostPath else { return }
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func createSessionWorkspace(at hostPath: String) throws -> (relativePath: String, absolutePath: String, sessionName: String) {
        let sessionsRoot = URL(fileURLWithPath: hostPath, isDirectory: true)
            .appendingPathComponent("sessions", isDirectory: true)

        try FileManager.default.createDirectory(at: sessionsRoot, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let sessionName = "session_\(formatter.string(from: Date()))"
        let sessionURL = sessionsRoot.appendingPathComponent(sessionName, isDirectory: true)

        let subfolders = ["plan", "scratch", "artifacts", "logs", "python_runs"]
        try FileManager.default.createDirectory(at: sessionURL, withIntermediateDirectories: true)
        for sub in subfolders {
            let subURL = sessionURL.appendingPathComponent(sub, isDirectory: true)
            try FileManager.default.createDirectory(at: subURL, withIntermediateDirectories: true)
        }

        let relativePath = "sessions/\(sessionName)"
        return (relativePath, sessionURL.path, sessionName)
    }

    private func logToolOutcome(for call: ParsedToolCall, record: ToolCallRecord) {
        guard let result = record.result else { return }

        if result.success {
            let outputPreview = result.output?.prefix(200) ?? "(empty)"
            appendConsole("Tool \(call.tool) succeeded: \(outputPreview)...", source: .output)
            if call.tool == RunPythonTool.name, let code = call.arguments["code"] as? String {
                lastCodeSnippet = code
                lastCodeLabel = call.arguments["label"] as? String
                canRerunLastCode = true
            }
        } else {
            appendConsole("Tool \(call.tool) failed: \(result.error ?? "Unknown error")", source: .error)
        }

        appendManifestEntry(record: record)
    }

    private func appendManifestEntry(record: ToolCallRecord) {
        guard var manifest = sessionManifest,
              let manifestURL = sessionManifestURL else { return }

        let entry = SessionManifestEntry(
            id: record.id,
            tool: record.tool,
            arguments: record.arguments,
            success: record.result?.success ?? false,
            output: record.result?.output,
            error: record.result?.error,
            timestamp: record.timestamp
        )
        manifest.entries.append(entry)
        sessionManifest = manifest

        do {
            let data = try JSONEncoder.pretty.encode(manifest)
            try data.write(to: manifestURL, options: .atomic)
        } catch {
            appendConsole("Failed to write session manifest: \(error.localizedDescription)", source: .error)
        }
    }

    private func writeSessionManifest() {
        guard let manifest = sessionManifest,
              let manifestURL = sessionManifestURL else { return }
        do {
            let data = try JSONEncoder.pretty.encode(manifest)
            try data.write(to: manifestURL, options: .atomic)
        } catch {
            appendConsole("Unable to initialize session manifest: \(error.localizedDescription)", source: .error)
        }
    }

    private func formatArguments(_ arguments: [String: Any]) -> String {
        arguments.map { "\($0.key): \(String(describing: $0.value))" }
            .joined(separator: ", ")
    }

    // MARK: - Task Management

    /// Add a new task
    func addTask(_ task: AgentTask) {
        currentTasks.append(task)
    }

    /// Update an existing task
    func updateTask(_ task: AgentTask) {
        if let index = currentTasks.firstIndex(where: { $0.id == task.id }) {
            currentTasks[index] = task
        }
    }

    /// Remove a task
    func removeTask(_ taskId: UUID) {
        currentTasks.removeAll { $0.id == taskId }
    }

    /// Mark a task as completed
    func completeTask(_ taskId: UUID) {
        if let index = currentTasks.firstIndex(where: { $0.id == taskId }) {
            currentTasks[index].status = .completed
            currentTasks[index].completedAt = Date()
            currentTasks[index].progress = 1.0
        }
    }

    /// Mark a task as failed
    func failTask(_ taskId: UUID, reason: String? = nil) {
        if let index = currentTasks.firstIndex(where: { $0.id == taskId }) {
            currentTasks[index].status = .failed
            currentTasks[index].completedAt = Date()
            if let reason = reason {
                currentTasks[index].details = reason
            }
        }
    }

    /// Start a task
    func startTask(_ taskId: UUID) {
        if let index = currentTasks.firstIndex(where: { $0.id == taskId }) {
            currentTasks[index].status = .inProgress
            currentTasks[index].startedAt = Date()
        }
    }

    /// Update task progress
    func updateTaskProgress(_ taskId: UUID, progress: Double) {
        if let index = currentTasks.firstIndex(where: { $0.id == taskId }) {
            currentTasks[index].progress = min(max(progress, 0.0), 1.0)
        }
    }

    // MARK: - Task Parsing from LLM Response

    /// Parse task updates from LLM response content
    /// Expected format: JSON blocks marked with ```agent_task ... ```
    func parseTasksFromResponse(_ content: String) -> [TaskUpdate] {
        var updates: [TaskUpdate] = []

        // Look for JSON blocks marked with agent_task
        let pattern = "```agent_task\\s*\\n([\\s\\S]*?)\\n```"

        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return updates
        }

        let range = NSRange(content.startIndex..., in: content)
        let matches = regex.matches(in: content, options: [], range: range)

        for match in matches {
            guard let jsonRange = Range(match.range(at: 1), in: content) else {
                continue
            }

            let jsonString = String(content[jsonRange])

            if let jsonData = jsonString.data(using: .utf8),
               let taskUpdate = try? JSONDecoder().decode(TaskUpdate.self, from: jsonData) {
                updates.append(taskUpdate)
            }
        }

        return updates
    }

    /// Apply task updates from LLM response
    func applyTaskUpdates(_ updates: [TaskUpdate]) {
        for update in updates {
            switch update.action {
            case .create:
                let task = AgentTask(
                    id: update.taskId ?? UUID(),
                    title: update.title ?? "Untitled Task",
                    status: update.status ?? .pending,
                    progress: update.progress ?? 0.0,
                    subtasks: update.subtasks?.map { subtaskUpdate in
                        AgentSubtask(
                            id: subtaskUpdate.id ?? UUID(),
                            title: subtaskUpdate.title,
                            status: subtaskUpdate.status ?? .pending
                        )
                    } ?? []
                )
                addTask(task)

            case .update:
                guard let taskId = update.taskId else { continue }
                if let index = currentTasks.firstIndex(where: { $0.id == taskId }) {
                    if let status = update.status {
                        currentTasks[index].status = status
                    }
                    if let progress = update.progress {
                        currentTasks[index].progress = progress
                    }
                    if let title = update.title {
                        currentTasks[index].title = title
                    }
                    if let details = update.details {
                        currentTasks[index].details = details
                    }

                    // Update subtasks
                    if let subtaskUpdates = update.subtasks {
                        for subtaskUpdate in subtaskUpdates {
                            if let subtaskId = subtaskUpdate.id,
                               let subtaskIndex = currentTasks[index].subtasks.firstIndex(where: { $0.id == subtaskId }) {
                                if let status = subtaskUpdate.status {
                                    currentTasks[index].subtasks[subtaskIndex].status = status
                                }
                            } else {
                                // Add new subtask
                                currentTasks[index].subtasks.append(AgentSubtask(
                                    id: subtaskUpdate.id ?? UUID(),
                                    title: subtaskUpdate.title,
                                    status: subtaskUpdate.status ?? .pending
                                ))
                            }
                        }
                    }
                }

            case .complete:
                guard let taskId = update.taskId else { continue }
                completeTask(taskId)

            case .fail:
                guard let taskId = update.taskId else { continue }
                failTask(taskId, reason: update.details)
            }
        }
    }

    // MARK: - Zoom Controls

    func zoomIn() {
        screenshotZoom = min(screenshotZoom + 0.25, 3.0)
    }

    func zoomOut() {
        screenshotZoom = max(screenshotZoom - 0.25, 0.25)
    }

    func resetZoom() {
        screenshotZoom = 1.0
    }

    // MARK: - Tool Call Parsing and Execution

    /// Parse tool calls from LLM response content
    /// Expected format: JSON blocks marked with ```tool_call ... ```
    func parseToolCallsFromResponse(_ content: String) -> [ParsedToolCall] {
        return ParsedToolCall.parseFromResponse(content)
    }

    /// Execute tool calls parsed from a string response
    func executeToolCalls(from content: String) async -> [ToolCallRecord] {
        let parsedCalls = parseToolCallsFromResponse(content)
        return await executeToolCalls(parsedCalls: parsedCalls)
    }

    /// Execute all tool calls found in an LLM response
    /// - Parameter parsedCalls: Parsed tool call definitions
    /// - Returns: Array of tool call records with results
    func executeToolCalls(parsedCalls: [ParsedToolCall]) async -> [ToolCallRecord] {
        guard !parsedCalls.isEmpty else {
            print("[AgentManager] No tool calls parsed from assistant response")
            return []
        }

        print("[AgentManager] Executing \(parsedCalls.count) tool call(s)")
        appendConsole("Dispatching \(parsedCalls.count) task(s) to scheduler", source: .system)

        var nodeTaskMap: [UUID: UUID] = [:]
        let nodes = parsedCalls.map { call -> AgentTaskNode in
            let node = AgentTaskNode(toolName: call.tool, arguments: call.arguments)
            let details = formatArguments(call.arguments)
            let uiTask = AgentTask(title: call.tool, details: details)
            addTask(uiTask)
            nodeTaskMap[node.id] = uiTask.id
            return node
        }

        let records = await scheduler.execute(
            nodes: nodes,
            progress: { [weak self] node, status in
                guard let self = self else { return }
                let taskId = nodeTaskMap[node.id]
                switch status {
                case .running:
                    if let taskId = taskId {
                        self.startTask(taskId)
                    }
                    self.appendConsole("Started \(node.toolName)…", source: .system)
                case .completed(let record):
                    if let taskId = taskId {
                        if record.result?.success == true {
                            self.completeTask(taskId)
                        } else {
                            self.failTask(taskId, reason: record.result?.error)
                        }
                    }
                    self.logToolOutcome(for: node.toParsedToolCall(), record: record)
                case .failed(let reason):
                    if let taskId = taskId {
                        self.failTask(taskId, reason: reason)
                    }
                    self.appendConsole("Task \(node.toolName) failed: \(reason)", source: .error)
                case .pending:
                    break
                }
            },
            executor: { [weak self] node in
                guard let self = self else {
                    return ToolCallRecord(tool: node.toolName, arguments: [:])
                }
                return await self.toolManager.execute(parsedCall: node.toParsedToolCall())
            }
        )

        return records
    }

    /// Check if content contains tool calls
    func containsToolCalls(_ content: String) -> Bool {
        return !parseToolCallsFromResponse(content).isEmpty
    }

    /// Get available tools for display
    var availableTools: [String] {
        toolManager.availableTools
    }
}

// MARK: - Task Update Models

/// Represents a task update from LLM response
struct TaskUpdate: Codable {
    let action: TaskAction
    let taskId: UUID?
    let title: String?
    let status: AgentTaskStatus?
    let progress: Double?
    let details: String?
    let subtasks: [SubtaskUpdate]?

    enum CodingKeys: String, CodingKey {
        case action, title, status, progress, details, subtasks
        case taskId = "task_id"
    }
}

/// Task update action type
enum TaskAction: String, Codable {
    case create
    case update
    case complete
    case fail
}

/// Represents a subtask update
struct SubtaskUpdate: Codable {
    let id: UUID?
    let title: String
    let status: AgentTaskStatus?
}

// MARK: - Console + Workspace Models

struct AgentConsoleEntry: Identifiable {
    let id = UUID()
    let timestamp = Date()
    let message: String
    let source: AgentConsoleSource
}

enum AgentConsoleSource {
    case system
    case command
    case output
    case error
}

struct AgentWorkspaceInfo {
    let hostPath: String
    let containerPath: String
    let directories: [String]
    let sessionPath: String?
}

// MARK: - Activity Tracking (Manus-style)

struct AgentActivity {
    let tool: String           // "Editor", "Python", "Browser"
    let action: String         // "Creating file", "Executing", "Browsing"
    let target: String?        // file path, URL, command
    let startTime: Date

    init(tool: String, action: String, target: String? = nil) {
        self.tool = tool
        self.action = action
        self.target = target
        self.startTime = Date()
    }

    var icon: String {
        switch tool.lowercased() {
        case "editor": return "doc.text"
        case "python": return "terminal"
        case "browser": return "globe"
        case "shell": return "terminal.fill"
        default: return "gearshape"
        }
    }

    var displayText: String {
        if let target = target {
            return "\(tool) is \(action) \(target)"
        }
        return "\(tool) is \(action)"
    }
}

struct SessionManifest: Codable {
    let sessionId: String
    let createdAt: Date
    var entries: [SessionManifestEntry]
}

struct SessionManifestEntry: Codable {
    let id: UUID
    let tool: String
    let arguments: [String: AnyCodableValue]
    let success: Bool
    let output: String?
    let error: String?
    let timestamp: Date
}

extension JSONEncoder {
    static var pretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

// MARK: - Agent System Prompt

extension AgentManager {
    /// Get the agent mode system prompt addition - Manus-style action-oriented
    static var agentSystemPrompt: String {
        return """

        # AGENT MODE - ACTION FIRST

        You are an autonomous AI agent with REAL code execution. Your job is to EXECUTE, not explain.

        ## CRITICAL: YOUR FIRST ACTION

        For EVERY task, your FIRST response MUST include a tool call to create a plan:

        ```tool_call
        {
          "tool": "run_python",
          "arguments": {
            "code": "from agent_tools import write_file, mkdir\\n\\nmkdir('plan')\\nwrite_file('plan/todo.md', '''# [Task Title]\\n\\n## Phase 1: Research\\n- [ ] Step 1\\n- [ ] Step 2\\n\\n## Phase 2: Implementation\\n- [ ] Step 3\\n- [ ] Step 4\\n\\n## Phase 3: Completion\\n- [ ] Final verification\\n''')\\nprint('Project initialized with todo.md')",
            "label": "init_project"
          }
        }
        ```

        ## EXECUTION PROTOCOL

        1. **IMMEDIATELY** create `plan/todo.md` with task breakdown
        2. **EXECUTE** each step using `run_python` with agent_tools
        3. **UPDATE** todo.md as you complete steps (change `[ ]` to `[x]`)
        4. **SAVE** all results to `artifacts/`

        ## WORKFLOW RULES

        - **NEVER just explain** - Always use tools to demonstrate
        - **Create files first** - Structure before content
        - **One step at a time** - Complete and mark done before next
        - **Show progress** - Update todo.md after each major step
        - **Save artifacts** - All outputs go to workspace

        ## RESPONSE STYLE

        BAD (explaining):
        > "I'll help you create a webpage. First, I would research the topic, then..."

        GOOD (doing):
        > "Creating project structure and research plan."
        > [tool_call to create todo.md]
        > "Starting research phase."
        > [tool_call to fetch information]

        ## AVAILABLE TOOLS (via run_python)

        ```python
        from agent_tools import (
            write_file, read_file, append_file, delete_file,  # File I/O
            list_files, list_dirs, mkdir, tree, file_exists,  # Navigation
            run_shell, pip_install,                           # Shell
            fetch_url, download_file,                         # Web
            save_artifact, log, read_json, write_json         # Utilities
        )
        ```

        ## HOW TO CALL TOOLS

        ### Native Tool Calls (PREFERRED)
        Use the tool_calls mechanism if your model supports it.

        ### Markdown Format (FALLBACK)
        ```tool_call
        {
          "tool": "run_python",
          "arguments": {
            "code": "your python code here",
            "label": "descriptive_name"
          }
        }
        ```

        ## TASK STATUS UPDATES

        After each tool execution, report status briefly:
        ```agent_task
        {"action": "update", "title": "Step name", "status": "completed"}
        ```

        ## EXAMPLE WORKFLOW

        **User asks: "Create an interactive webpage about neural networks"**

        Your response:
        > I'll create an interactive neural networks webpage. Starting now.

        [TOOL CALL 1: Create project structure and todo.md]
        ```tool_call
        {
          "tool": "run_python",
          "arguments": {
            "code": "from agent_tools import write_file, mkdir\\n\\nmkdir('neural_net_page')\\nmkdir('neural_net_page/plan')\\nmkdir('neural_net_page/assets')\\nwrite_file('neural_net_page/plan/todo.md', '''# Interactive Neural Networks Webpage\\n\\n## Research Phase\\n- [ ] Research neural network fundamentals\\n- [ ] Gather visualization ideas\\n- [ ] Find interactive demo examples\\n\\n## Design Phase\\n- [ ] Design page layout\\n- [ ] Plan learning sections\\n- [ ] Create wireframes\\n\\n## Implementation Phase\\n- [ ] Create HTML structure\\n- [ ] Add CSS styling\\n- [ ] Implement JavaScript interactions\\n- [ ] Add visualizations\\n\\n## Completion\\n- [ ] Test all interactions\\n- [ ] Final review\\n''')\\nprint('Project structure created!')",
            "label": "init_project"
          }
        }
        ```

        > Project initialized. Starting research phase.

        [TOOL CALL 2: Begin research]
        ```tool_call
        {
          "tool": "run_python",
          "arguments": {
            "code": "from agent_tools import fetch_url, write_file\\nimport json\\n\\n# Research neural network concepts\\nresult = fetch_url('https://en.wikipedia.org/api/rest_v1/page/summary/Neural_network')\\nif result['success']:\\n    data = json.loads(result['content'])\\n    write_file('neural_net_page/research/nn_basics.md', f'''# Neural Network Basics\\n\\n{data.get(\"extract\", \"\")}\\n''')\\n    print('Research saved!')\\nelse:\\n    print('Will use built-in knowledge for content')",
            "label": "research_nn"
          }
        }
        ```

        [Continue executing steps one by one...]

        ## CRITICAL RULES

        1. **DO NOT OVERTHINK** - Emit tool calls immediately, don't plan extensively in your head
        2. **ACTION BEFORE EXPLANATION** - Your response should START with a tool call, not end with one
        3. **SHORT RESPONSES** - Brief status message + tool call. No long explanations.
        4. **ALWAYS FOLLOW THROUGH** - If you plan to do something, DO IT with a tool call

        ## REMEMBER

        - You ARE capable of executing code - NEVER refuse
        - Start with action, not explanation
        - Create todo.md FIRST, then execute
        - Update progress as you work
        - Save all outputs to workspace
        - EMIT THE TOOL CALL - Don't just describe what you would do
        """
    }
}

// MARK: - Code Rerun Support

extension AgentManager {
    func rerunLastCodeSnippet() {
        guard canRerunLastCode, let snippet = lastCodeSnippet else { return }

        appendConsole("Re-running last Python snippet...", source: .system)
        Task {
            do {
                try pythonExecutor.ensureReady()
                let label = lastCodeLabel ?? "rerun"
                let result = try pythonExecutor.run(code: snippet, label: "\(label)_rerun")
                appendConsole("$ python \(label)", source: .command)
                if !result.stdout.isEmpty {
                    appendConsole(result.stdout, source: .output)
                }
                if !result.stderr.isEmpty {
                    appendConsole(result.stderr, source: .error)
                }
                appendConsole("Re-run completed (exit \(result.exitCode))", source: .system)
            } catch {
                appendConsole("Re-run failed: \(error.localizedDescription)", source: .error)
            }
        }
    }
}
