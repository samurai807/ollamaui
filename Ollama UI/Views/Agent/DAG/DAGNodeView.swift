//
//  DAGNodeView.swift
//  Ollama UI
//
//  Individual node view in the DAG, wrapping ToolActionPill
//

import SwiftUI

/// View for rendering a single node in the DAG
struct DAGNodeView: View {
    let node: DAGNode
    var isSelected: Bool = false
    var isHovered: Bool = false
    var onSelect: (() -> Void)?
    var onFileSelect: ((String) -> Void)?

    /// Node status for styling
    private var status: DAGNodeStatus {
        DAGNodeStatus(from: node.record)
    }

    var body: some View {
        ToolActionPill(
            record: node.record,
            indentLevel: 0,  // No indentation in DAG view
            onSelect: {
                if let path = node.record.arguments["path"]?.value as? String {
                    onFileSelect?(path)
                }
            }
        )
        .frame(width: node.size.width)
        .overlay(selectionBorder)
        .scaleEffect(isHovered ? 1.02 : 1.0)
        .animation(.easeInOut(duration: 0.1), value: isHovered)
        .onTapGesture {
            onSelect?()
        }
    }

    /// Border overlay for selection/hover state
    @ViewBuilder
    private var selectionBorder: some View {
        if isSelected {
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.accentColor, lineWidth: 2)
        } else if isHovered {
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.accentColor.opacity(0.5), lineWidth: 1)
        }
    }
}

/// Compact variant for smaller node display
struct DAGCompactNodeView: View {
    let node: DAGNode
    var isSelected: Bool = false
    var isHovered: Bool = false
    var onSelect: (() -> Void)?

    private var status: DAGNodeStatus {
        DAGNodeStatus(from: node.record)
    }

    /// Extract display name from tool call
    private var displayName: String {
        // Try to get a short label
        if let label = node.record.arguments["label"]?.value as? String {
            return label
        }
        if let path = node.record.arguments["path"]?.value as? String {
            return (path as NSString).lastPathComponent
        }
        // Fall back to tool name
        return cleanToolName(node.record.tool)
    }

    /// Clean up tool name for display
    private func cleanToolName(_ name: String) -> String {
        var cleaned = name
        let prefixes = ["tool.", "Tool.", "tool_", "Tool_"]
        for prefix in prefixes {
            if cleaned.hasPrefix(prefix) {
                cleaned = String(cleaned.dropFirst(prefix.count))
                break
            }
        }
        return cleaned.replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// Icon for the tool type
    private var toolIcon: String {
        let tool = node.record.tool.lowercased()
        if tool.contains("write") || tool.contains("create") {
            return "doc.badge.plus"
        } else if tool.contains("edit") {
            return "pencil"
        } else if tool.contains("read") {
            return "doc.text"
        } else if tool.contains("mkdir") || tool.contains("directory") {
            return "folder.badge.plus"
        } else if tool.contains("python") || tool.contains("run") {
            return "terminal.fill"
        } else if tool.contains("url") || tool.contains("fetch") {
            return "globe"
        } else if tool.contains("delete") {
            return "trash"
        }
        return "gearshape"
    }

    var body: some View {
        HStack(spacing: 6) {
            // Status indicator
            Circle()
                .fill(status.color)
                .frame(width: 8, height: 8)

            // Tool icon
            Image(systemName: toolIcon)
                .font(.system(size: 11))
                .foregroundColor(.secondary)

            // Name
            Text(displayName)
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(status.color.opacity(isHovered ? 0.15 : 0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(
                    isSelected ? Color.accentColor : status.color.opacity(0.2),
                    lineWidth: isSelected ? 2 : 0.5
                )
        )
        .scaleEffect(isHovered ? 1.02 : 1.0)
        .animation(.easeInOut(duration: 0.1), value: isHovered)
        .onTapGesture {
            onSelect?()
        }
    }
}

// MARK: - Preview

#Preview("DAG Node Views") {
    VStack(spacing: 20) {
        // Standard node view
        DAGNodeView(
            node: DAGNode(
                id: "test",
                record: ToolCallRecord(
                    tool: "write_file",
                    arguments: [
                        "path": AnyCodableValue("src/main.swift"),
                        "content": AnyCodableValue("// Code here"),
                    ],
                    result: ToolResultRecord(success: true, output: "OK", error: nil, executionTime: 0.1)
                ),
                layer: 0,
                parentIds: []
            ),
            isSelected: false,
            isHovered: false
        )
        .frame(width: 200)

        // Compact node view
        DAGCompactNodeView(
            node: DAGNode(
                id: "test2",
                record: ToolCallRecord(
                    tool: "mkdir",
                    arguments: ["path": AnyCodableValue("project/src")],
                    result: ToolResultRecord(success: true, output: "OK", error: nil, executionTime: 0.05)
                ),
                layer: 0,
                parentIds: []
            ),
            isSelected: true,
            isHovered: false
        )

        // In-progress node
        DAGCompactNodeView(
            node: DAGNode(
                id: "test3",
                record: ToolCallRecord(
                    tool: "run_python",
                    arguments: ["label": AnyCodableValue("build_project")],
                    result: nil  // In progress
                ),
                layer: 0,
                parentIds: []
            ),
            isSelected: false,
            isHovered: true
        )

        // Failed node
        DAGCompactNodeView(
            node: DAGNode(
                id: "test4",
                record: ToolCallRecord(
                    tool: "write_file",
                    arguments: ["path": AnyCodableValue("config.json")],
                    result: ToolResultRecord(success: false, output: nil, error: "Permission denied", executionTime: 0.02)
                ),
                layer: 0,
                parentIds: []
            ),
            isSelected: false,
            isHovered: false
        )
    }
    .padding()
}
