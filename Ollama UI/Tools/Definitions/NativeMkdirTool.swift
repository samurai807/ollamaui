//
//  NativeMkdirTool.swift
//  Ollama UI
//
//  Native Swift tool for fast directory creation
//

import Foundation

/// Native directory creation tool that operates directly on the host filesystem
struct NativeMkdirTool: AgentTool {
    // MARK: - Tool Definition

    static var name: String { "mkdir" }

    static var description: String {
        "Create a directory (including parent directories if needed). Fast native implementation."
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "path",
                type: .string,
                description: "Relative directory path within workspace (e.g., 'src/components' or 'docs/api')",
                required: true
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Create a simple directory",
                arguments: ["path": AnyCodableValue("src")],
                expectedOutput: "Created directory: src"
            ),
            ToolExample(
                description: "Create nested directories",
                arguments: ["path": AnyCodableValue("src/components/ui/buttons")],
                expectedOutput: "Created directory: src/components/ui/buttons"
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
                tool: "mkdir",
                receivedKeys: Array(arguments.keys)
            )
        }

        // Validate path (prevent directory traversal)
        guard !path.contains("..") else {
            return ToolResult.failure(error: "Invalid path: directory traversal not allowed")
        }

        guard let pathInfo = await MainActor.run(body: {
            dockerManager.resolveWorkspacePath(for: path)
        }) else {
            return ToolResult.failure(error: "Workspace not configured")
        }

        let fullPath = pathInfo.fullPath
        let resolvedPath = pathInfo.workspaceRelativePath
        let displayPath = resolvedPath.isEmpty ? path : resolvedPath

        do {
            // Create directory with intermediate directories
            try FileManager.default.createDirectory(
                atPath: fullPath,
                withIntermediateDirectories: true,
                attributes: nil
            )

            let executionTime = Date().timeIntervalSince(startTime)

            return ToolResult.success(
                output: "Created directory: \(displayPath)",
                executionTime: executionTime,
                metadata: [
                    "path": AnyCodableValue(resolvedPath),
                    "requested_path": AnyCodableValue(path),
                    "full_path": AnyCodableValue(fullPath)
                ]
            )

        } catch {
            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.failure(from: error, executionTime: executionTime)
        }
    }
}
