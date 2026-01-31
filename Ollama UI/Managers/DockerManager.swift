//
//  DockerManager.swift
//  Ollama UI
//
//  Manages Docker container lifecycle for browser sandbox
//

import Foundation
import AppKit

/// Error types for Docker operations
enum DockerError: LocalizedError {
    case dockerNotInstalled
    case dockerNotRunning
    case containerCreationFailed(String)
    case containerStartFailed(String)
    case containerStopFailed(String)
    case containerRemoveFailed(String)
    case imageNotFound(String)
    case imagePullFailed(String)
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .dockerNotInstalled:
            return "Docker is not installed. Please install Docker Desktop."
        case .dockerNotRunning:
            return "Docker is not running. Please start Docker Desktop."
        case .containerCreationFailed(let msg):
            return "Failed to create container: \(msg)"
        case .containerStartFailed(let msg):
            return "Failed to start container: \(msg)"
        case .containerStopFailed(let msg):
            return "Failed to stop container: \(msg)"
        case .containerRemoveFailed(let msg):
            return "Failed to remove container: \(msg)"
        case .imageNotFound(let image):
            return "Docker image not found: \(image)"
        case .imagePullFailed(let msg):
            return "Failed to pull Docker image: \(msg)"
        case .commandFailed(let msg):
            return "Docker command failed: \(msg)"
        }
    }
}

/// Manages Docker container lifecycle for the browser sandbox
@MainActor
class DockerManager: ObservableObject {
    @Published var isDockerAvailable: Bool = false
    @Published var containerState: ContainerState = .none
    @Published var containerId: String?
    @Published var errorMessage: String?
    @Published var pullProgress: String?
    @Published var sessionRelativePath: String?

    /// Reference to ModelManager for accessing currently selected model
    weak var modelManager: ModelManager?

    /// When true, uses native WKWebView instead of Docker+Browserless (45-50% faster)
    /// Default: true for better performance. Set to false for Docker sandbox isolation.
    @Published var useNativeBrowser: Bool = true {
        didSet {
            if oldValue != useNativeBrowser {
                // Recreate browser automation with new implementation
                _browserAutomation = nil
            }
        }
    }

    private let containerName = "ollama-ui-browser-sandbox"
    private let browserlessImage = "browserless/chrome:latest"
    private var browserlessPort: Int

    private let workspaceFolderName = "OllamaUI"
    private let workspaceDirectoryName = "workspace"
    private let workspaceSubdirectories = ["plan", "documents", "images", "code", "artifacts", "sessions", "python_runs", "node_runs"]
    private let workspaceContainerPath = "/workspace"
    private var workspaceHostURL: URL?

    // Store any implementation for protocol-based access
    private var _browserAutomation: (any BrowserAutomationProtocol)?

    /// Browser automation instance - either Docker-based or native WKWebView
    var browserAutomation: any BrowserAutomationProtocol {
        if let existing = _browserAutomation {
            return existing
        }

        let automation: any BrowserAutomationProtocol
        if useNativeBrowser {
            automation = WKBrowserAutomationManager()
        } else {
            automation = BrowserAutomationManager { [weak self] in
                self?.browserlessURL
            }
        }
        _browserAutomation = automation
        return automation
    }

    /// Legacy access for code that specifically needs Docker-based automation
    var dockerBrowserAutomation: BrowserAutomationManager? {
        _browserAutomation as? BrowserAutomationManager
    }

    init() {
        browserlessPort = DockerManager.resolveBrowserlessPort()
        workspaceHostURL = DockerManager.prepareWorkspaceDirectory(
            folderName: workspaceFolderName,
            workspaceName: workspaceDirectoryName,
            subdirectories: workspaceSubdirectories
        )
        Task {
            await checkDockerAvailability()
        }
    }

    var workspaceHostPath: String? {
        workspaceHostURL?.path
    }

    var workspaceMountPoint: String {
        workspaceContainerPath
    }

