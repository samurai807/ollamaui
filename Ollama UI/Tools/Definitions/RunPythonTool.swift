//
//  RunPythonTool.swift
//  Ollama UI
//
//  Executes Python code snippets through the PythonExecutor
//

import Foundation

struct RunPythonTool: AgentTool {
    static var name: String { "run_python" }

    static var description: String {
        "Execute Python code inside the sandboxed workspace for tasks that can't be handled by native tools. Valid intents: external_api, data_processing, automation."
    }

    static var allowedIntents: Set<String> {
        ["external_api", "data_processing", "automation"]
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "code",
                type: .string,
                description: "Python code to execute. Also accepts the relative path to a .py file in the workspace.",
                required: true
            ),
            ToolParameter(
                name: "intent",
                type: .string,
                description: "Purpose of the script (external_api, data_processing, automation). Required to prevent casual misuse.",
                required: true
            ),
            ToolParameter(
                name: "label",
                type: .string,
                description: "Optional label for the script file",
                required: false
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Print diagnostic info",
                arguments: [
                    "code": AnyCodableValue("""
import platform
print(platform.python_version())
"""),
                    "intent": AnyCodableValue("data_processing")
                ],
                expectedOutput: "3.11.9"
            ),
            ToolExample(
                description: "Fetch and parse JSON",
                arguments: [
                    "code": AnyCodableValue("""
import json, urllib.request
data = json.load(urllib.request.urlopen('https://api.github.com'))
print(data['current_user_url'])
"""),
                    "intent": AnyCodableValue("external_api")
                ],
                expectedOutput: "https://api.github.com/user"
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        guard let code = arguments["code"] as? String else {
            throw ToolError.missingRequiredArgumentWithHint(
                argument: "code",
                tool: "run_python",
                receivedKeys: Array(arguments.keys)
            )
        }

        guard let intent = arguments["intent"] as? String else {
            throw ToolError.missingRequiredArgumentWithHint(
                argument: "intent",
                tool: "run_python",
                receivedKeys: Array(arguments.keys)
            )
        }

        guard Self.allowedIntents.contains(intent) else {
            return ToolResult.failure(
                error: "Invalid intent '\(intent)'. Use one of: \(Self.allowedIntents.joined(separator: ", "))."
            )
        }

        if let restriction = Self.restrictionReason(for: code) {
            return ToolResult.failure(error: restriction)
        }

        let label = arguments["label"] as? String
        let workspacePath = await MainActor.run { dockerManager.workspaceHostPath }
        let sessionPath = await MainActor.run { dockerManager.sessionRelativePath }
        let containerBasePath = await MainActor.run { dockerManager.workspaceMountPoint }
        let executor = PythonExecutor(
            workspaceProvider: { workspacePath },
            sessionRelativePathProvider: { sessionPath },
            containerBaseProvider: { containerBasePath }
        )

        var codeToRun = code
        var resolvedSourcePath: String?
        var scriptLabel = label

        if let pathInfo = await resolveScriptPathIfNeeded(from: code, dockerManager: dockerManager) {
            resolvedSourcePath = pathInfo.workspaceRelativePath
            if scriptLabel == nil {
                let labelSource = resolvedSourcePath ?? pathInfo.workspaceRelativePath
                let candidate = (labelSource as NSString).lastPathComponent
                scriptLabel = candidate.isEmpty ? labelSource : candidate
            }

            do {
                codeToRun = try String(contentsOfFile: pathInfo.fullPath, encoding: .utf8)
            } catch {
                return ToolResult.failure(
                    error: "Failed to read script at \(resolvedSourcePath ?? pathInfo.fullPath): \(error.localizedDescription)"
                )
            }

            if codeToRun.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return ToolResult.failure(error: "Script \(resolvedSourcePath ?? pathInfo.fullPath) is empty. Write code to the file before running it.")
            }
        }

        do {
            try executor.ensureReady()
            let result = try executor.run(code: codeToRun, label: scriptLabel)

            if result.exitCode == 0 {
                var metadata: [String: AnyCodableValue] = [
                    "script_path": AnyCodableValue(result.scriptPath),
                    "intent": AnyCodableValue(intent)
                ]
                if let sourcePath = resolvedSourcePath {
                    metadata["source_path"] = AnyCodableValue(sourcePath)
                }
                return ToolResult.success(
                    output: result.stdout,
                    executionTime: 0,
                    metadata: metadata
                )
            } else {
                let combinedError = result.stderr.isEmpty ? "Exit code \(result.exitCode)" : result.stderr
                var metadata: [String: AnyCodableValue] = [
                    "script_path": AnyCodableValue(result.scriptPath),
                    "intent": AnyCodableValue(intent)
                ]
                if let sourcePath = resolvedSourcePath {
                    metadata["source_path"] = AnyCodableValue(sourcePath)
                }
                return ToolResult.failure(
                    error: combinedError,
                    executionTime: 0,
                    metadata: metadata
                )
            }
        } catch {
            return ToolResult.failure(from: error, executionTime: 0)
        }
    }

    /// Determine if the code is trying to perform work that should use native tools instead.
    static func restrictionReason(for code: String) -> String? {
        let lower = code.lowercased()
        guard lower.contains("agent_tools") else { return nil }

        let discouraged: [String: String] = [
            "write_file": "Use the native write_file/append_file tools instead of run_python for writing files.",
            "append_file": "Use append_file for adding to files instead of embedding it inside run_python.",
            "read_file": "Use native_read_file to inspect files.",
            "mkdir": "Use mkdir to create directories.",
            "list_files": "Use list_files or tree for directory listings.",
            "tree": "Use the tree tool for directory structures.",
            "delete_file": "Use delete_file to remove files.",
            "copy_file": "Use copy_file for duplicating files/directories.",
            "move_file": "Use move_file for renames and moves."
        ]

        for (function, message) in discouraged {
            if lower.contains("agent_tools.\(function)") ||
                lower.contains("from agent_tools import \(function)") {
                return message
            }
        }

        return nil
    }

    /// If the code argument looks like a script path, resolve it to an absolute path.
    private func resolveScriptPathIfNeeded(
        from code: String,
        dockerManager: DockerManager
    ) async -> (fullPath: String, workspaceRelativePath: String)? {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.looksLikePythonFileReference(trimmed) else {
            return nil
        }

        guard let pathInfo = await MainActor.run(body: {
            dockerManager.resolveWorkspacePath(for: trimmed)
        }) else {
            return nil
        }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: pathInfo.fullPath, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return nil
        }

        return pathInfo
    }

    private static func looksLikePythonFileReference(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        if text.contains("\n") { return false }
        if text.contains(";") { return false }
        return text.hasSuffix(".py")
    }
}
