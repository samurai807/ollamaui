//
//  AgentActivityBar.swift
//  Ollama UI
//
//  Shows current agent activity status (Manus-style)
//

import SwiftUI

struct AgentActivityBar: View {
    @ObservedObject var agentManager: AgentManager
    @State private var pulseAnimation = false

    var body: some View {
        HStack(spacing: 10) {
            if let activity = agentManager.currentActivity {
                // Pulsing activity indicator
                ZStack {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 8, height: 8)

                    Circle()
                        .stroke(Color.green.opacity(0.4), lineWidth: 2)
                        .frame(width: 16, height: 16)
                        .scaleEffect(pulseAnimation ? 1.3 : 1.0)
                        .opacity(pulseAnimation ? 0 : 0.6)
                }
                .onAppear {
                    withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: false)) {
                        pulseAnimation = true
                    }
                }

                // Tool icon
                Image(systemName: activity.icon)
                    .foregroundColor(.green)
                    .font(.system(size: 13, weight: .medium))

                // "Agent is using [Tool]"
                Text("Agent is using")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)

                Text(activity.tool)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.primary)

                // Divider
                Text("|")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary.opacity(0.5))

                // Action + target
                Text(activity.action)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)

                if let target = activity.target {
                    Text(truncatePath(target))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                        .help(target) // Full path on hover
                }

                Spacer()

                // Elapsed time with subtle background
                Text(elapsedTime(from: activity.startTime))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(Color.green.opacity(0.1))
                    )
            } else {
                // Idle state
                Circle()
                    .fill(Color.gray.opacity(0.4))
                    .frame(width: 8, height: 8)

                Text("Idle")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)

                Spacer()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(NSColor.controlBackgroundColor))
        .overlay(
            Rectangle()
                .fill(Color.green.opacity(agentManager.currentActivity != nil ? 0.1 : 0))
                .allowsHitTesting(false)
        )
    }

    private func elapsedTime(from date: Date) -> String {
        let elapsed = Date().timeIntervalSince(date)
        if elapsed < 60 {
            return String(format: "%.1fs", elapsed)
        } else {
            let minutes = Int(elapsed) / 60
            let seconds = Int(elapsed) % 60
            return String(format: "%d:%02d", minutes, seconds)
        }
    }

    private func truncatePath(_ path: String) -> String {
        if path.count > 35 {
            let filename = (path as NSString).lastPathComponent
            if filename.count > 30 {
                return String(filename.prefix(27)) + "..."
            }
            return "..." + String(path.suffix(32))
        }
        return path
    }
}

// Preview helper for simulating activity
struct ActivityPreviewHelper: View {
    @StateObject private var agentManager = AgentManager()
    let simulateActivity: Bool

    var body: some View {
        AgentActivityBar(agentManager: agentManager)
            .onAppear {
                if simulateActivity {
                    // Simulate activity for preview
                    agentManager.setActivity(tool: "Editor", action: "Creating file", target: "plan/todo.md")
                }
            }
    }
}

#Preview("Active - Creating File") {
    ActivityPreviewHelper(simulateActivity: true)
        .frame(width: 500)
}

#Preview("Idle") {
    ActivityPreviewHelper(simulateActivity: false)
        .frame(width: 500)
}
