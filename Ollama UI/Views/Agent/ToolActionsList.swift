//
//  ToolActionsList.swift
//  Ollama UI
//
//  Container for tool action pills (Manus-style grouped display)
//

import SwiftUI

/// Container that displays tool actions as compact pills
struct ToolActionsList: View {
    let records: [ToolCallRecord]
    var onFileSelect: ((String) -> Void)?
    var onFileOpen: ((String) -> Void)?

    var body: some View {
        let filteredRecords = records.filter { $0.shouldDisplayInTranscript }

        if filteredRecords.isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(filteredRecords) { record in
                    ToolActionPill(
                        record: record,
                        onSelect: {
                            if let path = record.arguments["path"]?.value as? String {
                                onFileSelect?(path)
                            }
                        },
                        onOpen: {
                            if let path = record.arguments["path"]?.value as? String {
                                onFileOpen?(path)
                            }
                        }
                    )
                }
            }
            .padding(.top, 4)
        }
    }
}

/// Alternative horizontal wrapping layout for pills
struct ToolActionsFlowLayout: View {
    let records: [ToolCallRecord]
    var onFileSelect: ((String) -> Void)?
    var onFileOpen: ((String) -> Void)?

    var body: some View {
        let filteredRecords = records.filter { $0.shouldDisplayInTranscript }

        if filteredRecords.isEmpty {
            EmptyView()
        } else {
            FlowLayout(spacing: 6) {
                ForEach(filteredRecords) { record in
                    ToolActionPill(
                        record: record,
                        onSelect: {
                            if let path = record.arguments["path"]?.value as? String {
                                onFileSelect?(path)
                            }
                        },
                        onOpen: {
                            if let path = record.arguments["path"]?.value as? String {
                                onFileOpen?(path)
                            }
                        }
                    )
                }
            }
            .padding(.top, 4)
        }
    }
}

/// Simple flow layout that wraps pills horizontally
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrangeSubviews(proposal: proposal, subviews: subviews)
        return result.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrangeSubviews(proposal: proposal, subviews: subviews)

        for (index, subview) in subviews.enumerated() {
            if index < result.positions.count {
                let position = result.positions[index]
                subview.place(
                    at: CGPoint(x: bounds.minX + position.x, y: bounds.minY + position.y),
                    proposal: ProposedViewSize(subview.sizeThatFits(.unspecified))
                )
            }
        }
    }

    private func arrangeSubviews(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, positions: [CGPoint]) {
        let maxWidth = proposal.width ?? .infinity
        var positions: [CGPoint] = []
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0
        var maxX: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)

            if currentX + size.width > maxWidth && currentX > 0 {
                // Move to next line
                currentX = 0
                currentY += lineHeight + spacing
                lineHeight = 0
            }

            positions.append(CGPoint(x: currentX, y: currentY))
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            maxX = max(maxX, currentX - spacing)
        }

        return (
            size: CGSize(width: maxX, height: currentY + lineHeight),
            positions: positions
        )
    }
}

#Preview("Tool Actions List - Vertical") {
    ToolActionsList(
        records: [
            ToolCallRecord(
                tool: "mkdir",
                arguments: ["path": AnyCodableValue("src")],
                result: ToolResultRecord(success: true, output: nil, error: nil, executionTime: 0.01)
            ),
            ToolCallRecord(
                tool: "write_file",
                arguments: ["path": AnyCodableValue("src/index.js"), "content": AnyCodableValue("console.log('Hi')")],
                result: ToolResultRecord(success: true, output: nil, error: nil, executionTime: 0.015)
            ),
            ToolCallRecord(
                tool: "write_file",
                arguments: ["path": AnyCodableValue("src/utils.js"), "content": AnyCodableValue("export const util = () => {}")],
                result: ToolResultRecord(success: true, output: nil, error: nil, executionTime: 0.012)
            )
        ],
        onFileSelect: { path in print("Selected: \(path)") }
    )
    .padding()
    .frame(width: 400)
}

#Preview("Tool Actions Flow - Horizontal Wrap") {
    ToolActionsFlowLayout(
        records: [
            ToolCallRecord(
                tool: "mkdir",
                arguments: ["path": AnyCodableValue("src")],
                result: ToolResultRecord(success: true, output: nil, error: nil, executionTime: 0.01)
            ),
            ToolCallRecord(
                tool: "mkdir",
                arguments: ["path": AnyCodableValue("docs")],
                result: ToolResultRecord(success: true, output: nil, error: nil, executionTime: 0.01)
            ),
            ToolCallRecord(
                tool: "write_file",
                arguments: ["path": AnyCodableValue("README.md"), "content": AnyCodableValue("# Project")],
                result: ToolResultRecord(success: true, output: nil, error: nil, executionTime: 0.015)
            ),
            ToolCallRecord(
                tool: "write_file",
                arguments: ["path": AnyCodableValue("src/index.js"), "content": AnyCodableValue("console.log('Hi')")],
                result: ToolResultRecord(success: true, output: nil, error: nil, executionTime: 0.015)
            )
        ],
        onFileSelect: { path in print("Selected: \(path)") }
    )
    .padding()
    .frame(width: 400)
}