    var activeWorkspaceHostPath: String? {
        guard let base = workspaceHostPath else { return nil }
        if let sessionPath = sessionRelativePath, !sessionPath.isEmpty {
            return (base as NSString).appendingPathComponent(sessionPath)
        }
        return base
    }

    var activeWorkspaceContainerPath: String {
        if let sessionPath = sessionRelativePath, !sessionPath.isEmpty {
            return "\(workspaceContainerPath)/\(sessionPath)"
        }
        return workspaceContainerPath
    }

    var workspaceSubdirectoryPaths: [String] {
        workspaceSubdirectories.map { "\(workspaceContainerPath)/\($0)" }
    }

    /// Get the currently selected model name from ModelManager
    /// Returns nil if no model is selected or ModelManager is not available
    var selectedModelName: String? {
        modelManager?.selectedModel?.name
    }

    /// Resolve a user-provided workspace-relative path into the actual on-disk location.
    /// - Parameters:
    ///   - providedPath: The path supplied by the tool/LLM (e.g., "style.css" or "sessions/foo/file.txt").
    ///   - preferSession: When true (default) and a session folder exists, paths that don't already point
    ///     into a specific workspace location are automatically rooted inside the current session.
    /// - Returns: Tuple containing the absolute path on disk and the normalized workspace-relative path.
    func resolveWorkspacePath(
        for providedPath: String,
        preferSession: Bool = true
    ) -> (fullPath: String, workspaceRelativePath: String)? {
        guard let workspaceRoot = workspaceHostPath else { return nil }

        let trimmed = providedPath.trimmingCharacters(in: .whitespacesAndNewlines)

        // Clean up "./foo" style segments while keeping the path relative.
        var normalized = trimmed
        while normalized.hasPrefix("./") {
            normalized.removeFirst(2)
        }
        if normalized == "." {
            normalized = ""
        }

        // Standardize separators but keep relative-ness.
        if !normalized.isEmpty {
            normalized = (normalized as NSString).standardizingPath
        }

        let lowercased = normalized.lowercased()
        let hasExplicitWorkspaceRoot = normalized.hasPrefix("/") ||
            lowercased.hasPrefix("sessions/") ||
            lowercased.hasPrefix("workspace/")

        let sessionComponent = sessionRelativePath?
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        let shouldUseSession = preferSession &&
            (sessionComponent?.isEmpty == false) &&
            !hasExplicitWorkspaceRoot

        let workspaceRelative: String
        if normalized.isEmpty {
            if shouldUseSession, let sessionComponent {
                workspaceRelative = sessionComponent
            } else {
                workspaceRelative = ""
            }
        } else if shouldUseSession, let sessionComponent {
            workspaceRelative = (sessionComponent as NSString).appendingPathComponent(normalized)
        } else if normalized.hasPrefix("/") {
            workspaceRelative = String(normalized.dropFirst())
        } else {
            workspaceRelative = normalized
        }

        let fullPath = (workspaceRoot as NSString).appendingPathComponent(workspaceRelative)
        return (fullPath, workspaceRelative)
    }

    func refreshBrowserlessPort() {
        browserlessPort = DockerManager.resolveBrowserlessPort()
    }

    func setSessionRelativePath(_ path: String?) {
        sessionRelativePath = path
    }

    // MARK: - Docker Availability

    /// Check if Docker is installed and running
    func checkDockerAvailability() async {
        // First check if docker executable exists
        guard findDockerPath() != nil else {
            isDockerAvailable = false
            errorMessage = "Docker is not installed. Please install Docker Desktop."
            return
        }

        do {
            let result = try await runCommand("docker", arguments: ["info"])
            isDockerAvailable = result.exitCode == 0
            if !isDockerAvailable {
                errorMessage = "Docker is not running. Please start Docker Desktop."
            } else {
                errorMessage = nil
            }
        } catch {
            isDockerAvailable = false
            errorMessage = "Failed to connect to Docker: \(error.localizedDescription)"
        }
    }

