//
//  NativeTreeTool.swift
//  Ollama UI
//
//  Renders a quick tree view of the workspace to avoid shell/python usage.
//

import Foundation

struct NativeTreeTool: AgentTool {
    static var name: String { "tree" }

    static var description: String {
        "Render a directory tree to understand the workspace structure. Supports depth limits to keep output compact."
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "path",
                type: .string,
                description: "Directory to inspect (default: current session root).",
                required: false
            ),
            ToolParameter(
                name: "max_depth",
                type: .int,
                description: "Maximum depth to traverse (default: 3, max: 6).",
                required: false
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Show project structure",
                arguments: [
                    "path": AnyCodableValue("."),
                    "max_depth": AnyCodableValue(2)
                ],
                expectedOutput: ".\n├── README.md\n└── src\n    ├── index.tsx\n    └── styles.css"
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let start = Date()

        let path = (arguments["path"] as? String) ?? "."
        let maxDepth = min(max(arguments["max_depth"] as? Int ?? 3, 1), 6)

        guard let resolved = await MainActor.run(body: {
            dockerManager.resolveWorkspacePath(for: path)
        }) else {
            return ToolResult.failure(error: "Workspace not configured.")
        }

        let directoryURL = URL(fileURLWithPath: resolved.fullPath)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolved.fullPath, isDirectory: &isDir), isDir.boolValue else {
            return ToolResult.failure(error: "Path is not a directory: \(path)")
        }

        do {
            let treeLines = try renderTree(at: directoryURL, prefix: "", depth: 0, maxDepth: maxDepth)
            let displayPath = resolved.workspaceRelativePath.isEmpty ? "." : resolved.workspaceRelativePath
            let output = ([displayPath] + treeLines).joined(separator: "\n")
            let execTime = Date().timeIntervalSince(start)

            return ToolResult.success(
                output: output,
                executionTime: execTime,
                metadata: [
                    "path": AnyCodableValue(displayPath),
                    "max_depth": AnyCodableValue(maxDepth),
                    "line_count": AnyCodableValue(treeLines.count + 1)
                ]
            )
        } catch {
            let execTime = Date().timeIntervalSince(start)
            return ToolResult.failure(from: error, executionTime: execTime)
        }
    }

    private func renderTree(at url: URL, prefix: String, depth: Int, maxDepth: Int) throws -> [String] {
        guard depth < maxDepth else { return [] }

        let fm = FileManager.default
        let contents = try fm.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ).sorted { $0.lastPathComponent.lowercased() < $1.lastPathComponent.lowercased() }

        var lines: [String] = []
        for (index, entry) in contents.enumerated() {
            let isLast = index == contents.count - 1
            let connector = isLast ? "└── " : "├── "
            let nextPrefix = prefix + (isLast ? "    " : "│   ")
            let name = entry.lastPathComponent
            let isDirectory = (try entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            lines.append(prefix + connector + name + (isDirectory ? "/" : ""))

            if isDirectory {
                let nested = try renderTree(at: entry, prefix: nextPrefix, depth: depth + 1, maxDepth: maxDepth)
                lines.append(contentsOf: nested)
            }
        }

        return lines
    }
}
