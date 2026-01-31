//
//  DAGModels.swift
//  Ollama UI
//
//  Data structures for DAG (Directed Acyclic Graph) visualization of tool actions
//

import SwiftUI

/// Individual graph node representing a tool call
struct DAGNode: Identifiable {
    let id: String
    let record: ToolCallRecord
    let layer: Int                    // Vertical position (from depth calculation)
    var column: Int = 0               // Horizontal position within layer
    var position: CGPoint = .zero     // Computed screen position
    var size: CGSize = CGSize(width: 200, height: 44)

    // Dependencies
    let parentIds: [String]
    var childIds: [String] = []

    init(id: String, record: ToolCallRecord, layer: Int, parentIds: [String]) {
        self.id = id
        self.record = record
        self.layer = layer
        self.parentIds = parentIds
    }
}

/// Connection between two nodes in the graph
struct DAGEdge: Identifiable {
    let id: String
    let sourceId: String
    let targetId: String
    var sourcePt: CGPoint = .zero     // Bottom center of source node
    var targetPt: CGPoint = .zero     // Top center of target node

    init(from sourceId: String, to targetId: String) {
        self.id = "\(sourceId)->\(targetId)"
        self.sourceId = sourceId
        self.targetId = targetId
    }
}

/// Complete graph layout with computed positions
struct DAGLayout {
    var nodes: [String: DAGNode]
    var edges: [DAGEdge]
    var layers: [[String]]            // Node IDs grouped by layer
    var size: CGSize                  // Total canvas size

    init() {
        self.nodes = [:]
        self.edges = []
        self.layers = []
        self.size = .zero
    }
}

/// Configuration for DAG layout computation
struct DAGLayoutConfig {
    var nodeWidth: CGFloat = 200
    var nodeHeight: CGFloat = 44
    var horizontalSpacing: CGFloat = 24
    var verticalSpacing: CGFloat = 56
    var padding: CGFloat = 16

    /// Minimum width for the entire graph
    var minWidth: CGFloat = 300

    /// Minimum height for the entire graph
    var minHeight: CGFloat = 100
}

/// Status of a node for visual styling
enum DAGNodeStatus {
    case pending
    case executing
    case completed
    case failed

    init(from record: ToolCallRecord) {
        guard let result = record.result else {
            self = .executing
            return
        }
        self = result.success ? .completed : .failed
    }

    var color: Color {
        switch self {
        case .pending:
            return .secondary
        case .executing:
            return .orange
        case .completed:
            return .green
        case .failed:
            return .red
        }
    }
}
