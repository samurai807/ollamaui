//
//  DAGVisualizationView.swift
//  Ollama UI
//
//  Main container view for DAG visualization of tool actions
//

import SwiftUI

/// Main DAG visualization view displaying tool actions as a directed graph
struct DAGVisualizationView: View {
    let toolCalls: [ToolCallRecord]
    var onFileSelect: ((String) -> Void)?

    @State private var layout: DAGLayout = DAGLayout()
    @State private var selectedNodeId: String?
    @State private var hoveredNodeId: String?

    private let layoutEngine = DAGLayoutEngine()

    var body: some View {
        GeometryReader { geometry in
            if toolCalls.isEmpty {
                emptyState
            } else {
                ScrollView([.horizontal, .vertical], showsIndicators: true) {
                    ZStack(alignment: .topLeading) {
                        // Edge canvas (behind nodes)
                        DAGCanvasView(
                            edges: layout.edges,
                            nodes: layout.nodes,
                            hoveredNodeId: hoveredNodeId,
                            selectedNodeId: selectedNodeId
                        )
                        .frame(width: layout.size.width, height: layout.size.height)

                        // Node views
                        ForEach(Array(layout.nodes.values)) { node in
                            nodeView(for: node)
                        }
                    }
                    .frame(
                        width: max(layout.size.width, geometry.size.width),
                        height: max(layout.size.height, geometry.size.height)
                    )
                }
            }
        }
        .onAppear {
            computeLayout()
        }
        .onChange(of: toolCalls.count) { _, _ in
            computeLayout()
        }
    }

    /// Empty state when no tool calls
    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 32))
                .foregroundColor(.secondary)
            Text("No tool actions")
                .font(.subheadline)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Create view for a single node
    @ViewBuilder
    private func nodeView(for node: DAGNode) -> some View {
        DAGNodeView(
            node: node,
            isSelected: selectedNodeId == node.id,
            isHovered: hoveredNodeId == node.id,
            onSelect: {
                selectedNodeId = selectedNodeId == node.id ? nil : node.id
            },
            onFileSelect: onFileSelect
        )
        .position(node.position)
        .onHover { isHovering in
            hoveredNodeId = isHovering ? node.id : nil
        }
    }

    /// Compute layout from tool calls
    private func computeLayout() {
        layout = layoutEngine.computeLayout(from: toolCalls)
    }
}

/// Compact DAG view using smaller nodes
struct DAGCompactView: View {
    let toolCalls: [ToolCallRecord]
    var onNodeSelect: ((ToolCallRecord) -> Void)?

    @State private var layout: DAGLayout = DAGLayout()
    @State private var selectedNodeId: String?
    @State private var hoveredNodeId: String?

    private let layoutEngine: DAGLayoutEngine

    init(toolCalls: [ToolCallRecord], onNodeSelect: ((ToolCallRecord) -> Void)? = nil) {
        self.toolCalls = toolCalls
        self.onNodeSelect = onNodeSelect

        // Use smaller node size for compact view
        var config = DAGLayoutConfig()
        config.nodeWidth = 140
        config.nodeHeight = 32
        config.horizontalSpacing = 16
        config.verticalSpacing = 40
        self.layoutEngine = DAGLayoutEngine(config: config)
    }

    var body: some View {
        GeometryReader { geometry in
            if toolCalls.isEmpty {
                emptyState
            } else {
                ScrollView([.horizontal, .vertical], showsIndicators: true) {
                    ZStack(alignment: .topLeading) {
                        // Edge canvas
                        DAGCanvasView(
                            edges: layout.edges,
                            nodes: layout.nodes,
                            hoveredNodeId: hoveredNodeId,
                            selectedNodeId: selectedNodeId
                        )
                        .frame(width: layout.size.width, height: layout.size.height)

                        // Compact node views
                        ForEach(Array(layout.nodes.values)) { node in
                            compactNodeView(for: node)
                        }
                    }
                    .frame(
                        width: max(layout.size.width, geometry.size.width),
                        height: max(layout.size.height, geometry.size.height)
                    )
                }
            }
        }
        .onAppear {
            computeLayout()
        }
        .onChange(of: toolCalls.count) { _, _ in
            computeLayout()
        }
    }

    private var emptyState: some View {
        Text("No actions")
            .font(.caption)
            .foregroundColor(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func compactNodeView(for node: DAGNode) -> some View {
        DAGCompactNodeView(
            node: node,
            isSelected: selectedNodeId == node.id,
            isHovered: hoveredNodeId == node.id,
            onSelect: {
                selectedNodeId = selectedNodeId == node.id ? nil : node.id
                if selectedNodeId == node.id {
                    onNodeSelect?(node.record)
                }
            }
        )
        .position(node.position)
        .onHover { isHovering in
            hoveredNodeId = isHovering ? node.id : nil
        }
    }

    private func computeLayout() {
        layout = layoutEngine.computeLayout(from: toolCalls)
    }
}

// MARK: - Helper Extension

extension DAGLayout {
    /// Get nodes connected to a specific node (parents and children)
    func connectedNodes(to nodeId: String) -> Set<String> {
        var connected = Set<String>()
        if let node = nodes[nodeId] {
            connected.formUnion(node.parentIds)
            connected.formUnion(node.childIds)
        }
        return connected
    }
}

// MARK: - Preview

#Preview("DAG Visualization") {
    let sampleCalls: [ToolCallRecord] = [
        // Root nodes (no dependencies)
        ToolCallRecord(
            tool: "mkdir",
            arguments: ["path": AnyCodableValue("project/src")],
            result: ToolResultRecord(success: true, output: "OK", error: nil, executionTime: 0.01),
            identifier: "mkdir_src"
        ),
        ToolCallRecord(
            tool: "mkdir",
            arguments: ["path": AnyCodableValue("project/tests")],
            result: ToolResultRecord(success: true, output: "OK", error: nil, executionTime: 0.01),
            identifier: "mkdir_tests"
        ),
        // Dependent nodes
        ToolCallRecord(
            tool: "write_file",
            arguments: ["path": AnyCodableValue("project/src/main.swift")],
            result: ToolResultRecord(success: true, output: "OK", error: nil, executionTime: 0.05),
            identifier: "write_main",
            dependsOn: ["mkdir_src"]
        ),
        ToolCallRecord(
            tool: "write_file",
            arguments: ["path": AnyCodableValue("project/src/utils.swift")],
            result: ToolResultRecord(success: true, output: "OK", error: nil, executionTime: 0.04),
            identifier: "write_utils",
            dependsOn: ["mkdir_src"]
        ),
        ToolCallRecord(
            tool: "write_file",
            arguments: ["path": AnyCodableValue("project/tests/test_main.swift")],
            result: nil,  // In progress
            identifier: "write_test",
            dependsOn: ["mkdir_tests", "write_main"]
        ),
    ]

    return VStack {
        Text("DAG Visualization")
            .font(.headline)

        DAGVisualizationView(
            toolCalls: sampleCalls,
            onFileSelect: { path in
                print("Selected: \(path)")
            }
        )
        .frame(height: 300)
        .background(Color(NSColor.controlBackgroundColor))
        .cornerRadius(8)

        Divider()

        Text("Compact DAG")
            .font(.headline)

        DAGCompactView(
            toolCalls: sampleCalls,
            onNodeSelect: { record in
                print("Selected node: \(record.tool)")
            }
        )
        .frame(height: 250)
        .background(Color(NSColor.controlBackgroundColor))
        .cornerRadius(8)
    }
    .padding()
    .frame(width: 600, height: 650)
}
