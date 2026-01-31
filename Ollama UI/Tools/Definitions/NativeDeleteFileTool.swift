//
//  NativeDeleteFileTool.swift
//  Ollama UI
//
//  Native Swift tool for fast file/directory deletion
//

import Foundation

/// Native file deletion tool that operates directly on the host filesystem
struct NativeDeleteFileTool: AgentTool {
    // MARK: - Tool Definition

    static var name: String { "delete_file" }

    static var description: String {
        "Delete a file or directory from the workspace. Use with caution - this cannot be undone."
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "path",
                type: .string,
                description: "Relative path within workspace to delete (e.g., 'temp.txt' or 'old_folder')",
                required: true
            ),
            ToolParameter(
                name: "recursive",
                type: .bool,
                description: "If true, delete directories and their contents. Required for non-empty directories.",
                required: false,
                defaultValue: AnyCodableValue(false)
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Delete a file",
                arguments: ["path": AnyCodableValue("temp.txt")],
                expectedOutput: "Deleted: temp.txt"
            ),
            ToolExample(
                description: "Delete a directory recursively",
                arguments: [
                    "path": AnyCodableValue("old_folder"),
                    "recursive": AnyCodableValue(true)
                ],
                expectedOutput: "Deleted: old_folder (directory)"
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

        let recursive = (arguments["recursive"] as? Bool) ?? false

        // Validate path (prevent directory traversal)
        guard !path.contains("..") else {
            return ToolResult.failure(error: "Invalid path: directory traversal not allowed")
        }

        guard let pathInfo = await MainActor.run(body: {
            dockerManager.resolveWorkspacePath(for: path)
        }) else {
            return ToolResult.failure(error: "Workspace not configured")
        }

        let resolvedPath = pathInfo.workspaceRelativePath
        // Prevent deleting workspace root
        guard !resolvedPath.isEmpty else {
            return ToolResult.failure(error: "Cannot delete workspace root")
        }

        let fullPath = pathInfo.fullPath
        let displayPath = resolvedPath

        // Check if file/directory exists
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fullPath, isDirectory: &isDirectory) else {
            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.failure(error: "File not found: \(displayPath)", executionTime: executionTime)
        }

        // Check if trying to delete non-empty directory without recursive flag
        if isDirectory.boolValue && !recursive {
            do {
                let contents = try FileManager.default.contentsOfDirectory(atPath: fullPath)
                if !contents.isEmpty {
                    let executionTime = Date().timeIntervalSince(startTime)
                    return ToolResult.failure(
                        error: "Directory is not empty. Use recursive=true to delete non-empty directories.",
                        executionTime: executionTime
                    )
                }
            } catch {
                let executionTime = Date().timeIntervalSince(startTime)
                return ToolResult.failure(from: error, executionTime: executionTime)
            }
        }

        do {
            try FileManager.default.removeItem(atPath: fullPath)

            let executionTime = Date().timeIntervalSince(startTime)
            let typeStr = isDirectory.boolValue ? " (directory)" : ""

            return ToolResult.success(
                output: "Deleted: \(displayPath)\(typeStr)",
                executionTime: executionTime,
                metadata: [
                    "path": AnyCodableValue(resolvedPath),
                    "requested_path": AnyCodableValue(path),
                    "was_directory": AnyCodableValue(isDirectory.boolValue)
                ]
            )

        } catch {
            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.failure(from: error, executionTime: executionTime)
        }
    }
}
