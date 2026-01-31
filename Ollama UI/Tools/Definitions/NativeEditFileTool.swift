//
//  NativeEditFileTool.swift
//  Ollama UI
//
//  Native Swift tool for fast file editing (bypasses Docker for ~30x speed improvement)
//

import Foundation

/// Native file edit tool that operates directly on the host filesystem
/// Uses find-and-replace pattern like Claude Code's Edit tool
struct NativeEditFileTool: AgentTool {
    // MARK: - Tool Definition

    static var name: String { "edit_file" }

    static var description: String {
        "Edit a file by replacing specific text. Fast native implementation. The old_text must match exactly (including whitespace and indentation)."
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "path",
                type: .string,
                description: "Relative path within workspace (e.g., 'src/app.js')",
                required: true
            ),
            ToolParameter(
                name: "old_text",
                type: .string,
                description: "The exact text to find and replace (must match exactly)",
                required: true
            ),
            ToolParameter(
                name: "new_text",
                type: .string,
                description: "The replacement text",
                required: true
            ),
            ToolParameter(
                name: "replace_all",
                type: .bool,
                description: "Replace all occurrences instead of just the first",
                required: false,
                defaultValue: AnyCodableValue(false)
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Fix a typo",
                arguments: [
                    "path": AnyCodableValue("README.md"),
                    "old_text": AnyCodableValue("teh"),
                    "new_text": AnyCodableValue("the")
                ],
                expectedOutput: "Edited README.md: replaced 1 occurrence(s)"
            ),
            ToolExample(
                description: "Replace a function",
                arguments: [
                    "path": AnyCodableValue("src/utils.js"),
                    "old_text": AnyCodableValue("function greet() {\n  return 'Hello';\n}"),
                    "new_text": AnyCodableValue("function greet(name) {\n  return `Hello, ${name}!`;\n}")
                ],
                expectedOutput: "Edited src/utils.js: replaced 1 occurrence(s)"
            ),
            ToolExample(
                description: "Replace all occurrences",
                arguments: [
                    "path": AnyCodableValue("config.json"),
                    "old_text": AnyCodableValue("localhost"),
                    "new_text": AnyCodableValue("production.example.com"),
                    "replace_all": AnyCodableValue(true)
                ],
                expectedOutput: "Edited config.json: replaced 3 occurrence(s)"
            )
        ]
    }

    // MARK: - Execution

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let startTime = Date()
        let receivedKeys = Array(arguments.keys)

        // Extract arguments with helpful error messages
        guard let path = arguments["path"] as? String else {
            throw ToolError.missingRequiredArgumentWithHint(
                argument: "path",
                tool: "edit_file",
                receivedKeys: receivedKeys
            )
        }

        guard let oldText = arguments["old_text"] as? String else {
            throw ToolError.missingRequiredArgumentWithHint(
                argument: "old_text",
                tool: "edit_file",
                receivedKeys: receivedKeys
            )
        }

        guard let newText = arguments["new_text"] as? String else {
            throw ToolError.missingRequiredArgumentWithHint(
                argument: "new_text",
                tool: "edit_file",
                receivedKeys: receivedKeys
            )
        }

        let replaceAll = (arguments["replace_all"] as? Bool) ?? false

        // Validate path (prevent directory traversal)
        guard !path.contains("..") else {
            return ToolResult.failure(error: "Invalid path: directory traversal not allowed")
        }

        // Validate old_text is not empty
        guard !oldText.isEmpty else {
            return ToolResult.failure(error: "old_text cannot be empty")
        }

        // Get workspace path (session-aware)
        guard let pathInfo = await MainActor.run(body: {
            dockerManager.resolveWorkspacePath(for: path)
        }) else {
            return ToolResult.failure(error: "Workspace not configured")
        }

        let fullPath = pathInfo.fullPath
        let resolvedPath = pathInfo.workspaceRelativePath
        let displayPath = resolvedPath.isEmpty ? path : resolvedPath

        // Check if file exists
        guard FileManager.default.fileExists(atPath: fullPath) else {
            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.failure(error: "File not found: \(displayPath)", executionTime: executionTime)
        }

        do {
            var content = try String(contentsOfFile: fullPath, encoding: .utf8)

            // Check if old_text exists
            guard content.contains(oldText) else {
                let executionTime = Date().timeIntervalSince(startTime)
                let preview = String(oldText.prefix(50))
                return ToolResult.failure(
                    error: "Text not found in file. Looking for: \"\(preview)\(oldText.count > 50 ? "..." : "")\"",
                    executionTime: executionTime
                )
            }

            // Count occurrences
            let occurrences = content.components(separatedBy: oldText).count - 1

            // Perform replacement
            var replacedCount: Int
            if replaceAll {
                content = content.replacingOccurrences(of: oldText, with: newText)
                replacedCount = occurrences
            } else {
                if let range = content.range(of: oldText) {
                    content.replaceSubrange(range, with: newText)
                    replacedCount = 1
                } else {
                    replacedCount = 0
                }
            }

            // Write back
            try content.write(toFile: fullPath, atomically: true, encoding: .utf8)

            let executionTime = Date().timeIntervalSince(startTime)

            return ToolResult.success(
                output: "Edited \(displayPath): replaced \(replacedCount) occurrence(s)",
                executionTime: executionTime,
                metadata: [
                    "path": AnyCodableValue(resolvedPath),
                    "requested_path": AnyCodableValue(path),
                    "replacements": AnyCodableValue(replacedCount),
                    "total_occurrences": AnyCodableValue(occurrences)
                ]
            )

        } catch {
            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.failure(from: error, executionTime: executionTime)
        }
    }
}
