//
//  AgentActivityBar.swift
//  Ollama UI
//
//  Shows current agent activity status (Manus-style)
//

import SwiftUI

struct AgentActivityBar: View {
    @ObservedObject var agentManager: AgentManager

    var body: some View {
        HStack(spacing: 8) {
            if let activity = agentManager.currentActivity {
                // Activity indicator (pulsing dot)
                Circle()
                    .fill(Color.green)
                    .frame(width: 8, height: 8)
                    .overlay(
                        Circle()
                            .stroke(Color.green.opacity(0.5), lineWidth: 2)
                            .scaleEffect(1.5)
                            .opacity(0.8)
                    )

                Image(systemName: activity.icon)
                    .foregroundColor(.secondary)
                    .font(.system(size: 12))

                Text(activity.tool)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.primary)

                Text("is \(activity.action)")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)

                if let target = activity.target {
                    Text(target)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(.blue)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            } else {
                Circle()
                    .fill(Color.gray.opacity(0.5))
                    .frame(width: 8, height: 8)

                Text("Idle")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }

            Spacer()

            // Optional: Show elapsed time
            if let activity = agentManager.currentActivity {
                Text(elapsedTime(from: activity.startTime))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(NSColor.controlBackgroundColor))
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
}

#Preview {
    VStack(spacing: 0) {
        // Active state
        AgentActivityBar(agentManager: {
            let manager = AgentManager()
            // Note: Can't set currentActivity in preview easily
            return manager
        }())

        Divider()

        // Would show idle state
        AgentActivityBar(agentManager: AgentManager())
    }
    .frame(width: 400)
}
