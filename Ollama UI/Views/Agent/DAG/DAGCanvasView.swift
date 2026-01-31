//
//  DAGCanvasView.swift
//  Ollama UI
//
//  Canvas view for drawing edges (connections) between DAG nodes
//

import SwiftUI

/// Canvas view that renders all edges in the DAG
struct DAGCanvasView: View {
    let edges: [DAGEdge]
    let nodes: [String: DAGNode]
    var hoveredNodeId: String?
    var selectedNodeId: String?

    /// Edge style configuration
    private let normalLineWidth: CGFloat = 1.5
    private let highlightedLineWidth: CGFloat = 2.5
    private let arrowSize: CGFloat = 8

    var body: some View {
        Canvas { context, size in
            // Draw edges in two passes: normal edges first, then highlighted
            let (normalEdges, highlightedEdges) = categorizeEdges()

            // Draw normal edges
            for edge in normalEdges {
                drawEdge(edge, isHighlighted: false, in: &context)
            }

            // Draw highlighted edges on top
            for edge in highlightedEdges {
                drawEdge(edge, isHighlighted: true, in: &context)
            }
        }
    }

    /// Categorize edges into normal and highlighted groups
    private func categorizeEdges() -> (normal: [DAGEdge], highlighted: [DAGEdge]) {
        var normal: [DAGEdge] = []
        var highlighted: [DAGEdge] = []

        for edge in edges {
            let isHighlighted = isEdgeHighlighted(edge)
            if isHighlighted {
                highlighted.append(edge)
            } else {
                normal.append(edge)
            }
        }

        return (normal, highlighted)
    }

    /// Check if an edge should be highlighted
    private func isEdgeHighlighted(_ edge: DAGEdge) -> Bool {
        if let hoveredId = hoveredNodeId {
            if edge.sourceId == hoveredId || edge.targetId == hoveredId {
                return true
            }
        }
        if let selectedId = selectedNodeId {
            if edge.sourceId == selectedId || edge.targetId == selectedId {
                return true
            }
        }
        return false
    }

    /// Get color for edge based on source node status
    private func edgeColor(for edge: DAGEdge, isHighlighted: Bool) -> Color {
        if isHighlighted {
            return .accentColor
        }

        // Color based on source node status
        if let sourceNode = nodes[edge.sourceId] {
            let status = DAGNodeStatus(from: sourceNode.record)
            return status.color.opacity(0.5)
        }

        return Color.secondary.opacity(0.4)
    }

    /// Draw a single edge with bezier curve and arrowhead
    private func drawEdge(_ edge: DAGEdge, isHighlighted: Bool, in context: inout GraphicsContext) {
        var path = Path()

        let start = edge.sourcePt
        let end = edge.targetPt

        // Calculate control points for smooth S-curve
        let midY = (start.y + end.y) / 2
        let control1 = CGPoint(x: start.x, y: midY)
        let control2 = CGPoint(x: end.x, y: midY)

        path.move(to: start)
        path.addCurve(to: end, control1: control1, control2: control2)

        // Style
        let color = edgeColor(for: edge, isHighlighted: isHighlighted)
        let lineWidth = isHighlighted ? highlightedLineWidth : normalLineWidth

        // Draw the path
        context.stroke(
            path,
            with: .color(color),
            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
        )

        // Draw arrowhead at the end
        let arrowAngle = atan2(end.y - control2.y, end.x - control2.x)
        drawArrowhead(at: end, angle: arrowAngle, color: color, lineWidth: lineWidth, in: &context)
    }

    /// Draw an arrowhead at the specified point
    private func drawArrowhead(
        at point: CGPoint,
        angle: CGFloat,
        color: Color,
        lineWidth: CGFloat,
        in context: inout GraphicsContext
    ) {
        let size = arrowSize

        var arrowPath = Path()

        // Calculate arrowhead points
        let p1 = CGPoint(
            x: point.x - size * cos(angle - .pi / 6),
            y: point.y - size * sin(angle - .pi / 6)
        )
        let p2 = CGPoint(
            x: point.x - size * cos(angle + .pi / 6),
            y: point.y - size * sin(angle + .pi / 6)
        )

        arrowPath.move(to: point)
        arrowPath.addLine(to: p1)
        arrowPath.move(to: point)
        arrowPath.addLine(to: p2)

        context.stroke(
            arrowPath,
            with: .color(color),
            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
        )
    }
}

// MARK: - Preview

#Preview("DAG Canvas") {
    let nodes: [String: DAGNode] = [
        "a": DAGNode(
            id: "a",
            record: ToolCallRecord(
                tool: "mkdir",
                arguments: ["path": AnyCodableValue("project")],
                result: ToolResultRecord(success: true, output: "OK", error: nil, executionTime: 0.1)
            ),
            layer: 0,
            parentIds: []
        ),
        "b": DAGNode(
            id: "b",
            record: ToolCallRecord(
                tool: "write_file",
                arguments: ["path": AnyCodableValue("project/main.swift")],
                result: ToolResultRecord(success: true, output: "OK", error: nil, executionTime: 0.2)
            ),
            layer: 1,
            parentIds: ["a"]
        ),
    ]

    var nodesWithPositions = nodes
    nodesWithPositions["a"]?.position = CGPoint(x: 150, y: 30)
    nodesWithPositions["b"]?.position = CGPoint(x: 150, y: 120)

    let edges = [
        DAGEdge(from: "a", to: "b"),
    ]

    var edgesWithPositions = edges
    edgesWithPositions[0].sourcePt = CGPoint(x: 150, y: 52)
    edgesWithPositions[0].targetPt = CGPoint(x: 150, y: 98)

    return DAGCanvasView(
        edges: edgesWithPositions,
        nodes: nodesWithPositions,
        hoveredNodeId: nil,
        selectedNodeId: nil
    )
    .frame(width: 300, height: 150)
    .background(Color(NSColor.controlBackgroundColor))
}
