//
//  ActionGroupView.swift
//  Ollama UI
//
//  Manus-style collapsible action group view
//

import SwiftUI

/// Manus-style collapsible action group
struct ActionGroupView: View {
    let group: ActionGroup
    var onFileSelect: ((String) -> Void)?
    var onFileOpen: ((String) -> Void)?

    @State private var isExpanded: Bool = true
    @State private var isHovering: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    private var status: ActionGroupStatus {
        group.computedStatus
    }

    private var statusColor: Color {
        switch status {
        case .pending:    return .secondary
        case .inProgress: return .blue
        case .completed:  return .green
        case .failed:     return .red
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerRow

            if isExpanded {
                expandedContent
                    .transition(.opacity)
            }
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.1)) {
                isHovering = hovering
            }
        }
        .onAppear {
            isExpanded = group.isExpanded
        }
    }

    // MARK: - Header Row (Manus-style: dot + title + chevron)

    private var headerRow: some View {
        Button(action: {
            withAnimation(.easeInOut(duration: 0.2)) {
                isExpanded.toggle()
            }
        }) {
            HStack(spacing: 8) {
                // Status dot
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)

                // Header text
                Text(group.header)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Spacer()

                // Collapse chevron
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.secondary)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Expanded Content

    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Description (concise, Manus-style)
            if let description = group.description, !description.isEmpty {
                Text(description)
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .padding(.leading, 16)
                    .padding(.bottom, 4)
            }

            // Tool pills (compact, stacked)
            ForEach(group.actions) { action in
                VStack(alignment: .leading, spacing: 2) {
                    // Action description (if present)
                    if let desc = action.description, !desc.isEmpty {
                        Text(desc)
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                            .padding(.leading, 16)
                    }

                    // Tool pill
                    ToolActionPill(
                        record: action.toolCall,
                        indentLevel: 0,
                        onSelect: {
                            if let path = action.toolCall.arguments["path"]?.value as? String {
                                onFileSelect?(path)
                            }
                        },
                        onOpen: {
                            if let path = action.toolCall.arguments["path"]?.value as? String {
                                onFileOpen?(path)
                            }
                        }
                    )
                    .padding(.leading, 16)
                }
            }
        }
        .padding(.bottom, 8)
    }
}

/// Individual action item row (simplified for Manus style)
struct ActionItemRow: View {
    let action: ActionItem
    let isLast: Bool
    var onFileSelect: ((String) -> Void)?
    var onFileOpen: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Action description
            if let description = action.description, !description.isEmpty {
                Text(description)
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
            }

            // Tool pill
            ToolActionPill(
                record: action.toolCall,
                indentLevel: 0,
                onSelect: {
                    if let path = action.toolCall.arguments["path"]?.value as? String {
                        onFileSelect?(path)
                    }
                },
                onOpen: {
                    if let path = action.toolCall.arguments["path"]?.value as? String {
                        onFileOpen?(path)
                    }
                }
            )
        }
    }
}

/// Container for displaying a list of action groups
struct ActionGroupListView: View {
    let groups: [ActionGroup]
    var onFileSelect: ((String) -> Void)?
    var onFileOpen: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(groups) { group in
                ActionGroupView(
                    group: group,
                    onFileSelect: onFileSelect,
                    onFileOpen: onFileOpen
                )
            }
        }
    }
}

// MARK: - Previews

#Preview("Action Group View - Manus Style") {
    let sampleToolCalls = [
        ToolCallRecord(
            tool: "browser_navigate",
            arguments: ["url": AnyCodableValue("https://www.ycombinator.com/companies?batch=w25")],
            result: ToolResultRecord(success: true, output: "OK", error: nil, executionTime: 1.5)
        ),
        ToolCallRecord(
            tool: "browser_view",
            arguments: [:],
            result: ToolResultRecord(success: true, output: "OK", error: nil, executionTime: 0.3)
        ),
        ToolCallRecord(
            tool: "browser_search",
            arguments: ["query": AnyCodableValue("Y Combinator W25 B2B companies list")],
            result: ToolResultRecord(success: true, output: "OK", error: nil, executionTime: 0.8)
        )
    ]

    let sampleGroup = ActionGroup(
        header: "Navigate to YC website and locate W25 B2B companies",
        description: "I've confirmed the plan to visit YC's site, locate W25 B2B companies, and gather their info.",
        actions: sampleToolCalls.map { ActionItem(toolCall: $0, description: nil) }
    )

    return VStack(spacing: 16) {
        ActionGroupView(group: sampleGroup)
            .frame(width: 500)

        ActionGroupView(group: ActionGroup(
            header: "Compile data into structured table",
            description: nil,
            actions: [],
            status: .pending
        ))
        .frame(width: 500)
    }
    .padding()
}