    // MARK: - Workspace Management

    func refreshWorkspacePath() {
        workspaceHostURL = DockerManager.prepareWorkspaceDirectory(
            folderName: workspaceFolderName,
            workspaceName: workspaceDirectoryName,
            subdirectories: workspaceSubdirectories
        )
    }

    func ensureWorkspaceStructure() async throws {
        guard containerState == .running else { return }
        let directories = ([workspaceContainerPath] + workspaceSubdirectories.map { "\(workspaceContainerPath)/\($0)" })
            .joined(separator: " ")
        _ = try await execShellCommand("mkdir -p \(directories)")
    }

    // MARK: - Container Lifecycle

    /// Create and start the browser sandbox container
    func createContainer() async throws -> String {
        containerState = .creating

        // Check if container already exists
        if let existingId = try await getExistingContainer() {
            containerId = existingId
            containerState = .stopped
            return existingId
        }

        // Check if image exists, pull if not
        if !(try await imageExists(browserlessImage)) {
            try await pullImage(browserlessImage)
        }

        refreshWorkspacePath()

        // Create the container
        var arguments: [String] = [
            "run", "-d",
            "--name", containerName,
            "-p", "\(browserlessPort):3000"
        ]

        arguments += workspaceVolumeArguments()

        arguments += [
            "--shm-size", "2gb",  // Required for Chrome
            "-e", "DEFAULT_LAUNCH_ARGS=[\"--no-sandbox\"]",
            browserlessImage
        ]

        let result = try await runCommand("docker", arguments: arguments)

        if result.exitCode != 0 {
            containerState = .error
            throw DockerError.containerCreationFailed(result.stderr)
        }

        let id = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        containerId = id
        containerState = .running

        // Wait for container to be ready
        try await waitForContainerReady()

        return id
    }

    /// Start an existing container
    func startContainer() async throws {
        var id = containerId
        if id == nil {
            id = try await getExistingContainer()
        }
        guard let id = id else {
            throw DockerError.containerStartFailed("No container found")
        }

        containerState = .starting

        refreshWorkspacePath()

        let result = try await runCommand("docker", arguments: ["start", id])

        if result.exitCode != 0 {
            containerState = .error
            throw DockerError.containerStartFailed(result.stderr)
        }

        containerId = id
        containerState = .running

        // Wait for container to be ready
        try await waitForContainerReady()
    }

    /// Stop the running container
    func stopContainer() async throws {
        guard let id = containerId else {
            return
        }

        containerState = .stopping

        let result = try await runCommand("docker", arguments: ["stop", id])

        if result.exitCode != 0 {
            containerState = .error
            throw DockerError.containerStopFailed(result.stderr)
        }

        containerState = .stopped
    }

    /// Remove the container
    func removeContainer() async throws {
        guard let id = containerId else {
            return
        }

        // Stop first if running
        if containerState == .running {
            try await stopContainer()
        }

        let result = try await runCommand("docker", arguments: ["rm", "-f", id])

        if result.exitCode != 0 {
            throw DockerError.containerRemoveFailed(result.stderr)
        }

        containerId = nil
        containerState = .none
    }

    /// Get logs from the container
    func getContainerLogs(lines: Int = 100) async throws -> String {
        guard let id = containerId else {
            return ""
        }

        let result = try await runCommand("docker", arguments: ["logs", "--tail", "\(lines)", id])
        return result.stdout
    }

    // MARK: - Container Status

    /// Check if container is running and healthy
    func checkContainerStatus() async {
        var id = containerId
        if id == nil {
            id = try? await getExistingContainer()
        }
        guard let id = id else {
            containerState = .none
            return
        }

        containerId = id

        do {
            let result = try await runCommand("docker", arguments: [
                "inspect", "-f", "{{.State.Running}}", id
            ])

            let isRunning = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "true"
            containerState = isRunning ? .running : .stopped
        } catch {
            containerState = .error
        }
    }

