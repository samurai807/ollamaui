//
//  DAGLayoutEngine.swift
//  Ollama UI
//
//  Layout engine for computing DAG node positions using layer-based (Sugiyama) algorithm
//

import Foundation

/// Engine for computing DAG layout from tool call records
struct DAGLayoutEngine {
    let config: DAGLayoutConfig

    init(config: DAGLayoutConfig = DAGLayoutConfig()) {
        self.config = config
    }

    /// Compute complete layout from tool call records
    func computeLayout(from records: [ToolCallRecord]) -> DAGLayout {
        guard !records.isEmpty else {
            return DAGLayout()
        }

        // Step 1: Build nodes with layers from records
        var nodes = buildNodes(from: records)

        // Step 2: Group nodes by layer
        var layers = groupByLayer(nodes: nodes)

        // Step 3: Assign columns within each layer (minimize edge crossings)
        assignColumns(layers: &layers, nodes: &nodes)

        // Step 4: Compute screen positions
        let size = computePositions(layers: layers, nodes: &nodes)

        // Step 5: Build edges with coordinates
        let edges = buildEdges(nodes: nodes)

        return DAGLayout(nodes: nodes, edges: edges, layers: layers, size: size)
    }

    // MARK: - Step 1: Build Nodes

    /// Convert tool call records to DAG nodes with layer assignment
    private func buildNodes(from records: [ToolCallRecord]) -> [String: DAGNode] {
        var nodes: [String: DAGNode] = [:]
        let recordMap = Dictionary(uniqueKeysWithValues: records.map { ($0.graphIdentifier, $0) })

        // Calculate depth for each record
        var depthCache: [String: Int] = [:]
        var visiting: Set<String> = []

        func depth(for record: ToolCallRecord) -> Int {
            let key = record.graphIdentifier
            if let cached = depthCache[key] {
                return cached
            }
            if visiting.contains(key) {
                // Cycle detected, use heuristic
                return heuristicDepth(for: record)
            }
            visiting.insert(key)

            let depthValue: Int
            if !record.dependsOn.isEmpty {
                let candidate = record.dependsOn.compactMap { dep -> Int? in
                    guard let parent = recordMap[dep] else { return nil }
                    return depth(for: parent) + 1
                }.max()
                depthValue = candidate ?? heuristicDepth(for: record)
            } else {
                depthValue = heuristicDepth(for: record)
            }

            visiting.remove(key)
            depthCache[key] = depthValue
            return depthValue
        }

        // Build nodes
        for record in records {
            let layer = depth(for: record)
            let node = DAGNode(
                id: record.graphIdentifier,
                record: record,
                layer: layer,
                parentIds: record.dependsOn
            )
            nodes[node.id] = node
        }

        // Build child relationships
        for (id, node) in nodes {
            for parentId in node.parentIds {
                nodes[parentId]?.childIds.append(id)
            }
        }

        return nodes
    }

    /// Fallback depth calculation based on tool type and path
    private func heuristicDepth(for record: ToolCallRecord) -> Int {
        if let path = record.arguments["path"]?.value as? String {
            let components = path.split(separator: "/").filter { !$0.isEmpty }
            if components.count > 1 {
                return max(0, components.count - 2)
            }
        }

        if let label = record.arguments["label"]?.value as? String {
            let components = label.split(separator: "/").filter { !$0.isEmpty }
            if components.count > 1 {
                return max(0, components.count - 2)
            }
        }

        switch record.tool.lowercased() {
        case let t where t.contains("mkdir"):
            return 0
        case let t where t.contains("write") || t.contains("edit"):
            return 1
        case let t where t.contains("python") || t.contains("run"):
            return 1
        default:
            return 0
        }
    }

    // MARK: - Step 2: Group by Layer

    /// Group node IDs by their layer
    private func groupByLayer(nodes: [String: DAGNode]) -> [[String]] {
        let maxLayer = nodes.values.map(\.layer).max() ?? 0
        var layers: [[String]] = Array(repeating: [], count: maxLayer + 1)

        for (id, node) in nodes {
            layers[node.layer].append(id)
        }

        // Sort each layer by timestamp for initial ordering
        for i in layers.indices {
            layers[i].sort { id1, id2 in
                guard let n1 = nodes[id1], let n2 = nodes[id2] else { return false }
                return n1.record.timestamp < n2.record.timestamp
            }
        }

        return layers
    }

    // MARK: - Step 3: Assign Columns

