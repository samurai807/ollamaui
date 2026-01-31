//
//  NativeAppendFileTool.swift
//  Ollama UI
//
//  Appends text to existing files (or creates them) without invoking Docker/Python.
//

import Foundation

/// Fast native append tool so agents don't need to shell out to Python for simple edits.
struct NativeAppendFileTool: AgentTool {
    static var name: String { "append_file" }

    static var description: String {
        "Append text to an existing file (creating it if needed). Faster and safer than using run_python for simple edits."
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "path",
                type: .string,
                description: "Relative path within the workspace (e.g., 'src/log.txt').",
                required: true
            ),
            ToolParameter(
                name: "content",
                type: .string,
                description: "Content to append to the file.",
                required: true
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Append to a changelog",
                arguments: [
                    "path": AnyCodableValue("CHANGELOG.md"),
                    "content": AnyCodableValue("## 1.0.1\n- Fix crash on launch\n")
                ],
                expectedOutput: "Appended 37 bytes to CHANGELOG.md"
            ),
            ToolExample(
                description: "Add a log entry",
                arguments: [
                    "path": AnyCodableValue("logs/session.log"),
                    "content": AnyCodableValue("[INFO] Job completed successfully\\n")
                ],
                expectedOutput: "Appended 35 bytes to logs/session.log"
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let startTime = Date()

        guard let path = arguments["path"] as? String else {
            throw ToolError.missingRequiredArgumentWithHint(
                argument: "path",
                tool: Self.name,
                receivedKeys: Array(arguments.keys)
            )
        }

        guard let content = arguments["content"] as? String else {
            throw ToolError.missingRequiredArgumentWithHint(
                argument: "content",
                tool: Self.name,
                receivedKeys: Array(arguments.keys)
            )
        }

        guard !path.contains("..") else {
            return ToolResult.failure(error: "Invalid path: directory traversal is not allowed.")
        }

        guard let resolved = await MainActor.run(body: {
            dockerManager.resolveWorkspacePath(for: path)
        }) else {
            return ToolResult.failure(error: "Workspace not configured. Activate agent mode first.")
        }

        let fileURL = URL(fileURLWithPath: resolved.fullPath)

        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: nil
            )

            let data = Data(content.utf8)
            let displayPath = resolved.workspaceRelativePath.isEmpty ? path : resolved.workspaceRelativePath

            if FileManager.default.fileExists(atPath: resolved.fullPath),
               let handle = try? FileHandle(forWritingTo: fileURL) {
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } else {
                try data.write(to: fileURL)
            }

            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.success(
                output: "Appended \(data.count) bytes to \(displayPath)",
                executionTime: executionTime,
                metadata: [
                    "path": AnyCodableValue(displayPath),
                    "bytes_appended": AnyCodableValue(data.count)
                ]
            )
        } catch {
            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.failure(from: error, executionTime: executionTime)
        }
    }
}
