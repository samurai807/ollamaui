//
//  PlanView.swift
//  Ollama UI
//
//  Manus-style plan visualization view
//

import SwiftUI

struct PlanView: View {
    @ObservedObject var plannerManager: PlannerManager

    @State private var expandedSteps: Set<Int> = []
    @State private var showHistory = false

    var body: some View {
        VStack(spacing: 0) {
            header

            Divider()

            if let plan = plannerManager.currentPlan {
                planContent(plan)
            } else {
                emptyState
            }
        }
        .frame(minHeight: 200)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            Label("Plan", systemImage: "list.number")
                .font(.system(size: 12, weight: .semibold))

            if let plan = plannerManager.currentPlan {
                Text(plan.progressText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)

                Spacer()

                // Status badge
                statusBadge(for: plan.status)
            } else {
                Spacer()
            }

            // History toggle
            Button(action: { showHistory.toggle() }) {
                Label("History", systemImage: showHistory ? "clock.fill" : "clock")
                    .labelStyle(.iconOnly)
            }
            .help("Show plan history")
            .disabled(plannerManager.planHistory.isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(NSColor.controlBackgroundColor))
    }

    // MARK: - Plan Content

    private func planContent(_ plan: AgentPlan) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Objective
                objectiveSection(plan)

                // Progress bar
                progressSection(plan)

                Divider()
                    .padding(.horizontal, 12)

                // Steps
                stepsSection(plan)
            }
            .padding(.vertical, 8)
        }
        .background(Color(NSColor.textBackgroundColor))
    }

    private func objectiveSection(_ plan: AgentPlan) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Objective")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.secondary)

            Text(plan.objective)
                .font(.system(size: 12))
                .foregroundColor(.primary)
                .lineLimit(3)
        }
        .padding(.horizontal, 12)
    }

    private func progressSection(_ plan: AgentPlan) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Progress")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.secondary)

                Spacer()

                Text("\(Int(plan.progress * 100))%")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
            }

            ProgressView(value: plan.progress)
                .progressViewStyle(.linear)
                .tint(progressColor(for: plan))
        }
        .padding(.horizontal, 12)
    }

    private func stepsSection(_ plan: AgentPlan) -> some View {
        LazyVStack(alignment: .leading, spacing: 6) {
            ForEach(plan.steps) { step in
                PlanStepRow(
                    step: step,
                    isExpanded: expandedSteps.contains(step.number),
                    onToggle: {
                        if expandedSteps.contains(step.number) {
                            expandedSteps.remove(step.number)
                        } else {
                            expandedSteps.insert(step.number)
                        }
                    }
                )
            }
        }
        .padding(.horizontal, 8)
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "list.number")
                .font(.system(size: 32))
                .foregroundColor(.secondary)

            Text("No active plan")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.secondary)

            Text("A plan will appear here when the agent generates one for complex tasks")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(NSColor.textBackgroundColor))
    }

    // MARK: - Helpers

    private func statusBadge(for status: AgentPlanStatus) -> some View {
        HStack(spacing: 4) {
            Image(systemName: status.systemImage)
                .font(.system(size: 9))
            Text(status.displayName)
                .font(.system(size: 9, weight: .medium))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(statusColor(for: status).opacity(0.15))
        .foregroundColor(statusColor(for: status))
        .cornerRadius(4)
    }

    private func statusColor(for status: AgentPlanStatus) -> Color {
        switch status {
        case .pending: return .gray
        case .active: return .blue
        case .completed: return .green
        case .failed: return .red
        case .paused: return .orange
        case .cancelled: return .gray
        }
    }

    private func progressColor(for plan: AgentPlan) -> Color {
        if plan.failedSteps > 0 {
            return .red
        } else if plan.status == .completed {
            return .green
        } else {
            return .blue
        }
    }
}

// MARK: - Plan Step Row

struct PlanStepRow: View {
    let step: AgentPlanStep
    let isExpanded: Bool
    let onToggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Main row
            HStack(spacing: 8) {
                // Status indicator
                stepStatusIndicator

                // Step number
                Text("\(step.number).")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(.secondary)
                    .frame(width: 20, alignment: .trailing)

                // Description
                Text(step.description)
                    .font(.system(size: 11))
                    .foregroundColor(.primary)
                    .lineLimit(isExpanded ? nil : 1)

                Spacer()

                // Duration
                if let duration = step.formattedDuration {
                    Text(duration)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(.secondary)
                }

                // Expand button
                Button(action: onToggle) {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(backgroundForStep)
            .cornerRadius(6)
            .contentShape(Rectangle())
            .onTapGesture { onToggle() }

            // Expanded details
            if isExpanded {
                expandedDetails
            }
        }
    }

    private var stepStatusIndicator: some View {
        Group {
            switch step.status {
            case .pending:
                Circle()
                    .stroke(Color.gray, lineWidth: 1.5)
                    .frame(width: 14, height: 14)
            case .inProgress:
                ProgressView()
                    .scaleEffect(0.6)
                    .frame(width: 14, height: 14)
            case .completed:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundColor(.green)
            case .failed:
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundColor(.red)
            case .skipped:
                Image(systemName: "forward.circle.fill")
                    .font(.system(size: 14))
                    .foregroundColor(.orange)
            }
        }
    }

    private var backgroundForStep: Color {
        switch step.status {
        case .inProgress:
            return Color.blue.opacity(0.1)
        case .failed:
            return Color.red.opacity(0.1)
        default:
            return Color.clear
        }
    }

    @ViewBuilder
    private var expandedDetails: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Tool calls
            if !step.toolCalls.isEmpty {
                HStack {
                    Image(systemName: "play.circle")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    Text("\(step.toolCalls.count) tool call(s)")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
            }

            // Error
            if let error = step.error {
                HStack(alignment: .top) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 10))
                        .foregroundColor(.red)
                    Text(error)
                        .font(.system(size: 10))
                        .foregroundColor(.red)
                        .lineLimit(3)
                }
            }

            // Reflection
            if let reflection = step.reflection {
                HStack(alignment: .top) {
                    Image(systemName: "lightbulb")
                        .font(.system(size: 10))
                        .foregroundColor(.yellow)
                    Text(reflection)
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .italic()
                        .lineLimit(3)
                }
            }

            // Notes
            if let notes = step.notes {
                HStack(alignment: .top) {
                    Image(systemName: "note.text")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    Text(notes)
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(3)
                }
            }
        }
        .padding(.leading, 42)
        .padding(.trailing, 8)
        .padding(.bottom, 4)
    }
}

// MARK: - Compact Plan Progress View

/// A compact view for showing plan progress in the chat header or activity bar
struct CompactPlanProgressView: View {
    @ObservedObject var plannerManager: PlannerManager

    var body: some View {
        if let plan = plannerManager.currentPlan, plan.status == .active {
            HStack(spacing: 6) {
                // Progress indicator
                ProgressView()
                    .scaleEffect(0.6)

                // Current step info
                if let currentStep = plan.currentStep {
                    Text("Step \(currentStep.number)/\(plan.totalSteps)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)

                    Text(currentStep.description.prefix(30))
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.blue.opacity(0.1))
            .cornerRadius(6)
        }
    }
}

// MARK: - Preview

#Preview {
    PlanView(plannerManager: PlannerManager.shared)
        .frame(width: 350, height: 400)
}
