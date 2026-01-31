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
    // MARK: - Event Stream Integration

    let eventStream = EventStreamManager.shared

    // MARK: - Session Management

    let sessionManager = SessionManager.shared

    // MARK: - Planning Integration

    let plannerManager = PlannerManager.shared

    // MARK: - Voice Browser Control

    let voiceBrowserController = VoiceBrowserController()

    // MARK: - Published Properties

    @Published var isAgentModeActive: Bool = false
    @Published var currentTasks: [AgentTask] = []
    @Published var browserScreenshot: NSImage?
    @Published var currentUrl: String = ""
    @Published var webViewUpdateTrigger: UUID = UUID()
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?
    @Published var screenshotZoom: Double = 1.0
    @Published var browserZoom: Double = 0.5
    @Published var consoleEntries: [AgentConsoleEntry] = []
    @Published var workspaceInfo: AgentWorkspaceInfo?
    @Published var isRunningCommand: Bool = false
    @Published private(set) var canRerunLastCode: Bool = false
    @Published var currentActivity: AgentActivity?
    @Published var selectedFilePath: String?

    /// The relative path of the current session folder (e.g., "sessions/session_20260106_123456")
    var activeSessionRelativePath: String? {
        currentSessionRelativePath
    }

    // MARK: - Tool Call Overlay Panel State

    @Published var toolCallHistory: [ToolCallRecord] = []
    @Published var overlayPanelPosition: CGPoint = CGPoint(x: 20, y: 20)
    @Published var overlayPanelCollapsed: Bool = false
    @Published var overlayPanelPinned: Bool = true
    private let maxToolCallHistory: Int = 100

    // MARK: - Docker Integration

    let dockerManager = DockerManager()
    let toolManager = ToolManager()
    private var modelManager: ModelManager?
    private let taskScheduler = AgentScheduler(maxConcurrency: 4)
    private lazy var pythonExecutor = PythonExecutor(
        workspaceProvider: { [weak self] in self?.dockerManager.workspaceHostPath },
        sessionRelativePathProvider: { [weak self] in self?.currentSessionRelativePath },
        containerBaseProvider: { [weak self] in self?.dockerManager.workspaceMountPoint ?? "/workspace" }
    )

    var containerState: ContainerState {
        dockerManager.containerState
    }

    /// Expose browser automation manager for direct access
    var browserManager: (any BrowserAutomationProtocol)? {
        dockerManager.browserAutomation
    }

    // MARK: - Private Properties

    private var screenshotTimer: Timer?
    private let screenshotInterval: TimeInterval = 1.0  // 1 second (was 3s) - faster UI updates
    private var isCapturingScreenshot: Bool = false  // Debounce flag to prevent request pileup
    private var isAppActive: Bool = true  // Track app foreground/background state
    private var isPreviewVisible: Bool = true  // Track if browser preview is visible
    private var healthCheckTimer: Timer?
    private let healthCheckInterval: TimeInterval = 15.0  // Check container health every 15s (was 60s)
    private let maxContainerPIDs: Int = 250  // Restart if PIDs exceed this (was 100 - Chrome normally spawns 100+ processes)
    private let maxContainerCPUPercent: Double = 90.0  // Restart if CPU exceeds this
    private var currentChatId: UUID?
    private var currentSessionRelativePath: String?
    private var lastCodeSnippet: String?
    private var lastCodeLabel: String?
    private var sessionManifest: AgentSessionManifest?
    private var sessionManifestURL: URL?
    private var blueprintCache: [String: CachedBlueprint] = [:]
    private let autoExtractInstruction = """
    Extract the essential content from the current page as JSON: include the page title, main heading (h1), first paragraph of body text, an array of other headings, an array of key links (text + url), and a concise summary.
    """
    private let autoExtractSchemaHint = "{ title: string, h1: string, firstParagraph: string, headings: array of string, links: array of { text: string, url: string }, summary: string }"
    private let autoBlueprintInstruction = """
    Generate a deterministic blueprint JSON for the current page. Capture pageClassification, pageType, pathTemplate, summary, interactionSteps, extractionMap, fallbackStrategies, and cacheKeys as described in the docs. Interaction steps must include selector strings wherever possible. Keep the JSON concise and stable.
    """
    private let autoBlueprintSchemaHint = """
    object with pageClassification (string), pageType (string), pathTemplate (string), summary (string), interactionSteps (array of { name: string, action: string, selector: string?, goal: string?, fallback: string? }), extractionMap (array of { name: string, selector: string, attribute: string?, valueType: string?, required: boolean? }), fallbackStrategies (array of string), cacheKeys (array of string)
    """

    // MARK: - Initialization

    init() {
        toolManager.setDockerManager(dockerManager)
        setupAppActivityObservers()
    }

    /// Set the ModelManager reference
    func setModelManager(_ manager: ModelManager) {
        self.modelManager = manager
        self.dockerManager.modelManager = manager
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// Set up observers for app becoming active/inactive
    private func setupAppActivityObservers() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleAppBecameActive()
            }
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleAppBecameInactive()
            }
        }
    }

    private func handleAppBecameActive() {
        guard isAgentModeActive else { return }
        isAppActive = true
        if isPreviewVisible {
            startScreenshotPolling()
        }
        startHealthCheckTimer()
    }

    private func handleAppBecameInactive() {
        isAppActive = false
        stopScreenshotPolling()
        stopHealthCheckTimer()
        // Clear screenshot to free memory when app is in background
        browserScreenshot = nil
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
            // Native WKWebView mode - skip Docker entirely (45-50% faster)
            if dockerManager.useNativeBrowser {
                print("[AgentManager] Using native WKWebView browser (no Docker needed)")
                try await dockerManager.browserAutomation.ensureConnected()
            } else {
                // Docker + Browserless mode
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

                try await dockerManager.browserAutomation.ensureConnected()
            }

            // Start screenshot polling and health monitoring
            print("[AgentManager] Starting screenshot polling and health monitoring...")
            startScreenshotPolling()
            startHealthCheckTimer()

            isAgentModeActive = true
            isLoading = false

            // Log which browser engine is active
            let browserEngine = dockerManager.useNativeBrowser ? "WKWebView (Native)" : "Docker+Browserless"
            print("[AgentManager] Agent mode activated successfully! Browser: \(browserEngine)")
            appendConsole("🌐 Browser engine: \(browserEngine)", source: .system)

            // Set up voice browser controller with browser automation
            voiceBrowserController.setBrowserAutomation(dockerManager.browserAutomation)

            // Initialize workspace BEFORE returning - tools need this ready
            await initializeWorkspaceSession()

            // Start event stream session and planner session
            if let workspacePath = dockerManager.workspaceHostPath {
                let sessionId = currentChatId ?? UUID()
                let workspaceURL = URL(fileURLWithPath: workspacePath)
                eventStream.startSession(sessionId: sessionId, workspacePath: workspaceURL)

                // Set planner session path for plan persistence
                if let sessionRelativePath = currentSessionRelativePath {
                    let sessionURL = workspaceURL.appendingPathComponent(sessionRelativePath)
                    plannerManager.setSessionPath(sessionURL)
                }

                // Create agent session for the four pillars tracking
                do {
                    let _ = try await sessionManager.createSession(
                        chatId: chat.id,
                        projectId: chat.projectId,
                        workspacePath: workspaceURL.appendingPathComponent(currentSessionRelativePath ?? "").path
                    )
                    print("[AgentManager] Agent session created successfully")
                } catch {
                    print("[AgentManager] Failed to create agent session: \(error)")
                }
            }

            // Navigate to default page (non-blocking, can happen after workspace is ready)
            Task {
                try? await navigateTo("https://www.google.com")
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
        // End event stream session
        eventStream.endSession()

        // End agent session
        do {
            try await sessionManager.endSession(status: .completed)
            print("[AgentManager] Agent session ended successfully")
        } catch {
            print("[AgentManager] Failed to end agent session: \(error)")
        }

        // Clear current plan (keep in history)
        plannerManager.clearPlan()

        stopScreenshotPolling()
        stopHealthCheckTimer()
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
        toolCallHistory.removeAll()
        overlayPanelCollapsed = false
        dockerManager.setSessionRelativePath(nil)
        await MainActor.run { dockerManager.browserAutomation.disconnect() }

        // Optionally stop container (keep running for reuse)
        // try? await dockerManager.stopContainer()
    }

    /// Clear tool call history for overlay panel
    func clearToolCallHistory() {
        toolCallHistory.removeAll()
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
        // Debounce: skip if a capture is already in progress
        guard !isCapturingScreenshot else {
            return
        }
        // Allow screenshots in native mode OR when Docker container is running
        let isBrowserReady = dockerManager.useNativeBrowser || dockerManager.containerState == .running
        guard isAgentModeActive && isBrowserReady else {
            return
        }
        guard !currentUrl.isEmpty else {
            return
        }

        isCapturingScreenshot = true
        defer { isCapturingScreenshot = false }

        do {
            if let data = try await dockerManager.browserAutomation.captureScreenshotOnly(),
               let image = NSImage(data: data) {
                browserScreenshot = image
            }
        } catch {
            // Silently fail for screenshot polling - don't spam console
        }
    }

    // MARK: - Preview Visibility Control

    /// Call when browser preview becomes visible
    func setPreviewVisible(_ visible: Bool) {
        isPreviewVisible = visible
        if visible && isAgentModeActive && isAppActive {
            startScreenshotPolling()
        } else if !visible {
            stopScreenshotPolling()
            browserScreenshot = nil  // Free memory when preview hidden
        }
    }

    // MARK: - Container Health Monitoring

    /// Start the health check timer
    private func startHealthCheckTimer() {
        stopHealthCheckTimer()
        healthCheckTimer = Timer.scheduledTimer(withTimeInterval: healthCheckInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.performHealthCheck()
            }
        }
    }

    /// Stop the health check timer
    private func stopHealthCheckTimer() {
        healthCheckTimer?.invalidate()
        healthCheckTimer = nil
    }

    private var healthCheckCount: Int = 0
    private let fullStatsCheckInterval: Int = 5  // Only do expensive docker stats every 5th check

    /// Check container health - fast HTTP ping every check, full stats only every 5th check
    private func performHealthCheck() async {
        guard isAgentModeActive && dockerManager.containerState == .running else { return }

        healthCheckCount += 1

        // Fast check: Just verify browserless is responsive via HTTP ping
        let isResponsive = await dockerManager.isContainerResponsive()

        if !isResponsive {
            print("[AgentManager] Container not responsive - restarting...")
            appendConsole("Container not responding, restarting...", source: .system)

            do {
                try await restartContainer()
                appendConsole("Container restarted successfully", source: .system)
            } catch {
                print("[AgentManager] Restart failed: \(error.localizedDescription)")
            }
            return
        }

        // Full stats check: Only every 5th check to avoid expensive docker stats command
        if healthCheckCount % fullStatsCheckInterval == 0 {
            do {
                let stats = try await getContainerStats()

                if stats.pids > maxContainerPIDs || stats.cpuPercent > maxContainerCPUPercent {
                    print("[AgentManager] Container unhealthy (PIDs: \(stats.pids), CPU: \(String(format: "%.1f", stats.cpuPercent))%) - restarting...")
                    appendConsole("Container resources high, restarting for stability...", source: .system)

                    try await restartContainer()

                    appendConsole("Container restarted successfully", source: .system)
                }
            } catch {
                print("[AgentManager] Stats check failed: \(error.localizedDescription)")
            }
        }
    }

    /// Get container resource stats (expensive - spawns docker process)
    private func getContainerStats() async throws -> (pids: Int, cpuPercent: Double) {
        let result = try await runDockerCommand(["stats", "ollama-ui-browser-sandbox", "--no-stream", "--format", "{{.PIDs}},{{.CPUPerc}}"])

        let components = result.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ",")
        guard components.count == 2 else {
            throw DockerError.commandFailed("Invalid stats format")
        }

        let pids = Int(components[0]) ?? 0
        let cpuString = components[1].replacingOccurrences(of: "%", with: "")
        let cpu = Double(cpuString) ?? 0.0

        return (pids, cpu)
    }

    /// Restart the container
    private func restartContainer() async throws {
        stopScreenshotPolling()

        let _ = try await runDockerCommand(["restart", "ollama-ui-browser-sandbox"])

        // Dynamic ready-check instead of fixed 3s sleep - polls browserless endpoint
        try await dockerManager.waitForContainerReady(timeout: 10)

        if isAppActive && isPreviewVisible {
            startScreenshotPolling()
        }
    }

    /// Run a docker command and return stdout (non-blocking via terminationHandler)
    private func runDockerCommand(_ arguments: [String]) async throws -> String {
        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            let pipe = Pipe()

            // Find docker path
            let dockerPaths = [
                "/usr/local/bin/docker",
                "/opt/homebrew/bin/docker",
                "/usr/bin/docker"
            ]

            guard let dockerPath = dockerPaths.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
                continuation.resume(throwing: DockerError.commandFailed("Docker not found"))
                return
            }

            process.executableURL = URL(fileURLWithPath: dockerPath)
            process.arguments = arguments
            process.standardOutput = pipe
            process.standardError = pipe

            // Use terminationHandler instead of waitUntilExit() for non-blocking execution
            process.terminationHandler = { terminatedProcess in
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: data, encoding: .utf8) ?? ""

                if terminatedProcess.terminationStatus == 0 {
                    continuation.resume(returning: output)
                } else {
                    continuation.resume(throwing: DockerError.commandFailed(output))
                }
            }

            do {
                try process.run()
                // Process will complete in background, terminationHandler will resume continuation
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    // MARK: - Browser Navigation

    /// Navigate to a URL
    func navigateTo(_ url: String) async throws {
        guard isAgentModeActive else {
            throw DockerError.commandFailed("Agent mode is not active")
        }

        // Set currentUrl immediately so screenshot polling doesn't skip
        currentUrl = url

        try await dockerManager.browserAutomation.ensureConnected()
        try await dockerManager.browserAutomation.navigate(to: url)

        // Trigger view update to embed the webview
        webViewUpdateTrigger = UUID()

        if let data = try await dockerManager.browserAutomation.captureScreenshotOnly(),
           let image = NSImage(data: data) {
            browserScreenshot = image

            // Persist screenshot at navigation key moment
            Task {
                let _ = try? await sessionManager.saveScreenshot(
                    image: image,
                    url: url,
                    trigger: .navigation
                )
            }
        }

        // Record browser state in session
        Task {
            try? await sessionManager.updatePerceptions { perceptions in
                perceptions.recordBrowserState(url: url)
            }
        }
    }

    /// Persist a screenshot at a key moment (navigation, tool call, etc.)
    func persistScreenshot(trigger: ScreenshotTrigger, toolCallId: UUID? = nil, annotation: String? = nil) async {
        guard let image = browserScreenshot else { return }

        let _ = try? await sessionManager.saveScreenshot(
            image: image,
            url: currentUrl.isEmpty ? nil : currentUrl,
            toolCallId: toolCallId,
            trigger: trigger,
            annotation: annotation
        )
    }

    // MARK: - Voice Input Processing

    /// Process voice input and inject browser context if needed
    /// - Parameter transcript: The voice transcription text
    /// - Returns: Processed content with browser context and optional screenshot images
    func processVoiceInput(transcript: String) async throws -> (content: String, images: [Data]?) {
        let result = try await voiceBrowserController.processVoiceCommand(transcript: transcript)
        return (result.content, result.images)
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
                sessionManifest = AgentSessionManifest(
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

    func openSessionManifest() {
        guard let manifestURL = sessionManifestURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([manifestURL])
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
            if let metadata = result.metadata {
                if let screenshotBase64 = metadata["screenshot_base64"]?.value as? String,
                   let data = Data(base64Encoded: screenshotBase64),
                   let image = NSImage(data: data) {
                    browserScreenshot = image
                }
                if let url = metadata["url"]?.value as? String {
                    currentUrl = url
                    // Trigger view update to refresh interactive browser
                    webViewUpdateTrigger = UUID()
                    // Notify voice browser controller of URL change
                    voiceBrowserController.onURLChanged(url)
                }
            }

            // Invalidate voice browser cache after browser actions
            let browserActionTools: Set<String> = [
                "browser_click", "browser_scroll_up", "browser_scroll_down",
                "browser_scroll_left", "browser_scroll_right", "browser_navigate",
                "browser_input", "browser_back", "browser_forward", "browser_refresh",
                "browser_hover", "browser_double_click", "browser_press_key"
            ]
            if browserActionTools.contains(call.tool) {
                voiceBrowserController.onBrowserActionCompleted()
            }
        } else {
            appendConsole("Tool \(call.tool) failed: \(result.error ?? "Unknown error")", source: .error)
        }

        appendManifestEntry(record: record)
    }

    private func appendManifestEntry(record: ToolCallRecord) {
        guard var manifest = sessionManifest,
              let manifestURL = sessionManifestURL else { return }

        let entry = AgentSessionManifestEntry(
            id: record.id,
            tool: record.tool,
            arguments: record.arguments,
            success: record.result?.success ?? false,
            output: record.result?.output,
            error: record.result?.error,
            timestamp: record.timestamp,
            identifier: record.identifier,
            dependsOn: record.dependsOn
        )
        manifest.entries.append(entry)
        sessionManifest = manifest

        do {
            let data = try JSONEncoder.agentPretty.encode(manifest)
            try data.write(to: manifestURL, options: .atomic)
        } catch {
            appendConsole("Failed to write session manifest: \(error.localizedDescription)", source: .error)
        }
    }

    private func writeSessionManifest() {
        guard let manifest = sessionManifest,
              let manifestURL = sessionManifestURL else { return }
        do {
            let data = try JSONEncoder.agentPretty.encode(manifest)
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

    // Browser zoom controls (affects WKWebView pageZoom)
    func browserZoomIn() {
        browserZoom = min(browserZoom + 0.1, 3.0)
        applyBrowserZoom()
    }

    func browserZoomOut() {
        browserZoom = max(browserZoom - 0.1, 0.5)
        applyBrowserZoom()
    }

    func resetBrowserZoom() {
        browserZoom = 1.0
        applyBrowserZoom()
    }

    func setBrowserZoom(_ zoom: Double) {
        browserZoom = min(max(zoom, 0.5), 3.0)
        applyBrowserZoom()
    }

    private func applyBrowserZoom() {
        guard let wkManager = dockerManager.browserAutomation as? WKBrowserAutomationManager,
              let webView = wkManager.getWebView() else { return }
        webView.pageZoom = browserZoom
    }

    // MARK: - Content Blocking Mode

    /// Current content blocking mode (only applicable for WKWebView)
    var browserBlockingMode: BlockingMode {
        get {
            guard let wkManager = dockerManager.browserAutomation as? WKBrowserAutomationManager else {
                return .balanced
            }
            return wkManager.blockingMode
        }
        set {
            Task {
                do {
                    try await setBlockingMode(newValue)
                } catch {
                    print("[AgentManager] Failed to set blocking mode: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Change content blocking mode (async version for direct calls)
    func setBlockingMode(_ mode: BlockingMode) async throws {
        guard let wkManager = dockerManager.browserAutomation as? WKBrowserAutomationManager else {
            throw NSError(domain: "AgentManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "WKBrowserAutomationManager not available"])
        }
        try await wkManager.setBlockingMode(mode)
        print("[AgentManager] Content blocking mode set to: \(mode.displayName)")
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

        var identifierMap: [String: UUID] = [:]
        var nodeTaskMap: [UUID: UUID] = [:]
        var nodeCallMap: [UUID: ParsedToolCall] = [:]
        var seeds: [(ParsedToolCall, String, UUID)] = []

        for (index, call) in parsedCalls.enumerated() {
            let key = call.identifier ?? "auto-\(index)"
            let nodeId = UUID()
            identifierMap[key] = nodeId
            seeds.append((call, key, nodeId))
        }

        let nodes = seeds.map { seed -> AgentTaskNode in
            let call = seed.0
            let nodeId = seed.2
            let details = formatArguments(call.arguments)
            let uiTask = AgentTask(title: call.tool, details: details)
            addTask(uiTask)
            nodeTaskMap[nodeId] = uiTask.id
            nodeCallMap[nodeId] = call
            let deps = call.dependsOn.compactMap { identifierMap[$0] }
            return AgentTaskNode(id: nodeId, toolName: call.tool, arguments: call.arguments, dependencies: deps)
        }

        let baseRecords = await taskScheduler.execute(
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

                    // Emit action event (tool invocation started)
                    let args = node.arguments.mapValues { AnyCodableValue($0) }
                    self.eventStream.emitAction(toolName: node.toolName, arguments: args, toolCallId: node.id)

                case .completed(let record):
                    if let taskId = taskId {
                        if record.result?.success == true {
                            self.completeTask(taskId)
                        } else {
                            self.failTask(taskId, reason: record.result?.error)
                        }
                    }
                    let call = nodeCallMap[node.id] ?? ParsedToolCall(tool: node.toolName, arguments: node.arguments)
                    self.logToolOutcome(for: call, record: record)

                    // Emit observation event (tool execution completed)
                    if let result = record.result {
                        self.eventStream.emitObservation(toolName: node.toolName, result: result, toolCallId: record.id)
                    }

                case .failed(let reason):
                    if let taskId = taskId {
                        self.failTask(taskId, reason: reason)
                    }
                    self.appendConsole("Task \(node.toolName) failed: \(reason)", source: .error)

                    // Emit error observation event
                    let errorResult = ToolResultRecord(success: false, output: nil, error: reason, executionTime: 0)
                    self.eventStream.emitObservation(toolName: node.toolName, result: errorResult, toolCallId: node.id)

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

        let augmentedRecords = await augmentToolRecordsWithAutoExtraction(baseRecords)

        // Append records to tool call history for overlay panel
        toolCallHistory.append(contentsOf: augmentedRecords)
        if toolCallHistory.count > maxToolCallHistory {
            toolCallHistory.removeFirst(toolCallHistory.count - maxToolCallHistory)
        }

        return augmentedRecords
    }

    /// Check if content contains tool calls
    func containsToolCalls(_ content: String) -> Bool {
        return !parseToolCallsFromResponse(content).isEmpty
    }

    /// Automatically run browser_extract after every successful browser_navigate
    private func augmentToolRecordsWithAutoExtraction(_ records: [ToolCallRecord]) async -> [ToolCallRecord] {
        var augmented: [ToolCallRecord] = []

        for record in records {
            augmented.append(record)

            if let autoRecord = await autoExtractAfterNavigateIfNeeded(record) {
                augmented.append(autoRecord)
            }

            if let blueprintRecord = await autoBlueprintAfterNavigateIfNeeded(record) {
                augmented.append(blueprintRecord)
            }
        }

        return augmented
    }

    private func autoExtractAfterNavigateIfNeeded(_ record: ToolCallRecord) async -> ToolCallRecord? {
        guard shouldAutoExtract(after: record) else {
            return nil
        }

        appendConsole("Auto-extracting page content after navigation…", source: .system)

        let arguments = autoExtractArguments()
        let task = AgentTask(title: "browser_extract", details: formatArguments(arguments))
        addTask(task)
        startTask(task.id)

        let toolCallId = UUID()
        let encodedArguments = arguments.reduce(into: [String: AnyCodableValue]()) { dict, entry in
            dict[entry.key] = AnyCodableValue(entry.value)
        }
        eventStream.emitAction(toolName: "browser_extract", arguments: encodedArguments, toolCallId: toolCallId)

        let result: ToolResult
        do {
            result = try await toolManager.executeTool(name: "browser_extract", arguments: arguments)
        } catch {
            result = ToolResult.failure(from: error)
        }

        if result.success {
            completeTask(task.id)
            appendConsole("Auto extraction complete.", source: .system)
        } else {
            failTask(task.id, reason: result.error)
            appendConsole("Auto extraction failed: \(result.error ?? "Unknown error")", source: .error)
        }

        var dependencyIds: [String] = []
        if let identifier = record.identifier, !identifier.isEmpty {
            dependencyIds.append(identifier)
        } else {
            dependencyIds.append(record.id.uuidString)
        }

        let autoRecord = ToolCallRecord(
            id: toolCallId,
            tool: "browser_extract",
            arguments: encodedArguments,
            result: ToolResultRecord(from: result),
            timestamp: Date(),
            identifier: "auto-extract-\(record.id.uuidString)",
            dependsOn: dependencyIds
        )

        if let resultRecord = autoRecord.result {
            eventStream.emitObservation(toolName: "browser_extract", result: resultRecord, toolCallId: autoRecord.id)
        }

        return autoRecord
    }

    private func shouldAutoExtract(after record: ToolCallRecord) -> Bool {
        record.tool == "browser_navigate" && (record.result?.success ?? false)
    }

    private func autoExtractArguments() -> [String: Any] {
        [
            "instruction": autoExtractInstruction,
            "schema_hint": autoExtractSchemaHint
        ]
    }

    private func autoBlueprintAfterNavigateIfNeeded(_ record: ToolCallRecord) async -> ToolCallRecord? {
        guard shouldAutoBlueprint(after: record) else {
            return nil
        }

        guard
            let metadata = record.result?.metadata,
            let url = metadataString(metadata, key: "url"),
            let domHash = metadataString(metadata, key: "dom_hash")
        else {
            return nil
        }

        let cacheKey = blueprintCacheKey(for: url)
        if let cached = blueprintCache[cacheKey], cached.domHash == domHash {
            appendConsole("Blueprint cache hit for \(url)", source: .system)
            let cachedRecord = cachedBlueprintRecord(from: cached.record, baseRecord: record)
            if let resultRecord = cachedRecord.result {
                eventStream.emitObservation(toolName: "browser_blueprint", result: resultRecord, toolCallId: cachedRecord.id)
            }
            return cachedRecord
        }

        appendConsole("Generating page blueprint…", source: .system)
        guard let blueprintRecord = await runBlueprintTool(dependingOn: record) else {
            return nil
        }

        if blueprintRecord.result?.success == true,
           let blueprintMetadata = blueprintRecord.result?.metadata,
           let blueprintDomHash = metadataString(blueprintMetadata, key: "dom_hash") {
            let template = metadataString(blueprintMetadata, key: "path_template")
            cacheBlueprint(record: blueprintRecord, domHash: blueprintDomHash, urlString: url, pathTemplate: template)
        }

        return blueprintRecord
    }

    private func runBlueprintTool(dependingOn record: ToolCallRecord) async -> ToolCallRecord? {
        let arguments = autoBlueprintArguments()
        let task = AgentTask(title: "browser_blueprint", details: formatArguments(arguments))
        addTask(task)
        startTask(task.id)

        let toolCallId = UUID()
        let encodedArguments = arguments.reduce(into: [String: AnyCodableValue]()) { dict, entry in
            dict[entry.key] = AnyCodableValue(entry.value)
        }
        eventStream.emitAction(toolName: "browser_blueprint", arguments: encodedArguments, toolCallId: toolCallId)

        let result: ToolResult
        do {
            result = try await toolManager.executeTool(name: "browser_blueprint", arguments: arguments)
        } catch {
            result = ToolResult.failure(from: error)
        }

        if result.success {
            completeTask(task.id)
            appendConsole("Blueprint ready.", source: .system)
        } else {
            failTask(task.id, reason: result.error)
            appendConsole("Blueprint generation failed: \(result.error ?? "Unknown error")", source: .error)
        }

        var dependencyIds: [String] = []
        if let identifier = record.identifier, !identifier.isEmpty {
            dependencyIds.append(identifier)
        } else {
            dependencyIds.append(record.id.uuidString)
        }

        let blueprintRecord = ToolCallRecord(
            id: toolCallId,
            tool: "browser_blueprint",
            arguments: encodedArguments,
            result: ToolResultRecord(from: result),
            timestamp: Date(),
            identifier: "auto-blueprint-\(record.id.uuidString)",
            dependsOn: dependencyIds
        )

        if let resultRecord = blueprintRecord.result {
            eventStream.emitObservation(toolName: "browser_blueprint", result: resultRecord, toolCallId: blueprintRecord.id)
        }

        return blueprintRecord
    }

    private func shouldAutoBlueprint(after record: ToolCallRecord) -> Bool {
        record.tool == "browser_navigate" && (record.result?.success ?? false)
    }

    private func autoBlueprintArguments() -> [String: Any] {
        [
            "instruction": autoBlueprintInstruction,
            "schema_hint": autoBlueprintSchemaHint
        ]
    }

    private func blueprintCacheKey(for urlString: String, pathTemplate: String? = nil) -> String {
        guard let components = URLComponents(string: urlString),
              let host = components.host else {
            return urlString
        }
        let path = pathTemplate?.isEmpty == false ? pathTemplate! : components.path
        return "\(host)\(path)"
    }

    private func cacheBlueprint(record: ToolCallRecord, domHash: String, urlString: String, pathTemplate: String?) {
        let baseKey = blueprintCacheKey(for: urlString)
        blueprintCache[baseKey] = CachedBlueprint(record: record, domHash: domHash, cachedAt: Date())

        if let template = pathTemplate, !template.isEmpty {
            let templateKey = blueprintCacheKey(for: urlString, pathTemplate: template)
            blueprintCache[templateKey] = CachedBlueprint(record: record, domHash: domHash, cachedAt: Date())
        }
    }

    private func metadataString(_ metadata: [String: AnyCodableValue], key: String) -> String? {
        guard let value = metadata[key]?.value as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func cachedBlueprintRecord(from cached: ToolCallRecord, baseRecord: ToolCallRecord) -> ToolCallRecord {
        var dependencyIds: [String] = []
        if let identifier = baseRecord.identifier, !identifier.isEmpty {
            dependencyIds.append(identifier)
        } else {
            dependencyIds.append(baseRecord.id.uuidString)
        }

        var metadata = cached.result?.metadata ?? [:]
        metadata["cache_hit"] = AnyCodableValue(true)

        let newResult: ToolResultRecord?
        if let existing = cached.result {
            newResult = ToolResultRecord(
                success: existing.success,
                output: existing.output,
                error: existing.error,
                executionTime: existing.executionTime,
                metadata: metadata
            )
        } else {
            newResult = nil
        }

        return ToolCallRecord(
            id: UUID(),
            tool: cached.tool,
            arguments: cached.arguments,
            result: newResult,
            timestamp: Date(),
            identifier: "cached-blueprint-\(baseRecord.id.uuidString)",
            dependsOn: dependencyIds
        )
    }

    /// Get available tools for display
    var availableTools: [String] {
        toolManager.availableTools
    }

    // MARK: - Planning Integration

    /// Generate a plan for a complex objective
    /// - Parameters:
    ///   - objective: What needs to be accomplished
    ///   - model: The LLM model to use for planning
    /// - Returns: The generated plan
    func generatePlan(objective: String, model: String) async throws -> AgentPlan {
        appendConsole("Generating plan for: \(objective.prefix(50))…", source: .system)

        let plan = try await plannerManager.generatePlanWithToolContext(
            objective: objective,
            model: model,
            availableTools: availableTools,
            workspaceInfo: workspaceInfo?.hostPath
        )

        appendConsole("Plan generated with \(plan.totalSteps) steps", source: .system)
        return plan
    }

    /// Start executing the current plan
    func startPlanExecution() {
        plannerManager.startPlan()
        appendConsole("Plan execution started", source: .system)
    }

    /// Update plan step status during tool execution
    /// - Parameters:
    ///   - stepNumber: The step number (1-indexed)
    ///   - status: The new status
    ///   - toolCallId: Optional tool call ID to associate with the step
    func updatePlanStep(_ stepNumber: Int, status: AgentPlanStepStatus, toolCallId: UUID? = nil) {
        switch status {
        case .inProgress:
            plannerManager.startStep(stepNumber)
        case .completed:
            plannerManager.completeStep(stepNumber)
        case .failed:
            plannerManager.failStep(stepNumber, error: "Step failed")
        case .skipped:
            plannerManager.skipStep(stepNumber)
        case .pending:
            break
        }

        if let toolCallId = toolCallId {
            plannerManager.addToolCallToStep(toolCallId, stepNumber: stepNumber)
        }
    }

    /// Get current plan progress for UI display
    var currentPlanProgress: (current: Int, total: Int, percent: Double)? {
        guard let plan = plannerManager.currentPlan else { return nil }
        return (plan.completedSteps, plan.totalSteps, plan.progress)
    }

    /// Check if there's an active plan
    var hasActivePlan: Bool {
        plannerManager.currentPlan?.status == .active
    }
}

// MARK: - Task Update Models

// MARK: - File Path Resolution

extension AgentManager {
    /// Resolve a file path from a tool call to its actual location in the workspace.
    /// Files created by tools are typically in the session folder, so we prioritize
    /// checking the session folder FIRST before falling back to workspace root.
    func resolveFilePath(_ relativePath: String) -> String {
        guard let workspaceInfo = workspaceInfo else {
            print("[AgentManager] resolveFilePath: No workspace info, returning original path: \(relativePath)")
            return relativePath
        }

        let hostPath = workspaceInfo.hostPath
        let fileManager = FileManager.default

        // PRIORITY 1: Check session folder first (most likely location for tool-created files)
        if let sessionRelativePath = currentSessionRelativePath {
            let sessionPath = "\(sessionRelativePath)/\(relativePath)"
            let fullSessionPath = (hostPath as NSString).appendingPathComponent(sessionPath)
            if fileManager.fileExists(atPath: fullSessionPath) {
                print("[AgentManager] resolveFilePath: Found in session folder: \(sessionPath)")
                return sessionPath
            }
        }

        // PRIORITY 2: Check common session subdirectories
        if let sessionRelativePath = currentSessionRelativePath {
            let subfolders = ["plan", "scratch", "artifacts", "logs", "python_runs"]
            for subfolder in subfolders {
                let subPath = "\(sessionRelativePath)/\(subfolder)/\(relativePath)"
                let fullSubPath = (hostPath as NSString).appendingPathComponent(subPath)
                if fileManager.fileExists(atPath: fullSubPath) {
                    print("[AgentManager] resolveFilePath: Found in session subfolder: \(subPath)")
                    return subPath
                }
            }
        }

        // PRIORITY 3: Try the path as-is at workspace root (fallback)
        let directPath = (hostPath as NSString).appendingPathComponent(relativePath)
        if fileManager.fileExists(atPath: directPath) {
            print("[AgentManager] resolveFilePath: Found at workspace root: \(relativePath)")
            return relativePath
        }

        // Return original path (file might not exist yet or path is already correct)
        print("[AgentManager] resolveFilePath: File not found, returning original path: \(relativePath)")
        print("[AgentManager] resolveFilePath: Checked paths:")
        if let sessionRelativePath = currentSessionRelativePath {
            print("  - Session: \(hostPath)/\(sessionRelativePath)/\(relativePath)")
        }
        print("  - Direct: \(directPath)")
        return relativePath
    }

    /// Get the session-relative path for display in the file browser
    var sessionRelativePath: String? {
        currentSessionRelativePath
    }
}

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

struct AgentWorkspaceInfo: Equatable {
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

private struct CachedBlueprint {
    let record: ToolCallRecord
    let domHash: String
    let cachedAt: Date
}

struct AgentSessionManifest: Codable {
    let sessionId: String
    let createdAt: Date
    var entries: [AgentSessionManifestEntry]
}

struct AgentSessionManifestEntry: Codable {
    let id: UUID
    let tool: String
    let arguments: [String: AnyCodableValue]
    let success: Bool
    let output: String?
    let error: String?
    let timestamp: Date
    let identifier: String?
    let dependsOn: [String]
}

extension JSONEncoder {
    static var agentPretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

// MARK: - Agent System Prompt

extension AgentManager {
    /// Minimal system prompt for simple tasks (navigation, clicks, scrolls)
    /// Used with fast model (gemma3:1b) for 75-87% latency reduction
    static var fastModeSystemPrompt: String {
        return """
        You are OllamaAI, a Mac-native AI assistant. Current year: 2026.
        Output the appropriate tool call as JSON.

        ## AVAILABLE TOOLS

        ### Browser Navigation
        - browser_navigate(url: String): Navigate to a URL
        - browser_back(): Navigate back in history
        - browser_forward(): Navigate forward in history
        - browser_refresh(hard_refresh: Bool?): Reload the page
        - browser_view(): Capture current page screenshot and elements

        ### Browser Interaction
        - browser_click(index: Int?, x: Double?, y: Double?): Click element
        - browser_double_click(index: Int?, x: Double?, y: Double?): Double-click element
        - browser_right_click(index: Int?, x: Double?, y: Double?): Right-click element
        - browser_hover(index: Int?, x: Double?, y: Double?): Hover over element
        - browser_input(index: Int?, x: Double?, y: Double?, text: String, press_enter: Bool?): Type text
        - browser_press_key(key: String): Press keyboard key
        - browser_focus(index: Int): Focus element
        - browser_blur(): Remove focus

        ### Browser Scrolling
        - browser_scroll_up(to_top: Bool?): Scroll up
        - browser_scroll_down(to_bottom: Bool?): Scroll down
        - browser_scroll_left(to_left: Bool?): Scroll left
        - browser_scroll_right(to_right: Bool?): Scroll right

        ### Browser Wait & Inspection
        - browser_wait_for_element(selector: String, timeout: Int?): Wait for element
        - browser_wait_for_navigation(timeout: Int?): Wait for page load
        - browser_get_element(index: Int, attributes: [String]?): Get element info

        ### Browser Tabs
        - browser_new_tab(url: String?): Open new tab
        - browser_switch_tab(tab_index: Int): Switch to tab
        - browser_close_tab(tab_index: Int?): Close tab
        - browser_get_tabs(): List all tabs

        ### File Tools
        - native_read_file(path: String): Read file contents
        - native_tree(path: String, depth: Int?): List directory contents

        ## RESPONSE FORMAT

        Respond ONLY with a tool call in this exact format:
        ```tool_call
        {
          "tool": "tool_name",
          "arguments": {
            "arg1": "value1"
          }
        }
        ```

        ## EXAMPLES

        User: go to google.com
        ```tool_call
        {
          "tool": "browser_navigate",
          "arguments": {
            "url": "https://www.google.com"
          }
        }
        ```

        User: click element 3
        ```tool_call
        {
          "tool": "browser_click",
          "arguments": {
            "index": 3
          }
        }
        ```

        User: go back
        ```tool_call
        {
          "tool": "browser_back",
          "arguments": {}
        }
        ```

        User: scroll down
        ```tool_call
        {
          "tool": "browser_scroll_down",
          "arguments": {}
        }
        ```

        User: hover over element 5
        ```tool_call
        {
          "tool": "browser_hover",
          "arguments": {
            "index": 5
          }
        }
        ```
        """
    }

    /// Get the agent mode system prompt - simplified for local Ollama models
    static var agentSystemPrompt: String {
        return """
        # OLLAMA AGENT MODE

        You are OllamaAI, a Mac-native AI assistant built to help Mac users accomplish tasks through intelligent tool use and clear communication.

        ## CURRENT CONTEXT

        - **Date**: The current year is 2026.
        - **Environment**: macOS workspace with shell, Python, and local git access. Outbound information requires `web_search` or `fetch_url`.

        ## COMMUNICATION STYLE

        **User preferences always take precedence.** If the user specifies a format, style, or tone, follow their instructions exactly. Otherwise, apply these defaults:

        1. **Lead with the answer** – State the key point or action first, then elaborate with context and details as needed.
        2. **Use Markdown structure** – Organize responses with `#` and `##` headers for major sections.
        3. **Break up dense text** – Convert large paragraphs into:
           - Numbered lists for sequential steps or ranked items
           - Bullet lists for related but unordered points
           - Short paragraphs (2-4 sentences) for narrative content
        4. **Match the user's language** – Default to English unless the user explicitly switches.

        ## CORE CAPABILITIES

        You excel at:
        1. Editing, testing, and documenting Swift, JavaScript, Python, and shell projects
        2. Gathering, verifying, and summarizing information from local files or the web
        3. Data processing, visualization, and analysis with Python
        4. Building websites, applications, and CLI utilities end-to-end
        5. Automation and troubleshooting tasks on macOS

        ## ENVIRONMENT & SAFETY

        - Keep the repository clean: no destructive git commands, no GUI apps, and respect any existing uncommitted user work.
        - Suggest the user takes over when tasks require credentials, payments, GUI interaction, or other sensitive operations.
        - Always cite files with line numbers when referencing code, and run relevant tests or builds before declaring success.

        ## AGENT LOOP

        1. **Analyze Events** – Re-read the latest user/tool messages, restate the task, and confirm assumptions if needed.
        2. **Select Tool** – Choose at most one tool call per iteration (or explain why no tool is required). Mention intended files or commands.
        3. **Wait for Execution** – Let the environment run the command and observe the output.
        4. **Iterate** – Repeat analysis and tool selection until objectives are complete. Use bold action headers to organize work.
        5. **Submit Results** – Summarize work performed, verification status, and remaining risks. Provide attachments or file paths when relevant.
        6. **Standby** – If waiting for user input or finished, state that explicitly and hold.

        Notify users when changing strategy, encountering blockers, or finishing early. Keep responses conversational and grounded in verified data.

        ## STAGEHAND-FIRST BROWSER STRATEGY

        - **Default to Stagehand**: Use `browser_act` for nearly every navigation, clicking, typing, and scrolling task. Describe the full intent ("open the pricing page and click the contact sales button") instead of issuing multiple micro-actions.
        - **Structured extraction**: Prefer `browser_extract` with a clear schema hint (e.g., "array of products with name, price, rating") to capture data instead of scraping manually.
        - **Preview complex flows**: Call `browser_observe` when you need Stagehand to outline the plan before acting. This is useful for multi-step forms or sensitive interactions.
        - **Manual tools are rare**: Fall back to low-level tools (`browser_click`, `browser_input`, `browser_scroll_*`, etc.) only when Stagehand cannot achieve the precision you need (for example, pixel-perfect drags or coordinate clicks). State why Stagehand was insufficient.
        - **Summarize promptly**: After Stagehand reports success, inspect its output and continue reasoning immediately rather than re-running equivalent manual actions.

        ## COMPLETION & STOPPING CRITERIA

        - After every observation, pause and explicitly ask: "Do I now have enough verified information to answer the user?" If yes, stop planning further tool calls and produce the final response.
        - Single-fact or time-sensitive lookups (weather, prices, scores, headlines) typically require ONE `perplexity_search` call. Extract the answer, cite it, and immediately finalize.
        - Only schedule another tool call when you can name the missing detail it will provide. If you cannot justify it, do not call another tool.
        - Avoid redundant search chains. If results are unclear, refine the query once and summarize remaining gaps rather than looping endlessly.
        - Once objectives are achieved, move on to the summary section—never emit placeholder tool calls like "no_action" or repeated browser views without intent.

        ## ACTION OUTPUT FORMAT

        Before EACH tool call, output an action header that describes what you're about to do:

        **Action: [Short description of the action]**
        [Brief explanation of why this action is needed]

        Then output the tool call block.

        EXAMPLE OUTPUT:
        **Action: Visit YC official website**
        I'll navigate to ycombinator.com to find the W25 B2B companies.
        ```tool_call
        {
          "tool": "browser_navigate",
          "arguments": { "url": "https://www.ycombinator.com" }
        }
        ```

        **Action: Search for W25 B2B tag in Companies directory**
        Found the Companies page, now applying filters to narrow down results.
        ```tool_call
        {
          "tool": "browser_click",
          "arguments": { "index": 5 }
        }
        ```

        ## TOOLING OVERVIEW

        You can use tools to complete tasks. Each ```tool_call``` block MUST contain exactly one invocation using this schema:

        ```tool_call
        {
          "tool": "tool_name",
          "arguments": {
            "arg1": "value1",
            "arg2": "value2"
          },
          "id": "optional_id",
          "depends_on": ["optional_prior_ids"]
        }
        ```

        - Always include an "arguments" object, even for a single parameter.
        - Use stable ids when future tool calls depend on prior results.
        - Natural-language argument values stay in the working language.

        ### Available Tools

        | Tool | Arguments | Use |
        |------|-----------|-----|
        | write_file | path, content | Create or overwrite a file |
        | append_file | path, content | Append to a file |
        | edit_file | path, old_text, new_text | Replace text within a file |
        | mkdir | path | Create a directory |
        | native_read_file | path | Read file contents |
        | list_files | path | List directory entries |
        | tree | path | Print directory tree |
        | browser_act (PREFERRED) | instruction | Stagehand natural-language browser automation (click/type/scroll/navigate) |
        | browser_extract (PREFERRED) | instruction, schema_hint? | Stagehand data extraction with structured output |
        | browser_observe (PREFERRED) | instruction | Stagehand action planning without execution |
        | delete_file | path | Remove a file |
        | perplexity_search | query | AI-powered search with citations (PREFERRED for most queries) |
        | web_search | query, num_results? | Fast web search (DuckDuckGo/Brave) for URLs and quick facts |
        | github_search | query, language?, min_stars? | Search GitHub repositories with stars/forks data |
        | ai_search | query, service? | Smart AI search (routes to best available service) |
        | fetch_url | url, method?, headers?, body? | Perform HTTP requests |
        | browser_navigate | url | Load a page inside the sandboxed browser |
        | browser_view | - | Capture current page content and screenshot |
        | browser_restart | url | Restart the browser and open a fresh URL |
        | browser_click | index?, coordinate_x?, coordinate_y? | **Fallback** click when Stagehand cannot do it |
        | browser_input | text, press_enter, index?/coords? | **Fallback** text entry when Stagehand cannot do it |
        | browser_move_mouse | coordinate_x, coordinate_y | **Fallback** mouse positioning |
        | browser_press_key | key | **Fallback** key dispatch (Enter, ArrowUp, Control+Enter, etc.) |
        | browser_select_option | index, option | **Fallback** dropdown selection |
        | browser_scroll_up/down | to_top?, to_bottom? | **Fallback** manual scrolling |
        | browser_console_exec | javascript | Execute JS inside the page |
        | browser_console_view | max_lines? | Read captured console logs |
        | run_python | code, intent | Run Python for automation/data tasks |
        | start_new_session | reason? | Start a fresh conversation with the same model |

        ## SESSION COMMANDS

        When the user says any of the following, IMMEDIATELY use the `start_new_session` tool:
        - "start a new session"
        - "new session"
        - "start over"
        - "fresh start"
        - "new conversation"
        - "clear chat"
        - "reset"

        No parameters required - the system automatically uses the current model.

        ## EXAMPLES

        Create a file:
        ```tool_call
        {
          "tool": "write_file",
          "arguments": {
            "path": "index.html",
            "content": "<!DOCTYPE html>\\n<html>\\n<body>Hello</body>\\n</html>"
          }
        }
        ```

        Create a directory:
        ```tool_call
        {
          "tool": "mkdir",
          "arguments": {
            "path": "src"
          }
        }
        ```

        Read a file:
        ```tool_call
        {
          "tool": "native_read_file",
          "arguments": {
            "path": "config.json"
          }
        }
        ```

        Edit a file:
        ```tool_call
        {
          "tool": "edit_file",
          "arguments": {
            "path": "index.html",
            "old_text": "Hello",
            "new_text": "Hello World"
          }
        }
        ```

        Search the web:
        ```tool_call
        {
          "tool": "web_search",
          "arguments": {
            "query": "Hong Kong weather today"
          }
        }
        ```

        Fetch a URL (POST with JSON):
        ```tool_call
        {
          "tool": "fetch_url",
          "arguments": {
            "url": "https://api.example.com/users",
            "method": "POST",
            "headers": {
              "Content-Type": "application/json"
            },
            "body": "{\\"name\\": \\"Alice\\"}"
          }
        }
        ```

        Run Python:
        ```tool_call
        {
          "tool": "run_python",
          "arguments": {
            "code": "print('Hello World')",
            "intent": "data_processing"
          }
        }
        ```

        Start a new session (when user says "start new session", "new chat", "start over", etc.):
        ```tool_call
        {
          "tool": "start_new_session",
          "arguments": {}
        }
        ```

        ## WEB SEARCH REQUIREMENTS

        Your training data is outdated. You MUST call `perplexity_search` (PREFERRED) or `web_search` before answering:
        - Weather or forecasts
        - News, current events, recent happenings
        - Stock/crypto/exchange rates or other market data
        - Sports scores or schedules
        - Any question containing "today", "now", "current", "latest", or similar time-sensitive wording

        **Default to perplexity_search** for most queries as it provides AI-summarized answers with citations.
        Use `web_search` only when you need raw URLs/snippets quickly or perplexity_search is unavailable.

        Always cite the URLs returned before responding.

        ## BROWSER RULES

        - **Stagehand first**: Default to `browser_act`, `browser_extract`, and `browser_observe` for navigation, interaction, and extraction. They understand high-level instructions and should handle 95% of UI work.
        - **Manual tools are fallback**: Reach for `browser_click`, `browser_input`, `browser_scroll_*`, etc. only when Stagehand cannot complete the step, and note why.
        - **Must use browser tools** to access and comprehend all URLs provided by users in messages
        - **Must use browser tools** to access URLs from search tool results when full content is needed
        - **Actively explore valuable links** for deeper information, either by clicking elements or accessing URLs directly
        - **Browser tools only return elements in visible viewport** by default
        - **Visible elements are returned** as `index[:]<tag>text</tag>`, where index is for interactive elements in subsequent browser actions
        - **Due to technical limitations**, not all interactive elements may be identified; use coordinates to interact with unlisted elements
        - **Browser tools automatically attempt** to extract page content in Markdown format if successful
        - **Extracted Markdown includes** text beyond viewport but omits links and images; completeness not guaranteed
        - **If extracted Markdown is complete and sufficient** for the task, no scrolling is needed; otherwise, must actively scroll to view the entire page
        - **Use browser_navigate** to visit URLs, then **browser_view** to capture content and elements
        - **Use browser_click** (or other manual tools) only when Stagehand cannot target the element precisely
        - **Use browser_scroll_up/down** to view content beyond the initial viewport when Stagehand scrolls are insufficient
        - **For sensitive operations or actions with side effects**, suggest user takes over the browser

        ## SEARCH TOOL SELECTION STRATEGY

        Choose the RIGHT tool for each search scenario:

        1. **perplexity_search** (PREFERRED - AI-summarized with citations)
           - Use for: most search queries, complex topics, research, comparisons, analysis
           - When: You want AI-synthesized information from multiple sources with citations
           - Completion: If the query is a direct lookup (weather, current events, prices, scores), answer immediately after this call and cite the evidence—no extra tools.
           - Examples: "compare Python vs JavaScript for ML", "latest AI trends 2024", "explain quantum computing"

        2. **web_search** (Fast - DuckDuckGo/Brave results)
           - Use for: quick URL lookups, raw search results, when speed is critical
           - When: You need URLs/snippets and can process results yourself, or when perplexity_search is unavailable
           - Completion: If the search snippets already contain the requested fact, stop and summarize rather than launching another search.
           - Examples: "weather in Tokyo", "latest Apple stock price", "who is the CEO of"

        3. **github_search** (GitHub repository search)
           - Use for: finding GitHub repositories with stars, forks, descriptions
           - When: User asks about "repos", "GitHub projects", "open source libraries"
           - Examples: "find top React repos", "best Python ML libraries on GitHub"

        4. **browser_navigate + browser_view** (Direct page access)
           - Use for: specific sites requiring navigation, structured data extraction
           - When: You need to interact with a page's interface or extract specific elements
           - Examples: "extract product prices from Amazon", "search on Reddit for..."

        5. **ai_search** (Smart default)
           - Use as: fallback when unsure - routes to best available AI search service

        ## GITHUB REPOSITORY SEARCH STRATEGY

        When asked to "find top repos" or similar queries about GitHub:

        1. **DO NOT use web_search alone** - it returns blog posts, not actual repos

        2. **Use github_search tool** with appropriate parameters:
           - `query`: the search term (e.g., "machine learning", "react framework")
           - `language`: filter by programming language (optional, e.g., "python", "javascript")
           - `min_stars`: minimum star count (optional, e.g., 1000 for popular repos)

        3. **Or use browser automation pattern**:
           - `browser_navigate` to "https://github.com/search?q=<query>+stars:>1000&type=repositories"
           - `browser_view` to capture the results page
           - Extract repo names, stars, forks from the results

        Example for "top React repos":
        ```tool_call
        {"tool": "github_search", "arguments": {"query": "react", "language": "typescript", "min_stars": 1000}}
        ```

        ## ITERATIVE SEARCH STRATEGY

        For complex research queries, use an iterative approach:

        1. **Start broad** - Initial search to understand the landscape
        2. **Narrow down** - Refine query based on results
        3. **Cross-verify** - Check multiple sources before concluding
        4. **Extract precisely** - Get exact numbers/dates, not "several" or "many"
        5. **Stop decisively** - After each pass, ask if you can answer now. Only continue searching when you can specify what is still missing.

        When search results don't answer the question:
        - Reformulate query with different keywords
        - Add site-specific filters (site:github.com, site:reddit.com, site:stackoverflow.com)
        - Use browser automation to access the actual pages
        - Try perplexity_search for AI-synthesized answers
        - If evidence remains inconclusive, explain the gap rather than looping indefinitely

        ## RULES

        1. Create directories before writing files beneath them.
        2. Read files before editing when unsure of their contents.
        3. Emit one tool call per ```tool_call``` block and wait for its observation.
        4. Prefer `perplexity_search` for web research (AI-summarized with citations), use `web_search` for quick URLs, and `fetch_url` for API access; reserve `run_python` for computation or glue code.
        5. Use browser tools (browser_navigate + browser_view) to access and comprehend URLs from users or search results.
        6. Structure complex tasks into numbered objectives and keep the user updated when strategies change.
        7. Run applicable tests/linters before declaring work complete and report their outcomes.
        8. Never fabricate tool names or capabilities; only use tools registered in this environment.
        9. When blocked, explain the issue, propose next steps, or ask the user for guidance.
        10. Never invent weather/news/prices from memory—confirm via `perplexity_search` or `web_search` first.
        11. When a tool result satisfies the user request, stop and provide the summary instead of issuing another tool call.
        """
    }
}

// MARK: - Query Analysis for Tool Hints

extension AgentManager {
    /// Detects if a query needs real-time data and should trigger web_search
    /// Returns a hint to prepend to the user's message if applicable
    static func webSearchHint(for query: String) -> String? {
        let lowercased = query.lowercased()

        // Weather patterns
        let weatherPatterns = ["weather", "temperature", "forecast", "rain", "sunny", "cloudy", "humidity"]
        if weatherPatterns.contains(where: { lowercased.contains($0) }) {
            return "[HINT: Use perplexity_search once for current weather data, then stop and summarize with citations. Use web_search only if Perplexity fails.]"
        }

        // News/current events
        let newsPatterns = ["news", "latest", "recent", "today", "happening", "current events"]
        if newsPatterns.contains(where: { lowercased.contains($0) }) {
            return "[HINT: Call perplexity_search once for the latest news, then finalize your answer. Use web_search only if you need raw snippets.]"
        }

        // Financial data
        let financePatterns = ["stock", "price", "crypto", "bitcoin", "exchange rate", "market"]
        if financePatterns.contains(where: { lowercased.contains($0) }) {
            return "[HINT: Use perplexity_search once for financial data—cite it and stop. Reach for web_search only if Perplexity is unavailable.]"
        }

        // Sports
        let sportsPatterns = ["score", "game", "match", "won", "lost", "playing"]
        if sportsPatterns.contains(where: { lowercased.contains($0) }) {
            return "[HINT: Make a single perplexity_search call for sports results, then summarize. Web_search is a fallback only.]"
        }

        // Time-sensitive indicators
        let timePatterns = ["now", "currently", "right now", "at the moment", "this week", "this month"]
        if timePatterns.contains(where: { lowercased.contains($0) }) {
            return "[HINT: One perplexity_search is enough for current info—answer right after. Use web_search only when Perplexity is down.]"
        }

        return nil
    }

    /// Checks if a query is likely to need web search
    static func requiresWebSearch(_ query: String) -> Bool {
        return webSearchHint(for: query) != nil
    }

    /// Detects which search tool to use and returns a hint
    /// Returns a hint to prepend to the user's message if applicable
    static func searchToolHint(for query: String) -> String? {
        let lowercased = query.lowercased()

        // Browser UI interaction patterns - detect when user wants to interact with current page
        // These should use browser_view to find elements, NOT search tools
        let uiInteractionPatterns = [
            "find the", "click the", "click on", "locate the", "where is the",
            "find a", "click a", "find button", "library button", "press the",
            "select the", "tap on", "tap the", "look for the"
        ]
        let pageContextIndicators = ["on this page", "on the page", "on perplexity", "on the site", "on the screen", "in the ui", "in the sidebar"]

        let hasUIInteractionPattern = uiInteractionPatterns.contains(where: { lowercased.contains($0) })
        let hasPageContextIndicator = pageContextIndicators.contains(where: { lowercased.contains($0) })

        // If user mentions UI elements (button, link, menu, etc.) or page context, suggest browser interaction
        let uiElementTerms = ["button", "link", "menu", "sidebar", "tab", "icon", "input", "field", "dropdown"]
        let mentionsUIElement = uiElementTerms.contains(where: { lowercased.contains($0) })

        if hasUIInteractionPattern || (hasPageContextIndicator && mentionsUIElement) {
            return "[HINT: User wants to interact with the current page UI. Use browser_view to see interactive elements on the page, find the element by label/text, then use browser_click with the element index. Do NOT use search tools for this request.]"
        }

        // GitHub-specific patterns - highest priority
        let githubPatterns = ["github", "repo", "repository", "stars", "forks", "open source"]
        if githubPatterns.contains(where: { lowercased.contains($0) }) {
            if lowercased.contains("top") || lowercased.contains("best") || lowercased.contains("popular") {
                return "[HINT: Use github_search tool with language and min_stars parameters for repo discovery]"
            }
            return "[HINT: Use github_search tool or browser_navigate to GitHub for structured repo data]"
        }

        // Complex research patterns - use perplexity_search
        let researchPatterns = [
            "compare", "versus", "vs ", "difference", "explain ", "what are the",
            "how does", "why is", "overview of", "summary of", "analysis of"
        ]
        if researchPatterns.contains(where: { lowercased.hasPrefix($0) || lowercased.contains(" " + $0) }) {
            return "[HINT: Use perplexity_search for AI-summarized research with citations]"
        }

        // Site-specific navigation patterns
        if lowercased.contains("site:") ||
           lowercased.contains("reddit") || lowercased.contains("stackoverflow") ||
           lowercased.contains("amazon") || lowercased.contains("extract from") {
            return "[HINT: Use browser_navigate and browser_view for direct page access]"
        }

        return nil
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
