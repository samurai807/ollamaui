//
//  ObjectiveGroupView.swift
//  Ollama UI
//
//  Manus-style objective group view with collapsible header and nested tool calls
//

import SwiftUI

/// Manus-style collapsible objective view that groups tool calls under a high-level goal
struct ObjectiveGroupView: View {
    let objective: AgentObjective
    var onFileSelect: ((String) -> Void)?

    @State private var isExpanded: Bool = true
    @State private var isHovering: Bool = false

    /// Computed status from tool calls
    private var status: ObjectiveStatus {
        objective.computedStatus
    }

    /// Status icon based on current state
    private var statusIcon: String {
        switch status {
        case .pending:
            return "circle"
        case .inProgress:
            return "circle.dotted"
        case .completed:
            return "checkmark.circle.fill"
        case .failed:
            return "xmark.circle.fill"
        }
    }

    /// Status color
    private var statusColor: Color {
        switch status {
        case .pending:
            return .secondary
        case .inProgress:
            return .blue
        case .completed:
            return Color(NSColor.systemGray)
        case .failed:
            return .red
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Collapsible header row
            headerRow

            // Expanded content
            if isExpanded {
                expandedContent
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(NSColor.controlBackgroundColor).opacity(isHovering ? 0.5 : 0.3))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.secondary.opacity(0.1), lineWidth: 0.5)
        )
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
    }

    /// Header row with status, title, timestamp, and chevron
    private var headerRow: some View {
        Button(action: {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                isExpanded.toggle()
            }
        }) {
            HStack(spacing: 12) {
                // Status indicator
                if status == .inProgress {
                    ProgressView()
                        .scaleEffect(0.5)
                        .frame(width: 20, height: 20)
                } else {
                    Image(systemName: statusIcon)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(statusColor)
                        .frame(width: 20)
                }

                // Title
                Text(objective.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Spacer()

                // Progress indicator (e.g., "2/3")
                if objective.toolCalls.count > 1 {
                    let completed = objective.toolCalls.filter { $0.result != nil }.count
                    Text("\(completed)/\(objective.toolCalls.count)")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(Color.secondary.opacity(0.1))
                        )
                }

                // Timestamp
                Text(objective.formattedTime)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(.secondary)

                // Expand/collapse chevron
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Expanded content with description and tool calls
    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Description card (if present)
            if let description = objective.description, !description.isEmpty {
                descriptionCard(description)
            }

            // Tool action pills
            if !objective.toolCalls.isEmpty {
                toolCallsList
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .padding(.top, 4)
    }

    /// Description card with LLM's explanation
    private func descriptionCard(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundColor(.secondary)
            .lineLimit(4)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(NSColor.textBackgroundColor).opacity(0.5))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.secondary.opacity(0.1), lineWidth: 0.5)
            )
    }

    /// List of tool call pills
    private var toolCallsList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(objective.toolCalls) { toolCall in
                ToolActionPill(
                    record: toolCall,
                    indentLevel: 0,
                    onSelect: {
                        if let path = toolCall.arguments["path"]?.value as? String {
                            onFileSelect?(path)
                        }
                    }
                )
            }
        }
    }
}

/// Container view for displaying a list of objectives
struct ObjectiveListView: View {
    let objectives: [AgentObjective]
    var onFileSelect: ((String) -> Void)?

    /// Overall progress
    private var progressText: String {
        let completed = objectives.filter { $0.computedStatus == .completed }.count
        return "\(completed)/\(objectives.count)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Progress header (if multiple objectives)
            if objectives.count > 1 {
                HStack {
                    Text("Objectives")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)

                    Spacer()

                    Text(progressText)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 4)
            }

            // Objective cards
            ForEach(objectives) { objective in
                ObjectiveGroupView(
                    objective: objective,
                    onFileSelect: onFileSelect
                )
            }
        }
    }
}

// MARK: - Preview

#Preview("Manus-style Objectives") {
    let sampleObjectives = [
        AgentObjective(
            title: "Initialize web project with static scaffold",
            description: "Building a simple, two-player web Tic Tac Toe game using HTML, CSS, and JavaScript. The game will feature a clean, modern design with responsive layout.",
            toolCalls: [
                ToolCallRecord(
                    tool: "mkdir",
                    arguments: ["path": AnyCodableValue("tic-tac-toe")],
                    result: ToolResultRecord(success: true, output: "Created", error: nil, executionTime: 0.01)
                ),
                ToolCallRecord(
                    tool: "write_file",
                    arguments: ["path": AnyCodableValue("tic-tac-toe/index.html")],
                    result: ToolResultRecord(success: true, output: "Written", error: nil, executionTime: 0.02)
                ),
                ToolCallRecord(
                    tool: "write_file",
                    arguments: ["path": AnyCodableValue("tic-tac-toe/styles.css")],
                    result: ToolResultRecord(success: true, output: "Written", error: nil, executionTime: 0.02)
                )
            ],
            status: .completed,
            timestamp: Date().addingTimeInterval(-120)
        ),
        AgentObjective(
            title: "Develop Tic Tac Toe game logic and UI styling",
            description: "I've chosen a Neon Cyberpunk aesthetic with glowing neon colors against a dark background. The game board features pulsing grid lines and animated X/O markers.",
            toolCalls: [
                ToolCallRecord(
                    tool: "write_file",
                    arguments: ["path": AnyCodableValue("tic-tac-toe/script.js")],
                    result: ToolResultRecord(success: true, output: "Written", error: nil, executionTime: 0.03)
                ),
                ToolCallRecord(
                    tool: "edit_file",
                    arguments: ["path": AnyCodableValue("tic-tac-toe/styles.css")],
                    result: nil  // In progress
                )
            ],
            status: .inProgress,
            timestamp: Date().addingTimeInterval(-60)
        ),
        AgentObjective(
            title: "Add winning animations and sound effects",
            description: nil,
            toolCalls: [],
            status: .pending,
            timestamp: Date()
        )
    ]

    return ScrollView {
        ObjectiveListView(
            objectives: sampleObjectives,
            onFileSelect: { path in
                print("Selected: \(path)")
            }
        )
        .padding()
    }
    .frame(width: 500, height: 600)
    .background(Color(NSColor.windowBackgroundColor))
}

#Preview("Single Objective") {
    ObjectiveGroupView(
        objective: AgentObjective(
            title: "Creating project structure",
            description: "Setting up the initial directory structure and configuration files for the React application.",
            toolCalls: [
                ToolCallRecord(
                    tool: "mkdir",
                    arguments: ["path": AnyCodableValue("src")],
                    result: ToolResultRecord(success: true, output: "OK", error: nil, executionTime: 0.01)
                ),
                ToolCallRecord(
                    tool: "mkdir",
                    arguments: ["path": AnyCodableValue("src/components")],
                    result: ToolResultRecord(success: true, output: "OK", error: nil, executionTime: 0.01)
                ),
                ToolCallRecord(
                    tool: "write_file",
                    arguments: ["path": AnyCodableValue("package.json")],
                    result: ToolResultRecord(success: true, output: "OK", error: nil, executionTime: 0.02)
                )
            ],
            status: .completed
        ),
        onFileSelect: { _ in }
    )
    .padding()
    .frame(width: 450)
}
