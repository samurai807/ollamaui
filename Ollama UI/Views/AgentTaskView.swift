//
//  AgentTaskView.swift
//  Ollama UI
//
//  Expandable task view for agent mode with Manus-style UI
//

import SwiftUI

/// Displays a single agent task with expandable subtasks
struct AgentTaskView: View {
    @Binding var task: AgentTask
    var onFileSelect: ((String) -> Void)?
    @State private var isHovering: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Task Header
            Button(action: { withAnimation(.easeInOut(duration: 0.2)) { task.isExpanded.toggle() } }) {
                HStack(spacing: 12) {
                    // Status indicator
                    TaskStatusIcon(status: task.status)

                    // Task title
                    Text(task.title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.primary)
                        .lineLimit(2)

                    Spacer()

                    // Progress indicator (for in-progress tasks)
                    if task.status == .inProgress {
                        TaskProgressView(progress: task.calculatedProgress)
                    }

                    // Subtask count badge
                    if !task.subtasks.isEmpty {
                        HStack(spacing: 4) {
                            let completedCount = task.subtasks.filter { $0.status == .completed }.count
                            Text("\(completedCount)/\(task.subtasks.count)")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.secondary)

                            // Expand/collapse chevron
                            Image(systemName: task.isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(taskBackgroundColor)
                .cornerRadius(8)
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isHovering = hovering
            }

            // Subtasks (expanded)
            if task.isExpanded && !task.subtasks.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    // Vertical connector line
                    HStack(alignment: .top, spacing: 0) {
                        // Left connector
                        Rectangle()
                            .fill(Color.secondary.opacity(0.2))
                            .frame(width: 2)
                            .padding(.leading, 18)

                        // Subtasks / details
                        VStack(alignment: .leading, spacing: 6) {
                            if !task.subtasks.isEmpty {
                                ForEach(task.subtasks) { subtask in
                                    SubtaskRow(subtask: subtask)
                                }
                            } else if let details = task.details, !details.isEmpty {
                                Text(details)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.leading, 16)
                        .padding(.vertical, 8)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // Task details (if any)
if task.isExpanded, let details = task.details, !details.isEmpty {
    Text(details)
        .font(.system(size: 12))
        .foregroundColor(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .padding(.leading, 24)
}
        }
    }

    private var taskBackgroundColor: Color {
        switch task.status {
        case .pending:
            return isHovering ? Color.secondary.opacity(0.1) : Color.clear
        case .inProgress:
            return Color.blue.opacity(isHovering ? 0.15 : 0.1)
        case .completed:
            return Color.green.opacity(isHovering ? 0.15 : 0.1)
        case .failed:
            return Color.red.opacity(isHovering ? 0.15 : 0.1)
        }
    }
}

/// Subtask row within a task
struct SubtaskRow: View {
    let subtask: AgentSubtask

    var body: some View {
        HStack(spacing: 10) {
            // Status icon (smaller)
            Image(systemName: subtask.status.systemImage)
                .font(.system(size: 10))
                .foregroundColor(statusColor)

            Text(subtask.title)
                .font(.system(size: 13))
                .foregroundColor(subtask.status == .completed ? .secondary : .primary)
                .strikethrough(subtask.status == .completed)

            Spacer()
        }
        .padding(.vertical, 4)
    }

    private var statusColor: Color {
        switch subtask.status {
        case .pending: return .secondary
        case .inProgress: return .blue
        case .completed: return .green
        case .failed: return .red
        }
    }
}

/// Task status icon with animation
struct TaskStatusIcon: View {
    let status: AgentTaskStatus
    @State private var isAnimating = false

    var body: some View {
        ZStack {
            if status == .inProgress {
                // Animated progress circle
                Circle()
                    .stroke(Color.blue.opacity(0.3), lineWidth: 2)
                    .frame(width: 20, height: 20)

                Circle()
                    .trim(from: 0, to: 0.3)
                    .stroke(Color.blue, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .frame(width: 20, height: 20)
                    .rotationEffect(.degrees(isAnimating ? 360 : 0))
                    .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: isAnimating)
                    .onAppear { isAnimating = true }
            } else {
                Image(systemName: status.systemImage)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(statusColor)
            }
        }
        .frame(width: 20, height: 20)
    }

    private var statusColor: Color {
        switch status {
        case .pending: return .secondary
        case .inProgress: return .blue
        case .completed: return .green
        case .failed: return .red
        }
    }
}

/// Circular progress view for tasks
struct TaskProgressView: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.blue.opacity(0.2), lineWidth: 3)

            Circle()
                .trim(from: 0, to: progress)
                .stroke(Color.blue, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))

            Text("\(Int(progress * 100))%")
                .font(.system(size: 8, weight: .semibold))
                .foregroundColor(.blue)
        }
        .frame(width: 32, height: 32)
    }
}

/// Container view for all agent tasks
struct AgentTasksListView: View {
    @ObservedObject var agentManager: AgentManager
    var onSelectFile: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if agentManager.currentTasks.isEmpty {
                EmptyTasksView()
            } else {
                ForEach($agentManager.currentTasks) { $task in
                    AgentTaskView(task: $task, onFileSelect: onSelectFile)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// Empty state when no tasks
struct EmptyTasksView: View {
    var body: some View {
        HStack {
            Spacer()
            VStack(spacing: 8) {
                Image(systemName: "checklist")
                    .font(.system(size: 24))
                    .foregroundColor(.secondary.opacity(0.5))

                Text("No active tasks")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
            }
            .padding(.vertical, 20)
            Spacer()
        }
    }
}

// MARK: - Preview

#Preview {
    VStack(spacing: 16) {
        AgentTaskView(task: .constant(AgentTask(
            title: "Extract images from website",
            status: .inProgress,
            progress: 0.6,
            subtasks: [
                AgentSubtask(title: "Navigate to URL", status: .completed),
                AgentSubtask(title: "Find image elements", status: .inProgress),
                AgentSubtask(title: "Download images", status: .pending),
                AgentSubtask(title: "Save to catalog", status: .pending)
            ],
            isExpanded: true
        )))

        AgentTaskView(task: .constant(AgentTask(
            title: "Deliver catalog to user",
            status: .completed,
            progress: 1.0,
            subtasks: [],
            isExpanded: false
        )))

        AgentTaskView(task: .constant(AgentTask(
            title: "Process data",
            status: .failed,
            progress: 0.3,
            subtasks: [],
            isExpanded: false,
            details: "Connection timeout after 30 seconds"
        )))
    }
    .padding()
    .frame(width: 400)
}