    /// Get existing container ID by name
    private func getExistingContainer() async throws -> String? {
        let result = try await runCommand("docker", arguments: [
            "ps", "-aq", "-f", "name=\(containerName)"
        ])

        let id = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return id.isEmpty ? nil : id
    }

    // MARK: - Image Management

    /// Check if Docker image exists locally
    private func imageExists(_ image: String) async throws -> Bool {
        let result = try await runCommand("docker", arguments: ["image", "inspect", image])
        return result.exitCode == 0
    }

    /// Pull Docker image
    private func pullImage(_ image: String) async throws {
        pullProgress = "Pulling \(image)..."

        let result = try await runCommand("docker", arguments: ["pull", image])

        if result.exitCode != 0 {
            pullProgress = nil
            throw DockerError.imagePullFailed(result.stderr)
        }

        pullProgress = nil
    }

    // MARK: - Health Check

    /// Wait for container to be ready to accept requests
    /// Exposed as internal for use by AgentManager during container restart
    func waitForContainerReady(timeout: TimeInterval = 30) async throws {
        let startTime = Date()

        while Date().timeIntervalSince(startTime) < timeout {
            if await isContainerReady() {
                return
            }
            try await Task.sleep(nanoseconds: 150_000_000)  // 150ms (was 500ms - faster polling for quicker startup)
        }

        throw DockerError.containerStartFailed("Container failed to become ready within \(Int(timeout)) seconds")
    }

    /// Check if browserless is ready to accept requests (private, used during startup)
    private func isContainerReady() async -> Bool {
        await isContainerResponsive()
    }

    /// Fast health check - just verify browserless endpoint is responsive
    /// Public method for AgentManager health checks (faster than docker stats)
    func isContainerResponsive() async -> Bool {
        guard let url = URL(string: "http://localhost:\(browserlessPort)/json/version") else {
            return false
        }

        do {
            let (_, response) = try await URLSession.shared.data(from: url)
            if let httpResponse = response as? HTTPURLResponse {
                return httpResponse.statusCode == 200
            }
        } catch {
            return false
        }

        return false
    }

    // MARK: - Helpers

    /// Find the docker executable path
    private func findDockerPath() -> String? {
        let possiblePaths = [
            "/usr/local/bin/docker",
            "/opt/homebrew/bin/docker",
            "/usr/bin/docker",
            "/Applications/Docker.app/Contents/Resources/bin/docker"
        ]

        for path in possiblePaths {
            if FileManager.default.fileExists(atPath: path) {
                return path
            }
        }
        return nil
    }

