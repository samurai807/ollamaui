//
//  NativeCopyFileTool.swift
//  Ollama UI
//
//  Copies files or directories entirely on the host filesystem.
//

import Foundation

struct NativeCopyFileTool: AgentTool {
    static var name: String { "copy_file" }

    static var description: String {
        "Copy a file or directory to a new location within the workspace. Use this for duplicating templates instead of invoking run_python."
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "source",
                type: .string,
                description: "Path to the existing file/directory.",
                required: true
            ),
            ToolParameter(
                name: "destination",
                type: .string,
                description: "Path for the new copy.",
                required: true
            ),
            ToolParameter(
                name: "overwrite",
                type: .bool,
                description: "Set true to overwrite the destination if it exists (default: false).",
                required: false
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Duplicate an HTML template",
                arguments: [
                    "source": AnyCodableValue("templates/base.html"),
                    "destination": AnyCodableValue("pages/about.html")
                ],
                expectedOutput: "Copied templates/base.html to pages/about.html"
            ),
            ToolExample(
                description: "Copy a directory",
                arguments: [
                    "source": AnyCodableValue("docs"),
                    "destination": AnyCodableValue("release-docs")
                ],
                expectedOutput: "Copied docs to release-docs"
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
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: sourceInfo.fullPath, isDirectory: &isDir) else {
            return ToolResult.failure(error: "Source does not exist: \(source)")
        }

        if fm.fileExists(atPath: destinationInfo.fullPath) {
            guard overwrite else {
                return ToolResult.failure(error: "Destination already exists. Pass overwrite=true to replace it.")
            }
            try? fm.removeItem(atPath: destinationInfo.fullPath)
        }

        do {
            if isDir.boolValue {
                try fm.createDirectory(
                    atPath: destinationInfo.fullPath,
                    withIntermediateDirectories: true,
                    attributes: nil
                )
                try copyDirectory(from: URL(fileURLWithPath: sourceInfo.fullPath),
                                  to: URL(fileURLWithPath: destinationInfo.fullPath))
            } else {
                try fm.createDirectory(
                    atPath: (destinationInfo.fullPath as NSString).deletingLastPathComponent,
                    withIntermediateDirectories: true,
                    attributes: nil
                )
                try fm.copyItem(atPath: sourceInfo.fullPath, toPath: destinationInfo.fullPath)
            }

            let execTime = Date().timeIntervalSince(start)
            let displaySource = sourceInfo.workspaceRelativePath.isEmpty ? source : sourceInfo.workspaceRelativePath
            let displayDestination = destinationInfo.workspaceRelativePath.isEmpty ? destination : destinationInfo.workspaceRelativePath

            return ToolResult.success(
                output: "Copied \(displaySource) to \(displayDestination)",
                executionTime: execTime,
                metadata: [
                    "source": AnyCodableValue(displaySource),
                    "destination": AnyCodableValue(displayDestination),
                    "is_directory": AnyCodableValue(isDir.boolValue)
                ]
            )
        } catch {
            let execTime = Date().timeIntervalSince(start)
            return ToolResult.failure(from: error, executionTime: execTime)
        }
    }

    private func copyDirectory(from sourceURL: URL, to destinationURL: URL) throws {
        let fm = FileManager.default
        let items = try fm.contentsOfDirectory(at: sourceURL, includingPropertiesForKeys: nil, options: [])

        for item in items {
            let destination = destinationURL.appendingPathComponent(item.lastPathComponent)
            if (try item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory ?? false) {
                try fm.createDirectory(at: destination, withIntermediateDirectories: true, attributes: nil)
                try copyDirectory(from: item, to: destination)
            } else {
                try fm.copyItem(at: item, to: destination)
            }
        }
    }
}
