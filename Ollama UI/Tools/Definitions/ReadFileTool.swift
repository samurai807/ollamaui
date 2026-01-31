//
//  ReadFileTool.swift
//  Ollama UI
//
//  Tool for reading files from the Docker container filesystem
//

import Foundation

/// Tool for reading files from the container filesystem
/// Returns content in cat -n format with line numbers starting at 1
struct ReadFileTool: AgentTool {
    // MARK: - Tool Definition

    static var name: String { "read_file" }

    static var description: String {
        "Read a file from the container filesystem. Returns content in cat -n format with line numbers starting at 1. Empty files return an empty string. Non-existent files return an error."
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "file_path",
                type: .string,
                description: "Absolute path to the file to read",
                required: true
            ),
            ToolParameter(
                name: "start_line",
                type: .int,
                description: "Line number to start reading from",
                required: false,
                defaultValue: AnyCodableValue(1)
            ),
            ToolParameter(
                name: "max_lines",
                type: .int,
                description: "Maximum number of lines to read",
                required: false,
                defaultValue: AnyCodableValue(2000)
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Read entire file",
                arguments: ["file_path": AnyCodableValue("/workspace/main.swift")],
                expectedOutput: "     1\tlet greeting = \"Hello\"\n     2\tprint(greeting)"
            ),
            ToolExample(
                description: "Read lines 10-50",
                arguments: [
                    "file_path": AnyCodableValue("/workspace/main.swift"),
                    "start_line": AnyCodableValue(10),
                    "max_lines": AnyCodableValue(40)
                ],
                expectedOutput: "    10\tfunc processData() {\n    11\t    // implementation\n..."
            ),
            ToolExample(
                description: "Read first 100 lines",
                arguments: [
                    "file_path": AnyCodableValue("/workspace/config.json"),
                    "max_lines": AnyCodableValue(100)
                ],
                expectedOutput: "     1\t{\n     2\t  \"name\": \"example\",\n..."
            )
        ]
    }

    // MARK: - Execution

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let startTime = Date()

        // Extract arguments
        guard let filePath = arguments["file_path"] as? String else {
            throw ToolError.missingRequiredArgument("file_path")
        }

        let startLine = (arguments["start_line"] as? Int) ?? 1
        let maxLines = (arguments["max_lines"] as? Int) ?? 2000

        // Validate arguments
        guard startLine >= 1 else {
            return ToolResult.failure(error: "start_line must be >= 1")
        }
        guard maxLines >= 1 else {
            return ToolResult.failure(error: "max_lines must be >= 1")
        }

        // Build the command to execute in container
        // Use cat -n for line numbers, with head/tail for range selection
        let command: String
        if startLine == 1 {
            // Simple case: read from beginning
            command = "cat -n '\(filePath)' 2>&1 | head -n \(maxLines)"
        } else {
            // Complex case: skip to start_line, then take max_lines
            let endLine = startLine + maxLines - 1
            command = "cat -n '\(filePath)' 2>&1 | sed -n '\(startLine),\(endLine)p'"
        }

        do {
            let output = try await dockerManager.execShellCommandString(command)
            let executionTime = Date().timeIntervalSince(startTime)

            // Check for common error patterns
            if output.contains("No such file or directory") {
                return ToolResult.failure(
                    error: "File not found: \(filePath)",
                    executionTime: executionTime
                )
            }

            if output.contains("Is a directory") {
                return ToolResult.failure(
                    error: "Path is a directory, not a file: \(filePath)",
                    executionTime: executionTime
                )
            }

            if output.contains("Permission denied") {
                return ToolResult.failure(
                    error: "Permission denied: \(filePath)",
                    executionTime: executionTime
                )
            }

            // Return the output (empty string is valid for empty files)
            return ToolResult.success(
                output: output,
                executionTime: executionTime,
                metadata: [
                    "file_path": AnyCodableValue(filePath),
                    "start_line": AnyCodableValue(startLine),
                    "max_lines": AnyCodableValue(maxLines)
                ]
            )

        } catch {
            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.failure(from: error, executionTime: executionTime)
        }
    }
}
