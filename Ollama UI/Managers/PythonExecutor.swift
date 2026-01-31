//
//  PythonExecutor.swift
//  Ollama UI
//
//  Provides a persistent Python interpreter within the agent sandbox
//

import Foundation

struct PythonExecutionResult {
    let stdout: String
    let stderr: String
    let exitCode: Int32
    let scriptPath: String
}

enum PythonExecutorError: LocalizedError {
    case workspaceUnavailable
    case containerNotRunning
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .workspaceUnavailable:
            return "Workspace path unavailable."
        case .containerNotRunning:
            return "Python executor container is not running. Please run scripts/setup-agent-container.sh."
        case .commandFailed(let message):
            return "Python execution failed: \(message)"
        }
    }
}

/// Executes Python snippets - natively or inside the shared Docker workspace
final class PythonExecutor {
    private let containerName = "ollama-ui-python-executor"
    private let workspaceProvider: () -> String?
    private let sessionRelativePathProvider: () -> String?
    private let containerBaseProvider: () -> String
    private let fileManager = FileManager.default

    // Ready state caching to avoid docker inspect on every execution
    private var lastReadyCheck: Date?
    private let readyCacheDuration: TimeInterval = 300  // 5 minutes

    /// When true, uses native Swift Process execution (faster, ~30x improvement)
    /// When false, uses Docker container execution (for complex dependencies)
    var useNativeExecution: Bool = true

    /// Cached native executor for reuse
    private var nativeExecutor: NativeCodeExecutor?

    init(
        workspaceProvider: @escaping () -> String?,
        sessionRelativePathProvider: @escaping () -> String?,
        containerBaseProvider: @escaping () -> String
    ) {
        self.workspaceProvider = workspaceProvider
        self.sessionRelativePathProvider = sessionRelativePathProvider
        self.containerBaseProvider = containerBaseProvider
    }

    /// Invalidate the ready state cache (call when container might have stopped)
    func invalidateReadyCache() {
        lastReadyCheck = nil
    }

    /// Ensure the python container is available (with caching to avoid repeated docker inspect calls)
    func ensureReady() throws {
        // Use cached ready state if within cache duration
        if let lastCheck = lastReadyCheck,
           Date().timeIntervalSince(lastCheck) < readyCacheDuration {
            print("[PythonExecutor] Using cached ready state (checked \(Int(Date().timeIntervalSince(lastCheck)))s ago)")
            return
        }

        print("[PythonExecutor] Checking if container '\(containerName)' is running...")
        let result = try runDockerCommand(arguments: [
            "inspect", "-f", "{{.State.Running}}", containerName
        ])

        print("[PythonExecutor] docker inspect result: exitCode=\(result.exitCode), stdout='\(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines))', stderr='\(result.stderr)'")

        guard result.exitCode == 0,
              result.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "true" else {
            print("[PythonExecutor] Container check failed!")
            lastReadyCheck = nil  // Clear cache on failure
            throw PythonExecutorError.containerNotRunning
        }
        print("[PythonExecutor] Container is ready!")
        lastReadyCheck = Date()  // Cache successful check
    }

    /// Execute Python code - uses native execution by default for speed
    func run(code: String, label: String? = nil) throws -> PythonExecutionResult {
        // Try native execution first if enabled
        if useNativeExecution {
            do {
                return try runNative(code: code, label: label)
            } catch {
                print("[PythonExecutor] Native execution failed, falling back to Docker: \(error)")
                // Fall through to Docker execution
            }
        }

        return try runDocker(code: code, label: label)
    }

