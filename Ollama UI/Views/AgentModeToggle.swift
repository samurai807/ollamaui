//
//  AgentModeToggle.swift
//  Ollama UI
//
//  Toggle button for enabling/disabling agent mode
//

import SwiftUI

/// Toggle button for agent mode in chat header
struct AgentModeToggle: View {
    @ObservedObject var agentManager: AgentManager
    let chat: Chat
    let onToggle: () -> Void

    @State private var isHovering = false
    @State private var showTooltip = false

    var body: some View {
        Button(action: onToggle) {
            ZStack {
                // Background glow when active
                if agentManager.isAgentModeActive {
                    Circle()
                        .fill(Color.green.opacity(0.2))
                        .frame(width: 32, height: 32)
                        .scaleEffect(isHovering ? 1.15 : 1.0)
                }

                // Icon only - no text for clean responsive design
                if agentManager.isLoading {
                    ProgressView()
                        .scaleEffect(0.7)
                        .frame(width: 20, height: 20)
                } else {
                    Image(systemName: agentManager.isAgentModeActive ? "bolt.circle.fill" : "bolt.circle")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(iconColor)
                }
            }
            .frame(width: 32, height: 32)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(backgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(borderColor, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
        .help(helpText)
        .disabled(agentManager.isLoading)
    }

    private var iconColor: Color {
        if agentManager.isAgentModeActive {
            return .green
        } else if isHovering {
            return .blue
        }
        return .primary.opacity(0.7)
    }

    private var backgroundColor: Color {
        if agentManager.isAgentModeActive {
            return Color.green.opacity(0.15)
        } else if isHovering {
            return Color.blue.opacity(0.1)
        }
        return Color.secondary.opacity(0.08)
    }

    private var borderColor: Color {
        if agentManager.isAgentModeActive {
            return Color.green.opacity(0.3)
        } else if isHovering {
            return Color.blue.opacity(0.3)
        }
        return Color.secondary.opacity(0.15)
    }

    private var helpText: String {
        if agentManager.isLoading {
            return "Starting agent mode..."
        } else if agentManager.isAgentModeActive {
            return "Click to exit agent mode"
        } else {
            return "Click to enter agent mode with browser automation"
        }
    }
}

/// Compact agent mode indicator for smaller spaces
struct AgentModeIndicator: View {
    @ObservedObject var agentManager: AgentManager

    var body: some View {
        if agentManager.isAgentModeActive {
            HStack(spacing: 4) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 6, height: 6)

                Text("Agent Mode")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.green)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.green.opacity(0.1))
            .cornerRadius(4)
        }
    }
}

/// Container status indicator for agent mode
struct AgentContainerIndicator: View {
    @ObservedObject var agentManager: AgentManager

    var body: some View {
        HStack(spacing: 6) {
            // Status dot
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)

            // Status text
            Text(agentManager.containerState.displayName)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
        }
    }

    private var statusColor: Color {
        switch agentManager.containerState {
        case .none, .stopped:
            return .gray
        case .creating, .starting, .stopping:
            return .orange
        case .running:
            return .green
        case .error:
            return .red
        }
    }
}

// MARK: - Preview

#Preview("Agent Mode Toggle") {
    VStack(spacing: 20) {
        // Inactive state
        let inactiveManager = AgentManager()
        AgentModeToggle(
            agentManager: inactiveManager,
            chat: Chat(title: "Test Chat", model: "llama3"),
            onToggle: {}
        )

        // Active state (simulated)
        let activeManager = AgentManager()
        AgentModeToggle(
            agentManager: activeManager,
            chat: Chat(title: "Test Chat", model: "llama3"),
            onToggle: {}
        )
    }
    .padding()
}
