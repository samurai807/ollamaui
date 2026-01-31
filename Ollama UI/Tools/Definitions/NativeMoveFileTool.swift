//
//  NativeMoveFileTool.swift
//  Ollama UI
//
//  Moves/renames files and directories within the workspace.
//

import Foundation

struct NativeMoveFileTool: AgentTool {
    static var name: String { "move_file" }

    static var description: String {
        "Move or rename files/directories entirely on the host filesystem. Prefer this over run_python for reorganizing work."
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "source",
                type: .string,
                description: "Existing file/directory path.",
                required: true
            ),
            ToolParameter(
                name: "destination",
                type: .string,
                description: "New path or name.",
                required: true
            ),
            ToolParameter(
                name: "overwrite",
                type: .bool,
                description: "Set true to replace the destination if it exists.",
                required: false
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Rename a file",
                arguments: [
                    "source": AnyCodableValue("draft.md"),
                    "destination": AnyCodableValue("docs/final.md")
                ],
                expectedOutput: "Moved draft.md to docs/final.md"
            ),
            ToolExample(
                description: "Move a folder",
                arguments: [
                    "source": AnyCodableValue("tmp/assets"),
                    "destination": AnyCodableValue("public/assets")
                ],
                expectedOutput: "Moved tmp/assets to public/assets"
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let start = Date()

        guard let source = arguments["source"] as? String else {
            throw ToolError.missingRequiredArgumentWithHint(
                argument: "source",
                tool: Self.name,
                receivedKeys: Array(arguments.keys)
            )
        }

        guard let destination = arguments["destination"] as? String else {
            throw ToolError.missingRequiredArgumentWithHint(
                argument: "destination",
                tool: Self.name,
                receivedKeys: Array(arguments.keys)
            )
        }

        guard !source.contains(".."), !destination.contains("..") else {
            return ToolResult.failure(error: "Invalid path: directory traversal is not allowed.")
        }

        let overwrite = (arguments["overwrite"] as? Bool) ?? false

        guard
            let sourceInfo = await MainActor.run(body: {
                dockerManager.resolveWorkspacePath(for: source, preferSession: false)
            }),
            let destinationInfo = await MainActor.run(body: {
                dockerManager.resolveWorkspacePath(for: destination)
            })
        else {
            return ToolResult.failure(error: "Workspace not configured. Activate agent mode first.")
        }

        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceInfo.fullPath) else {
            return ToolResult.failure(error: "Source does not exist: \(source)")
        }

        if fm.fileExists(atPath: destinationInfo.fullPath) {
            guard overwrite else {
                return ToolResult.failure(error: "Destination already exists. Pass overwrite=true to replace it.")
            }
            try? fm.removeItem(atPath: destinationInfo.fullPath)
        } else {
            try fm.createDirectory(
                atPath: (destinationInfo.fullPath as NSString).deletingLastPathComponent,
                withIntermediateDirectories: true,
                attributes: nil
            )
        }

        do {
            try fm.moveItem(atPath: sourceInfo.fullPath, toPath: destinationInfo.fullPath)

            let execTime = Date().timeIntervalSince(start)
            let displaySource = sourceInfo.workspaceRelativePath.isEmpty ? source : sourceInfo.workspaceRelativePath
            let displayDestination = destinationInfo.workspaceRelativePath.isEmpty ? destination : destinationInfo.workspaceRelativePath

            return ToolResult.success(
                output: "Moved \(displaySource) to \(displayDestination)",
                executionTime: execTime,
                metadata: [
                    "source": AnyCodableValue(displaySource),
                    "destination": AnyCodableValue(displayDestination)
                ]
            )
        } catch {
            let execTime = Date().timeIntervalSince(start)
            return ToolResult.failure(from: error, executionTime: execTime)
        }
    }
}
