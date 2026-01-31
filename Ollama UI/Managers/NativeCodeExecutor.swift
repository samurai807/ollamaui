//
//  NativeCodeExecutor.swift
//  Ollama UI
//
//  Native code execution using Swift Process (bypasses Docker for faster execution)
//

import Foundation
@preconcurrency import Dispatch

// MARK: - Execution Result

/// Result of a native code execution
struct NativeExecutionResult {
    let stdout: String
    let stderr: String
    let exitCode: Int32
    let executionTime: TimeInterval
    let scriptPath: String?

    var success: Bool {
        exitCode == 0
    }

    var output: String {
        if !stdout.isEmpty && !stderr.isEmpty {
            return stdout + "\n[stderr]\n" + stderr
        }
        return stdout.isEmpty ? stderr : stdout
    }
}

// MARK: - Errors

enum NativeCodeExecutorError: LocalizedError {
    case pythonNotFound
    case nodeNotFound
    case workspaceUnavailable
    case executionFailed(String)
    case timeout
    case scriptWriteFailed(Error)

    var errorDescription: String? {
        switch self {
        case .pythonNotFound:
            return "Python not found. Install Python 3 via Homebrew: brew install python3"
        case .nodeNotFound:
            return "Node.js not found. Install via Homebrew: brew install node"
        case .workspaceUnavailable:
            return "Workspace path not configured"
        case .executionFailed(let message):
            return "Execution failed: \(message)"
        case .timeout:
            return "Execution timed out"
        case .scriptWriteFailed(let error):
            return "Failed to write script file: \(error.localizedDescription)"
        }
    }
}

// MARK: - Native Code Executor

/// Executes Python and Node.js code natively without Docker
/// Provides ~30x speed improvement over Docker-based execution
final class NativeCodeExecutor {
    // MARK: - Configuration

    /// Default Python interpreter paths to try
    static let pythonPaths = [
        "/opt/homebrew/bin/python3",  // Apple Silicon Homebrew
        "/usr/local/bin/python3",      // Intel Homebrew
        "/usr/bin/python3",            // System Python
        "/opt/homebrew/bin/python",
        "/usr/local/bin/python"
    ]

    /// Default Node.js paths to try
    static let nodePaths = [
        "/opt/homebrew/bin/node",      // Apple Silicon Homebrew
        "/usr/local/bin/node",         // Intel Homebrew
        "/usr/bin/node"                // System Node
    ]

    /// Default timeout for script execution
    static let defaultTimeout: TimeInterval = 30.0

    // MARK: - Properties

    private let workspacePath: URL
    private let fileManager = FileManager.default
    private var cachedPythonPath: String?
    private var cachedNodePath: String?

    // MARK: - Initialization

    init(workspacePath: URL) {
        self.workspacePath = workspacePath
    }

    // MARK: - Python Execution

    /// Execute Python code natively
    /// - Parameters:
    ///   - code: Python source code to execute
    ///   - label: Optional label for the script file
    ///   - timeout: Execution timeout in seconds
    /// - Returns: Execution result with stdout, stderr, and exit code
    func executePython(
        code: String,
        label: String? = nil,
        timeout: TimeInterval = defaultTimeout
    ) async throws -> NativeExecutionResult {
        let pythonPath = try findPython()
        let scriptPath = writeScript(code: code, extension: "py", label: label)

        defer {
            // Clean up script file after execution
            try? fileManager.removeItem(atPath: scriptPath)
        }

        return try await executeProcess(
            executable: pythonPath,
            arguments: ["-u", scriptPath],  // -u for unbuffered output
            workingDirectory: workspacePath,
            timeout: timeout,
            scriptPath: scriptPath
        )
    }

    /// Execute Python code with pip package installation support
    func executePythonWithPackages(
        code: String,
        packages: [String],
        label: String? = nil,
        timeout: TimeInterval = 60.0
    ) async throws -> NativeExecutionResult {
        // Install packages first if needed
        if !packages.isEmpty {
            let pipResult = try await installPipPackages(packages)
            if !pipResult.success {
                return pipResult
            }
        }

        return try await executePython(code: code, label: label, timeout: timeout)
    }