    /// Run a shell command and return the result (non-blocking via terminationHandler)
    private func runCommand(_ command: String, arguments: [String]) async throws -> CommandResult {
        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()

            // For docker command, find the actual path
            if command == "docker", let dockerPath = findDockerPath() {
                process.executableURL = URL(fileURLWithPath: dockerPath)
                process.arguments = arguments
            } else {
                process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                process.arguments = [command] + arguments
            }

            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            // Use terminationHandler instead of waitUntilExit() for non-blocking execution
            process.terminationHandler = { terminatedProcess in
                let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()

                let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
                let stderr = String(data: stderrData, encoding: .utf8) ?? ""

                continuation.resume(returning: CommandResult(
                    exitCode: terminatedProcess.terminationStatus,
                    stdout: stdout,
                    stderr: stderr
                ))
            }

            do {
                try process.run()
                // Process will complete in background, terminationHandler will resume continuation
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    /// Execute a shell command inside the running container
    func execShellCommand(_ script: String) async throws -> CommandResult {
        guard containerState == .running else {
            throw DockerError.commandFailed("Container is not running")
        }

        return try await runCommand("docker", arguments: [
            "exec", containerName, "sh", "-c", script
        ])
    }

    /// Execute a shell command and return just the stdout as String
    /// Convenience method for tool execution
    func execShellCommandString(_ script: String) async throws -> String {
        let result: CommandResult = try await execShellCommand(script)
        if result.exitCode != 0 && !result.stderr.isEmpty {
            throw DockerError.commandFailed(result.stderr)
        }
        return result.stdout
    }

    private func workspaceVolumeArguments() -> [String] {
        guard let path = workspaceHostURL?.path else {
            return []
        }
        return ["-v", "\(path):\(workspaceContainerPath)"]
    }
}

// MARK: - Configuration helpers

extension DockerManager {
    private static let portDefaultsKey = "AgentBrowserlessPort"
    private static let defaultBrowserlessPort = 3000
    private static let appSupportFolder = "OllamaUI"
    private static let portFileName = "agent-port"

    fileprivate static func resolveBrowserlessPort() -> Int {
        if let filePort = readPortFromFile() {
            return filePort
        }

        let userDefaults = UserDefaults.standard
        let storedValue = userDefaults.integer(forKey: portDefaultsKey)
        if storedValue >= 1 && storedValue <= 65535 {
            return storedValue
        }

        if let envValue = ProcessInfo.processInfo.environment["AGENT_BROWSERLESS_PORT"],
           let intValue = Int(envValue),
           (1...65535).contains(intValue) {
            return intValue
        }

        return defaultBrowserlessPort
    }

    private static func readPortFromFile() -> Int? {
        guard let fileURL = configFileURL(),
              let contents = try? String(contentsOf: fileURL, encoding: .utf8) else {
            return nil
        }

        let trimmed = contents.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(trimmed),
              (1...65535).contains(value) else {
            return nil
        }
        return value
    }

    private static func configFileURL() -> URL? {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }

        return appSupport
            .appendingPathComponent(appSupportFolder, isDirectory: true)
            .appendingPathComponent(portFileName, isDirectory: false)
    }

    fileprivate static func prepareWorkspaceDirectory(
        folderName: String,
        workspaceName: String,
        subdirectories: [String]
    ) -> URL? {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }

        let baseFolder = appSupport.appendingPathComponent(folderName, isDirectory: true)
        let workspaceFolder = baseFolder.appendingPathComponent(workspaceName, isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: workspaceFolder, withIntermediateDirectories: true)
            for subdir in subdirectories {
                let subdirURL = workspaceFolder.appendingPathComponent(subdir, isDirectory: true)
                try FileManager.default.createDirectory(at: subdirURL, withIntermediateDirectories: true)
            }
        } catch {
            print("[DockerManager] Failed to prepare workspace directory: \(error.localizedDescription)")
        }

        return workspaceFolder
    }
}

/// Result of a shell command execution
struct CommandResult {
    let exitCode: Int32
    let stdout: String
    let stderr: String
}

// MARK: - Browserless API

extension DockerManager {
    /// Get the browserless API base URL
    var browserlessURL: URL? {
        URL(string: "http://localhost:\(browserlessPort)")
    }

    /// Navigate to a URL and take a screenshot
    func navigateAndScreenshot(url: String) async throws -> Data? {
        guard containerState == .running else {
            throw DockerError.commandFailed("Container is not running")
        }

        guard let apiURL = browserlessURL?.appendingPathComponent("screenshot") else {
            throw DockerError.commandFailed("Invalid browserless URL")
        }

        var request = URLRequest(url: apiURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "url": url,
            "options": [
                "type": "png",
                "fullPage": false
            ]
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw DockerError.commandFailed("Screenshot request failed")
        }

        return data
    }

    /// Take a screenshot of the current page
    func takeScreenshot(url: String) async throws -> Data? {
        guard containerState == .running else {
            return nil
        }

        guard let apiURL = browserlessURL?.appendingPathComponent("screenshot") else {
            return nil
        }

        var request = URLRequest(url: apiURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let targetURL = url.isEmpty ? "about:blank" : url

        let body: [String: Any] = [
            "url": targetURL,
            "options": [
                "type": "png",
                "fullPage": false
            ]
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, _) = try await URLSession.shared.data(for: request)
        return data
    }
}
