//
//  NativeListFilesTool.swift
//  Ollama UI
//
//  Native Swift tool for fast directory listing
//

import Foundation

/// Native directory listing tool that operates directly on the host filesystem
struct NativeListFilesTool: AgentTool {
    // MARK: - Tool Definition

    static var name: String { "list_files" }

    static var description: String {
        "List files and directories in a path. Fast native implementation. Returns sorted list of contents."
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "path",
                type: .string,
                description: "Relative directory path within workspace (default: root of workspace)",
                required: false,
                defaultValue: AnyCodableValue(".")
            ),
            ToolParameter(
                name: "recursive",
                type: .bool,
                description: "List files recursively (includes subdirectories)",
                required: false,
                defaultValue: AnyCodableValue(false)
            ),
            ToolParameter(
                name: "include_hidden",
                type: .bool,
                description: "Include hidden files (starting with .)",
                required: false,
                defaultValue: AnyCodableValue(false)
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "List files in workspace root",
                arguments: [:],
                expectedOutput: "README.md\nsrc/\npackage.json"
            ),
            ToolExample(
                description: "List files in src directory",
                arguments: ["path": AnyCodableValue("src")],
                expectedOutput: "index.js\nutils.js\ncomponents/"
            ),
            ToolExample(
                description: "List all files recursively",
                arguments: [
                    "path": AnyCodableValue("."),
                    "recursive": AnyCodableValue(true)
                ],
                expectedOutput: "README.md\nsrc/index.js\nsrc/utils.js\nsrc/components/Button.js"
            )
        ]
    }

    // MARK: - Execution

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let startTime = Date()

        // Extract arguments
        let path = (arguments["path"] as? String) ?? "."
        let recursive = (arguments["recursive"] as? Bool) ?? false
        let includeHidden = (arguments["include_hidden"] as? Bool) ?? false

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
        let displayPath = resolvedPath.isEmpty ? (path.isEmpty ? "." : path) : resolvedPath

        // Check if directory exists
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fullPath, isDirectory: &isDirectory) else {
            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.failure(error: "Directory not found: \(displayPath)", executionTime: executionTime)
        }

        guard isDirectory.boolValue else {
            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.failure(error: "Path is not a directory: \(displayPath)", executionTime: executionTime)
        }

        do {
            var items: [String] = []

            if recursive {
                // Recursive listing
                if let enumerator = FileManager.default.enumerator(atPath: fullPath) {
                    while let item = enumerator.nextObject() as? String {
                        // Skip hidden files if not requested
                        if !includeHidden {
                            let components = item.components(separatedBy: "/")
                            if components.contains(where: { $0.hasPrefix(".") }) {
                                continue
                            }
                        }
                        items.append(item)
                    }
                }
            } else {
                // Non-recursive listing
                items = try FileManager.default.contentsOfDirectory(atPath: fullPath)

                // Filter hidden files if not requested
                if !includeHidden {
                    items = items.filter { !$0.hasPrefix(".") }
                }

                // Add trailing / for directories
                items = items.map { item in
                    let itemPath = (fullPath as NSString).appendingPathComponent(item)
                    var isDir: ObjCBool = false
                    if FileManager.default.fileExists(atPath: itemPath, isDirectory: &isDir), isDir.boolValue {
                        return item + "/"
                    }
                    return item
                }
            }

            // Sort items
            items.sort()

            let executionTime = Date().timeIntervalSince(startTime)
            let output = items.isEmpty ? "(empty directory)" : items.joined(separator: "\n")

            return ToolResult.success(
                output: output,
                executionTime: executionTime,
                metadata: [
                    "path": AnyCodableValue(resolvedPath),
                    "requested_path": AnyCodableValue(path),
                    "count": AnyCodableValue(items.count),
                    "recursive": AnyCodableValue(recursive)
                ]
            )

        } catch {
            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.failure(from: error, executionTime: executionTime)
        }
    }
}
