//
//  NativeWriteFileTool.swift
//  Ollama UI
//
//  Native Swift tool for fast file creation (bypasses Docker for ~30x speed improvement)
//

import Foundation

/// Native file write tool that operates directly on the host filesystem
/// Much faster than Python/Docker approach (~5-20ms vs ~200-500ms)
struct NativeWriteFileTool: AgentTool {
    // MARK: - Tool Definition

    static var name: String { "write_file" }

    static var description: String {
        "Create or overwrite a file with content. Fast native implementation. Use this for simple file operations instead of run_python."
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "path",
                type: .string,
                description: "Relative path within workspace (e.g., 'src/index.html' or 'docs/readme.md')",
                required: true
            ),
            ToolParameter(
                name: "content",
                type: .string,
                description: "The content to write to the file",
                required: true
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Create an HTML file",
                arguments: [
                    "path": AnyCodableValue("index.html"),
                    "content": AnyCodableValue("<!DOCTYPE html>\n<html>\n<head><title>Hello</title></head>\n<body>Hello World</body>\n</html>")
                ],
                expectedOutput: "Created: index.html (95 bytes)"
            ),
            ToolExample(
                description: "Create a file in a subdirectory",
                arguments: [
                    "path": AnyCodableValue("src/utils/helpers.js"),
                    "content": AnyCodableValue("export function greet(name) {\n  return `Hello, ${name}!`;\n}")
                ],
                expectedOutput: "Created: src/utils/helpers.js (58 bytes)"
            ),
            ToolExample(
                description: "Create a markdown file",
                arguments: [
                    "path": AnyCodableValue("README.md"),
                    "content": AnyCodableValue("# My Project\n\nThis is a sample project.")
                ],
                expectedOutput: "Created: README.md (42 bytes)"
            )
        ]
    }

    // MARK: - Execution

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let startTime = Date()

        // Extract arguments with helpful error messages
        guard let path = arguments["path"] as? String else {
            throw ToolError.missingRequiredArgumentWithHint(
                argument: "path",
                tool: "write_file",
                receivedKeys: Array(arguments.keys)
            )
        }

        guard let content = arguments["content"] as? String else {
            throw ToolError.missingRequiredArgumentWithHint(
                argument: "content",
                tool: "write_file",
                receivedKeys: Array(arguments.keys)
            )
        }

        // Validate path (prevent directory traversal)
        guard !path.contains("..") else {
            return ToolResult.failure(error: "Invalid path: directory traversal not allowed")
        }

        // Get workspace path from dockerManager (session-aware)
        guard let pathInfo = await MainActor.run(body: {
            dockerManager.resolveWorkspacePath(for: path)
        }) else {
            return ToolResult.failure(error: "Workspace not configured")
        }

        let fullPath = pathInfo.fullPath
        let resolvedPath = pathInfo.workspaceRelativePath

        let displayPath = resolvedPath.isEmpty ? path : resolvedPath

        do {
            // Create parent directories if needed
            let directory = (fullPath as NSString).deletingLastPathComponent
            try FileManager.default.createDirectory(
                atPath: directory,
                withIntermediateDirectories: true,
                attributes: nil
            )

            // Write file
            try content.write(toFile: fullPath, atomically: true, encoding: .utf8)

            let executionTime = Date().timeIntervalSince(startTime)
            let byteCount = content.utf8.count

            return ToolResult.success(
                output: "Created: \(displayPath) (\(byteCount) bytes)",
                executionTime: executionTime,
                metadata: [
                    "path": AnyCodableValue(resolvedPath),
                    "requested_path": AnyCodableValue(path),
                    "bytes": AnyCodableValue(byteCount),
                    "full_path": AnyCodableValue(fullPath)
                ]
            )

        } catch {
            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.failure(from: error, executionTime: executionTime)
        }
    }
}
