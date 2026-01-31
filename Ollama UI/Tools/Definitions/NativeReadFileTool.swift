//
//  NativeReadFileTool.swift
//  Ollama UI
//
//  Native Swift tool for fast file reading (bypasses Docker for ~30x speed improvement)
//

import Foundation

/// Native file read tool that operates directly on the host filesystem
/// Much faster than Docker-based read_file (~5-20ms vs ~200-500ms)
struct NativeReadFileTool: AgentTool {
    // MARK: - Tool Definition

    static var name: String { "native_read_file" }

    static var description: String {
        "Read contents of a file from the workspace. Fast native implementation. Returns content with line numbers."
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "path",
                type: .string,
                description: "Relative path within workspace (e.g., 'src/index.html')",
                required: true
            ),
            ToolParameter(
                name: "start_line",
                type: .int,
                description: "Line number to start reading from (1-indexed)",
                required: false,
                defaultValue: AnyCodableValue(1)
            ),
            ToolParameter(
                name: "max_lines",
                type: .int,
                description: "Maximum number of lines to read",
                required: false,
                defaultValue: AnyCodableValue(500)
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Read entire file",
                arguments: ["path": AnyCodableValue("README.md")],
                expectedOutput: "     1: # My Project\n     2: \n     3: Description here..."
            ),
            ToolExample(
                description: "Read specific lines",
                arguments: [
                    "path": AnyCodableValue("src/app.js"),
                    "start_line": AnyCodableValue(10),
                    "max_lines": AnyCodableValue(20)
                ],
                expectedOutput: "    10: function main() {\n    11:   // code..."
            )
        ]
    }

    // MARK: - Execution

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let startTime = Date()

        // Extract arguments
        guard let path = arguments["path"] as? String else {
            throw ToolError.missingRequiredArgument("path")
        }

        let startLine = (arguments["start_line"] as? Int) ?? 1
        let maxLines = (arguments["max_lines"] as? Int) ?? 500

        // Validate arguments
        guard startLine >= 1 else {
            return ToolResult.failure(error: "start_line must be >= 1")
        }
        guard maxLines >= 1 else {
            return ToolResult.failure(error: "max_lines must be >= 1")
        }

        // Validate path (prevent directory traversal)
        guard !path.contains("..") else {
            return ToolResult.failure(error: "Invalid path: directory traversal not allowed")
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

        // Check if it's a directory
        var isDirectory: ObjCBool = false
        FileManager.default.fileExists(atPath: fullPath, isDirectory: &isDirectory)
        if isDirectory.boolValue {
            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.failure(error: "Path is a directory, not a file: \(path)", executionTime: executionTime)
        }

        do {
            let content = try String(contentsOfFile: fullPath, encoding: .utf8)
            let lines = content.components(separatedBy: .newlines)
            let totalLines = lines.count

            // Calculate line range (1-indexed to 0-indexed)
            let startIndex = max(0, startLine - 1)
            let endIndex = min(lines.count, startIndex + maxLines)

            // Get selected lines
            let selectedLines = Array(lines[startIndex..<endIndex])

            // Format with line numbers (matching cat -n format)
            let numberedContent = selectedLines.enumerated().map { index, line in
                let lineNum = startIndex + index + 1
                return String(format: "%6d: %@", lineNum, line)
            }.joined(separator: "\n")

            let executionTime = Date().timeIntervalSince(startTime)

            return ToolResult.success(
                output: numberedContent.isEmpty ? "(empty file)" : numberedContent,
                executionTime: executionTime,
                metadata: [
                    "path": AnyCodableValue(resolvedPath),
                    "requested_path": AnyCodableValue(path),
                    "total_lines": AnyCodableValue(totalLines),
                    "lines_returned": AnyCodableValue(selectedLines.count),
                    "start_line": AnyCodableValue(startLine)
                ]
            )

        } catch {
            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.failure(from: error, executionTime: executionTime)
        }
    }
}