    /// Install pip packages
    private func installPipPackages(_ packages: [String]) async throws -> NativeExecutionResult {
        let pythonPath = try findPython()

        return try await executeProcess(
            executable: pythonPath,
            arguments: ["-m", "pip", "install", "--quiet"] + packages,
            workingDirectory: workspacePath,
            timeout: 120.0,
            scriptPath: nil
        )
    }

    // MARK: - Node.js Execution

    /// Execute Node.js code natively
    /// - Parameters:
    ///   - code: JavaScript source code to execute
    ///   - label: Optional label for the script file
    ///   - timeout: Execution timeout in seconds
    /// - Returns: Execution result with stdout, stderr, and exit code
    func executeNode(
        code: String,
        label: String? = nil,
        timeout: TimeInterval = defaultTimeout
    ) async throws -> NativeExecutionResult {
        let nodePath = try findNode()
        let scriptPath = writeScript(code: code, extension: "js", label: label)

        defer {
            try? fileManager.removeItem(atPath: scriptPath)
        }

        return try await executeProcess(
            executable: nodePath,
            arguments: [scriptPath],
            workingDirectory: workspacePath,
            timeout: timeout,
            scriptPath: scriptPath
        )
    }

    /// Execute Node.js code with npm package installation support
    func executeNodeWithPackages(
        code: String,
        packages: [String],
        label: String? = nil,
        timeout: TimeInterval = 60.0
    ) async throws -> NativeExecutionResult {
        // Install packages first if needed
        if !packages.isEmpty {
            let npmResult = try await installNpmPackages(packages)
            if !npmResult.success {
                return npmResult
            }
        }

        return try await executeNode(code: code, label: label, timeout: timeout)
    }

    /// Install npm packages
    private func installNpmPackages(_ packages: [String]) async throws -> NativeExecutionResult {
        let npmPaths = [
            "/opt/homebrew/bin/npm",
            "/usr/local/bin/npm",
            "/usr/bin/npm"
        ]

        guard let npmPath = npmPaths.first(where: { fileManager.fileExists(atPath: $0) }) else {
            throw NativeCodeExecutorError.nodeNotFound
        }

        return try await executeProcess(
            executable: npmPath,
            arguments: ["install", "--silent"] + packages,
            workingDirectory: workspacePath,
            timeout: 120.0,
            scriptPath: nil
        )
    }

    // MARK: - Shell Execution

    /// Execute a shell command
    /// - Parameters:
    ///   - command: Shell command to execute
    ///   - timeout: Execution timeout in seconds
    /// - Returns: Execution result
    func executeShell(
        command: String,
        timeout: TimeInterval = defaultTimeout
    ) async throws -> NativeExecutionResult {
        return try await executeProcess(
            executable: "/bin/bash",
            arguments: ["-c", command],
            workingDirectory: workspacePath,
            timeout: timeout,
            scriptPath: nil
        )
    }

    // MARK: - Interpreter Discovery

    /// Find the Python interpreter
    private func findPython() throws -> String {
        if let cached = cachedPythonPath {
            return cached
        }

        for path in Self.pythonPaths {
            if fileManager.fileExists(atPath: path) {
                cachedPythonPath = path
                return path
            }
        }

        // Try using 'which' as fallback
        if let path = findExecutable(named: "python3") ?? findExecutable(named: "python") {
            cachedPythonPath = path
            return path
        }

        throw NativeCodeExecutorError.pythonNotFound
    }

    /// Find the Node.js interpreter
    private func findNode() throws -> String {
        if let cached = cachedNodePath {
            return cached
        }

        for path in Self.nodePaths {
            if fileManager.fileExists(atPath: path) {
                cachedNodePath = path
                return path
            }
        }

        // Try using 'which' as fallback
        if let path = findExecutable(named: "node") {
            cachedNodePath = path
            return path
        }

        throw NativeCodeExecutorError.nodeNotFound
    }

    /// Find an executable using 'which'
    private func findExecutable(named name: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/which")
        process.arguments = [name]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()

            if process.terminationStatus == 0 {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                if let path = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !path.isEmpty {
                    return path
                }
            }
        } catch {
            // Ignore errors from which command
        }