    /// Assign column positions to minimize edge crossings
    private func assignColumns(layers: inout [[String]], nodes: inout [String: DAGNode]) {
        // First layer: keep original order (already sorted by timestamp)
        for (col, nodeId) in layers[0].enumerated() {
            nodes[nodeId]?.column = col
        }

        // Subsequent layers: use barycenter heuristic
        for layerIndex in 1..<layers.count {
            // Sort by average parent column position
            layers[layerIndex].sort { id1, id2 in
                let avg1 = averageParentColumn(for: id1, in: nodes)
                let avg2 = averageParentColumn(for: id2, in: nodes)
                if avg1 != avg2 {
                    return avg1 < avg2
                }
                // Tie-breaker: timestamp
                guard let n1 = nodes[id1], let n2 = nodes[id2] else { return false }
                return n1.record.timestamp < n2.record.timestamp
            }

            // Update column assignments
            for (col, nodeId) in layers[layerIndex].enumerated() {
                nodes[nodeId]?.column = col
            }
        }

        // Optional: second pass from bottom to top for further optimization
        for layerIndex in (0..<layers.count - 1).reversed() {
            layers[layerIndex].sort { id1, id2 in
                let avg1 = averageChildColumn(for: id1, in: nodes)
                let avg2 = averageChildColumn(for: id2, in: nodes)
                if avg1 != avg2 {
                    return avg1 < avg2
                }
                guard let n1 = nodes[id1], let n2 = nodes[id2] else { return false }
                return n1.record.timestamp < n2.record.timestamp
            }

            for (col, nodeId) in layers[layerIndex].enumerated() {
                nodes[nodeId]?.column = col
            }
        }
    }

    /// Calculate average column position of parent nodes
    private func averageParentColumn(for nodeId: String, in nodes: [String: DAGNode]) -> CGFloat {
        guard let node = nodes[nodeId], !node.parentIds.isEmpty else { return 0 }
        let parentCols = node.parentIds.compactMap { nodes[$0]?.column }
        guard !parentCols.isEmpty else { return 0 }
        return CGFloat(parentCols.reduce(0, +)) / CGFloat(parentCols.count)
    }

    /// Calculate average column position of child nodes
    private func averageChildColumn(for nodeId: String, in nodes: [String: DAGNode]) -> CGFloat {
        guard let node = nodes[nodeId], !node.childIds.isEmpty else { return 0 }
        let childCols = node.childIds.compactMap { nodes[$0]?.column }
        guard !childCols.isEmpty else { return 0 }
        return CGFloat(childCols.reduce(0, +)) / CGFloat(childCols.count)
    }

    // MARK: - Step 4: Compute Positions

    /// Calculate screen positions for all nodes
    private func computePositions(layers: [[String]], nodes: inout [String: DAGNode]) -> CGSize {
        var maxWidth: CGFloat = 0

        for (layerIndex, layer) in layers.enumerated() {
            let layerWidth = CGFloat(layer.count) * config.nodeWidth
                + CGFloat(max(0, layer.count - 1)) * config.horizontalSpacing

            maxWidth = max(maxWidth, layerWidth)

            let startX = config.padding + config.nodeWidth / 2
            let y = config.padding + CGFloat(layerIndex) * (config.nodeHeight + config.verticalSpacing)
                + config.nodeHeight / 2

            for (colIndex, nodeId) in layer.enumerated() {
                let x = startX + CGFloat(colIndex) * (config.nodeWidth + config.horizontalSpacing)
                nodes[nodeId]?.position = CGPoint(x: x, y: y)
            }
        }

        let totalWidth = max(maxWidth + config.padding * 2, config.minWidth)
        let totalHeight = max(
            config.padding * 2
                + CGFloat(layers.count) * config.nodeHeight
                + CGFloat(max(0, layers.count - 1)) * config.verticalSpacing,
            config.minHeight
        )

        return CGSize(width: totalWidth, height: totalHeight)
    }

    // MARK: - Step 5: Build Edges

    /// Create edge objects with source and target coordinates
    private func buildEdges(nodes: [String: DAGNode]) -> [DAGEdge] {
        var edges: [DAGEdge] = []

        for (id, node) in nodes {
            for parentId in node.parentIds {
                guard let parent = nodes[parentId] else { continue }

                var edge = DAGEdge(from: parentId, to: id)
                // Source: bottom center of parent
                edge.sourcePt = CGPoint(
                    x: parent.position.x,
                    y: parent.position.y + config.nodeHeight / 2
                )
                // Target: top center of child
                edge.targetPt = CGPoint(
                    x: node.position.x,
                    y: node.position.y - config.nodeHeight / 2
                )
                edges.append(edge)
            }
        }

        return edges
    }
}

// MARK: - DAGLayout Extension

extension DAGLayout {
    init(nodes: [String: DAGNode], edges: [DAGEdge], layers: [[String]], size: CGSize) {
        self.nodes = nodes
        self.edges = edges
        self.layers = layers
        self.size = size
    }

    /// Check if the graph has meaningful parallel execution
    var hasParallelExecution: Bool {
        // Check if any layer has more than one node
        layers.contains { $0.count > 1 }
    }

    /// Check if the graph has explicit dependencies
    var hasDependencies: Bool {
        nodes.values.contains { !$0.parentIds.isEmpty }
    }

    /// Determine if DAG view is recommended over list view
    var shouldShowDAG: Bool {
        hasParallelExecution || hasDependencies
    }
}