    /// Execute Python code using native Swift Process (faster, ~30x improvement)
    func runNative(code: String, label: String? = nil) throws -> PythonExecutionResult {
        guard let workspacePath = workspaceProvider() else {
            throw PythonExecutorError.workspaceUnavailable
        }

        // Create or reuse native executor
        let executor = getOrCreateNativeExecutor(workspacePath: workspacePath)

        // Run synchronously using a semaphore (for compatibility with existing sync API)
        var result: NativeExecutionResult?
        var executionError: Error?

        let semaphore = DispatchSemaphore(value: 0)

        Task {
            do {
                result = try await executor.executePython(code: code, label: label)
            } catch {
                executionError = error
            }
            semaphore.signal()
        }

        semaphore.wait()

        if let error = executionError {
            throw PythonExecutorError.commandFailed(error.localizedDescription)
        }

        guard let res = result else {
            throw PythonExecutorError.commandFailed("No result from native execution")
        }

        return PythonExecutionResult(
            stdout: res.stdout,
            stderr: res.stderr,
            exitCode: res.exitCode,
            scriptPath: res.scriptPath ?? ""
        )
    }

    /// Execute Python code using Docker container
    func runDocker(code: String, label: String? = nil) throws -> PythonExecutionResult {
        guard let workspacePath = workspaceProvider() else {
            throw PythonExecutorError.workspaceUnavailable
        }

        let relativeSession = sessionRelativePathProvider() ?? ""
        var hostURL = URL(fileURLWithPath: workspacePath, isDirectory: true)
        var containerPath = containerBaseProvider()

        if !relativeSession.isEmpty {
            hostURL.appendPathComponent(relativeSession, isDirectory: true)
            containerPath += "/\(relativeSession)"
        }

        hostURL.appendPathComponent("python_runs", isDirectory: true)
        containerPath += "/python_runs"

        try fileManager.createDirectory(at: hostURL, withIntermediateDirectories: true)

        let filename = generateFilename(prefix: label)
        let hostScriptURL = hostURL.appendingPathComponent(filename)
        try code.write(to: hostScriptURL, atomically: true, encoding: .utf8)

        let containerScriptPath = "\(containerPath)/\(filename)"
        let execResult = try runDockerCommand(arguments: [
            "exec", containerName, "python3", containerScriptPath
        ])

        return PythonExecutionResult(
            stdout: execResult.stdout,
            stderr: execResult.stderr,
            exitCode: execResult.exitCode,
            scriptPath: hostScriptURL.path
        )
    }

    /// Get or create native executor for the workspace
    private func getOrCreateNativeExecutor(workspacePath: String) -> NativeCodeExecutor {
        if let existing = nativeExecutor {
            return existing
        }

        let relativeSession = sessionRelativePathProvider() ?? ""
        var hostURL = URL(fileURLWithPath: workspacePath, isDirectory: true)

        if !relativeSession.isEmpty {
            hostURL.appendPathComponent(relativeSession, isDirectory: true)
        }

        let executor = NativeCodeExecutor(workspacePath: hostURL)
        nativeExecutor = executor
        return executor
    }

    private func generateFilename(prefix: String?) -> String {
        let uuid = UUID().uuidString.prefix(8)
        if let prefix = prefix?.replacingOccurrences(of: " ", with: "_") {
            return "\(prefix)_\(uuid).py"
        }
        return "snippet_\(uuid).py"
    }

    private func runDockerCommand(arguments: [String]) throws -> CommandResult {
        let process = Process()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()

        // Try to find docker in common locations (GUI apps often have limited PATH)
        let dockerPaths = [
            "/usr/local/bin/docker",
            "/opt/homebrew/bin/docker",
            "/usr/bin/docker"
        ]

        var dockerPath: String?
        for path in dockerPaths {
            if FileManager.default.fileExists(atPath: path) {
                dockerPath = path
                break
            }
        }

        if let path = dockerPath {
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
        } else {
            // Fallback to env
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["docker"] + arguments
        }

        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        print("[PythonExecutor] Running: \(process.executableURL?.path ?? "?") \(process.arguments?.joined(separator: " ") ?? "")")

        do {
            try process.run()
        } catch {
            print("[PythonExecutor] Process failed to start: \(error)")
            throw PythonExecutorError.commandFailed(error.localizedDescription)
        }

        process.waitUntilExit()

        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()

        let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
        let stderr = String(data: stderrData, encoding: .utf8) ?? ""

        return CommandResult(exitCode: process.terminationStatus, stdout: stdout, stderr: stderr)
    }
}