        return nil
    }

    // MARK: - Script Management

    /// Write code to a temporary script file
    private func writeScript(code: String, extension ext: String, label: String?) -> String {
        let scriptsDir = workspacePath.appendingPathComponent("scripts", isDirectory: true)

        // Ensure scripts directory exists
        try? fileManager.createDirectory(at: scriptsDir, withIntermediateDirectories: true)

        // Generate unique filename
        let timestamp = Int(Date().timeIntervalSince1970 * 1000)
        let labelPart = label?.replacingOccurrences(of: " ", with: "_") ?? "script"
        let filename = "\(labelPart)_\(timestamp).\(ext)"
        let scriptPath = scriptsDir.appendingPathComponent(filename).path

        do {
            try code.write(toFile: scriptPath, atomically: true, encoding: .utf8)
        } catch {
            // If we can't write to the scripts directory, use a temp file
            let tempPath = NSTemporaryDirectory() + filename
            try? code.write(toFile: tempPath, atomically: true, encoding: .utf8)
            return tempPath
        }

        return scriptPath
    }

    // MARK: - Process Execution

    /// Execute a process with timeout support
    private func executeProcess(
        executable: String,
        arguments: [String],
        workingDirectory: URL,
        timeout: TimeInterval,
        scriptPath: String?
    ) async throws -> NativeExecutionResult {
        let startTime = Date()

        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.currentDirectoryURL = workingDirectory

            // Set up environment
            var environment = ProcessInfo.processInfo.environment
            environment["PYTHONUNBUFFERED"] = "1"
            environment["NODE_NO_WARNINGS"] = "1"
            process.environment = environment

            // Capture stdout and stderr
            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            // Set up timeout
            let timeoutWorkItem = DispatchWorkItem {
                if process.isRunning {
                    process.terminate()
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timeoutWorkItem)

            do {
                try process.run()

                // Read output in background
                DispatchQueue.global().async {
                    process.waitUntilExit()
                    timeoutWorkItem.cancel()

                    let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()

                    let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
                    let stderr = String(data: stderrData, encoding: .utf8) ?? ""
                    let executionTime = Date().timeIntervalSince(startTime)

                    let result = NativeExecutionResult(
                        stdout: stdout,
                        stderr: stderr,
                        exitCode: process.terminationStatus,
                        executionTime: executionTime,
                        scriptPath: scriptPath
                    )

                    continuation.resume(returning: result)
                }
            } catch {
                timeoutWorkItem.cancel()
                continuation.resume(throwing: NativeCodeExecutorError.executionFailed(error.localizedDescription))
            }
        }
    }

    // MARK: - Utility Methods

    /// Check if Python is available
    var isPythonAvailable: Bool {
        (try? findPython()) != nil
    }

    /// Check if Node.js is available
    var isNodeAvailable: Bool {
        (try? findNode()) != nil
    }

    /// Get Python version
    func getPythonVersion() async -> String? {
        guard let pythonPath = try? findPython() else { return nil }

        do {
            let result = try await executeProcess(
                executable: pythonPath,
                arguments: ["--version"],
                workingDirectory: workspacePath,
                timeout: 5.0,
                scriptPath: nil
            )
            return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }

    /// Get Node.js version
    func getNodeVersion() async -> String? {
        guard let nodePath = try? findNode() else { return nil }

        do {
            let result = try await executeProcess(
                executable: nodePath,
                arguments: ["--version"],
                workingDirectory: workspacePath,
                timeout: 5.0,
                scriptPath: nil
            )
            return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }
}

// MARK: - Convenience Extensions

extension NativeCodeExecutor {
    /// Create an executor using the DockerManager's workspace path
    @MainActor
    static func fromDockerManager(_ dockerManager: DockerManager) -> NativeCodeExecutor? {
        guard let hostPath = dockerManager.workspaceHostPath else { return nil }
        var workspacePath = URL(fileURLWithPath: hostPath, isDirectory: true)

        if let sessionPath = dockerManager.sessionRelativePath {
            workspacePath.appendPathComponent(sessionPath, isDirectory: true)
        }

        return NativeCodeExecutor(workspacePath: workspacePath)
    }
}
