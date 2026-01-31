//
//  NodeExecutor.swift
//  Ollama UI
//
//  Provides Node.js execution within the agent sandbox
//

import Foundation

struct NodeExecutionResult {
    let stdout: String
    let stderr: String
    let exitCode: Int32
    let scriptPath: String
}

enum NodeExecutorError: LocalizedError {
    case workspaceUnavailable
    case containerNotRunning
    case commandFailed(String)
    case nodeNotAvailable

    var errorDescription: String? {
        switch self {
        case .workspaceUnavailable:
            return "Workspace path unavailable."
        case .containerNotRunning:
            return "Agent executor container is not running. Please run scripts/setup-agent-container.sh --rebuild."
        case .commandFailed(let message):
            return "Node.js execution failed: \(message)"
        case .nodeNotAvailable:
            return "Node.js is not available in the container. Run scripts/setup-agent-container.sh --rebuild to install it."
        }
    }
}

/// Executes Node.js/JavaScript code - natively or inside the shared Docker workspace
final class NodeExecutor {
    private let containerName = "ollama-ui-python-executor"  // Same container, now with Node.js
    private let workspaceProvider: () -> String?
    private let sessionRelativePathProvider: () -> String?
    private let containerBaseProvider: () -> String
    private let fileManager = FileManager.default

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

    /// Ensure the container is available and has Node.js
    func ensureReady() throws {
        print("[NodeExecutor] Checking if container '\(containerName)' is running...")
        let result = try runDockerCommand(arguments: [
            "inspect", "-f", "{{.State.Running}}", containerName
        ])

        guard result.exitCode == 0,
              result.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "true" else {
            print("[NodeExecutor] Container check failed!")
            throw NodeExecutorError.containerNotRunning
        }

        // Verify Node.js is available
        let nodeCheck = try runDockerCommand(arguments: [
            "exec", containerName, "node", "--version"
        ])

        if nodeCheck.exitCode != 0 {
            print("[NodeExecutor] Node.js not available in container")
            throw NodeExecutorError.nodeNotAvailable
        }

        print("[NodeExecutor] Container is ready with Node.js \(nodeCheck.stdout.trimmingCharacters(in: .whitespacesAndNewlines))")
    }

    /// Execute JavaScript/Node.js code - uses native execution by default for speed
    func run(code: String, label: String? = nil, useTypeScript: Bool = false) throws -> NodeExecutionResult {
        // TypeScript requires Docker container with tsx installed
        if useTypeScript {
            return try runDocker(code: code, label: label, useTypeScript: true)
        }

        // Try native execution first if enabled
        if useNativeExecution {
            do {
                return try runNative(code: code, label: label)
            } catch {
                print("[NodeExecutor] Native execution failed, falling back to Docker: \(error)")
                // Fall through to Docker execution
            }
        }

        return try runDocker(code: code, label: label, useTypeScript: false)
    }

    /// Execute JavaScript code using native Swift Process (faster, ~30x improvement)
    func runNative(code: String, label: String? = nil) throws -> NodeExecutionResult {
        guard let workspacePath = workspaceProvider() else {
            throw NodeExecutorError.workspaceUnavailable
        }

        // Create or reuse native executor
        let executor = getOrCreateNativeExecutor(workspacePath: workspacePath)

        // Run synchronously using a semaphore (for compatibility with existing sync API)
        var result: NativeExecutionResult?
        var executionError: Error?

        let semaphore = DispatchSemaphore(value: 0)

        Task {
            do {
                result = try await executor.executeNode(code: code, label: label)
            } catch {
                executionError = error
            }
            semaphore.signal()
        }

        semaphore.wait()

        if let error = executionError {
            throw NodeExecutorError.commandFailed(error.localizedDescription)
        }

        guard let res = result else {
            throw NodeExecutorError.commandFailed("No result from native execution")
        }

        return NodeExecutionResult(
            stdout: res.stdout,
            stderr: res.stderr,
            exitCode: res.exitCode,
            scriptPath: res.scriptPath ?? ""
        )
    }

    /// Execute JavaScript/Node.js code using Docker container
    func runDocker(code: String, label: String? = nil, useTypeScript: Bool = false) throws -> NodeExecutionResult {
        guard let workspacePath = workspaceProvider() else {
            throw NodeExecutorError.workspaceUnavailable
        }

        let relativeSession = sessionRelativePathProvider() ?? ""
        var hostURL = URL(fileURLWithPath: workspacePath, isDirectory: true)
        var containerPath = containerBaseProvider()

        if !relativeSession.isEmpty {
            hostURL.appendPathComponent(relativeSession, isDirectory: true)
            containerPath += "/\(relativeSession)"
        }

        hostURL.appendPathComponent("node_runs", isDirectory: true)
        containerPath += "/node_runs"

        try fileManager.createDirectory(at: hostURL, withIntermediateDirectories: true)

        let ext = useTypeScript ? "ts" : "js"
        let filename = generateFilename(prefix: label, extension: ext)
        let hostScriptURL = hostURL.appendingPathComponent(filename)
        try code.write(to: hostScriptURL, atomically: true, encoding: .utf8)

        let containerScriptPath = "\(containerPath)/\(filename)"

        // Use tsx for TypeScript, node for JavaScript
        let runtime = useTypeScript ? "tsx" : "node"
        let execResult = try runDockerCommand(arguments: [
            "exec", containerName, runtime, containerScriptPath
        ])

        return NodeExecutionResult(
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

    /// Execute npm command
    func runNpm(command: String, workingDir: String? = nil) throws -> NodeExecutionResult {
        var args = ["exec", containerName]

        if let dir = workingDir {
            args += ["-w", dir]
        }

        args += ["npm"] + command.split(separator: " ").map(String.init)

        let result = try runDockerCommand(arguments: args)

        return NodeExecutionResult(
            stdout: result.stdout,
            stderr: result.stderr,
            exitCode: result.exitCode,
            scriptPath: ""
        )
    }

    private func generateFilename(prefix: String?, extension ext: String) -> String {
        let uuid = UUID().uuidString.prefix(8)
        if let prefix = prefix?.replacingOccurrences(of: " ", with: "_") {
            return "\(prefix)_\(uuid).\(ext)"
        }
        return "snippet_\(uuid).\(ext)"
    }

    private func runDockerCommand(arguments: [String]) throws -> CommandResult {
        let process = Process()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()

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
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["docker"] + arguments
        }

        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        print("[NodeExecutor] Running: \(process.executableURL?.path ?? "?") \(process.arguments?.joined(separator: " ") ?? "")")

        do {
            try process.run()
        } catch {
            print("[NodeExecutor] Process failed to start: \(error)")
            throw NodeExecutorError.commandFailed(error.localizedDescription)
        }

        process.waitUntilExit()

        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()

        let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
        let stderr = String(data: stderrData, encoding: .utf8) ?? ""

        return CommandResult(exitCode: process.terminationStatus, stdout: stdout, stderr: stderr)
    }
}
