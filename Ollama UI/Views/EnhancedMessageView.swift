// Enhanced Message View Component
// SwiftUI views for displaying rich Claude Code conversation data

import SwiftUI

// MARK: - Enhanced Message View

struct EnhancedMessageView: View {
    let message: EnhancedClaudeMessage
    @State private var isExpanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Header with metadata
            messageHeader

            // Content
            if isExpanded {
                messageContent
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // Footer with tools and stats
            if isExpanded {
                messageFooter
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(messageBackground)
        .cornerRadius(8)
    }

    // MARK: - Header

    private var messageHeader: some View {
        HStack(spacing: 8) {
            // Avatar
            Circle()
                .fill(avatarColor)
                .frame(width: 28, height: 28)
                .overlay(
                    Image(systemName: avatarIcon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                )

            // Role and time
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(roleLabel)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.primary)

                    Text("•")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)

                    Text(timeLabel)
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)

                    if let cwd = message.workingDirectory {
                        Text("•")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)

                        Text(shortenPath(cwd))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                }

                // Model and token info for assistant
                if message.role == .assistant {
                    HStack(spacing: 4) {
                        if let model = message.model {
                            ModelBadge(model: model)
                        }

                        if let usage = message.tokenUsage {
                            TokenUsageBadge(usage: usage)
                        }
                    }
                }
            }

            Spacer()

            // Expand/collapse button
            Button(action: {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isExpanded.toggle()
                }
            }) {
                Image(systemName: isExpanded ? "chevron.up.circle.fill" : "chevron.down.circle.fill")
                    .font(.system(size: 16))
                    .foregroundColor(.secondary.opacity(0.6))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Content

    private var messageContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if message.role == .assistant {
                // Render markdown for assistant messages
                MarkdownView(markdown: message.content)
                    .textSelection(.enabled)
            } else {
                // Plain text for user messages
                Text(message.content)
                    .font(.system(size: 13))
                    .foregroundColor(.primary)
                    .textSelection(.enabled)
            }
        }
        .padding(.leading, 36)  // Indent under avatar
    }

    // MARK: - Footer

    @ViewBuilder
    private var messageFooter: some View {
        if let toolCalls = message.toolCalls, !toolCalls.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Divider()
                    .padding(.leading, 36)

                HStack(spacing: 4) {
                    Image(systemName: "wrench.and.screwdriver.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)

                    Text("Tools:")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)

                    Text(toolCallsSummary(toolCalls))
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
                .padding(.leading, 36)
            }
        }

        if let requestId = message.requestId {
            Text("ID: \(requestId)")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.secondary.opacity(0.5))
                .padding(.leading, 36)
        }
    }

    // MARK: - Helpers

    private var avatarColor: Color {
        switch message.role {
        case .user:
            return .blue
        case .assistant:
            return .purple
        case .system:
            return .orange
        case .tool:
            return .green
        }
    }

    private var avatarIcon: String {
        switch message.role {
        case .user:
            return "person.fill"
        case .assistant:
            return "sparkles"
        case .system:
            return "gear"
        case .tool:
            return "wrench"
        }
    }

    private var roleLabel: String {
        switch message.role {
        case .user:
            return "You"
        case .assistant:
            return "Claude"
        case .system:
            return "System"
        case .tool:
            return "Tool"
        }
    }

    private var timeLabel: String {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return formatter.string(from: message.timestamp)
    }

    private var messageBackground: Color {
        message.role == .user
            ? Color.blue.opacity(0.05)
            : Color.purple.opacity(0.05)
    }

    private func shortenPath(_ path: String) -> String {
        if path.hasPrefix("/Users/") {
            return "~" + path.dropFirst("/Users/\(NSUserName())".count)
        }
        return path
    }

    private func toolCallsSummary(_ calls: [ToolCallSummary]) -> String {
        let grouped = Dictionary(grouping: calls) { $0.toolName }
        let parts = grouped.map { name, calls in
            "\(name) (\(calls.count))"
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Model Badge

struct ModelBadge: View {
    let model: String

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "cpu")
                .font(.system(size: 8))

            Text(shortModelName)
                .font(.system(size: 9, weight: .medium))
        }
        .foregroundColor(.white)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            Capsule()
                .fill(modelColor)
        )
    }

    private var shortModelName: String {
        if model.contains("opus") {
            return "Opus 4.5"
        } else if model.contains("sonnet") {
            return "Sonnet 4.5"
        } else if model.contains("haiku") {
            return "Haiku"
        } else {
            return "Claude"
        }
    }

    private var modelColor: Color {
        if model.contains("opus") {
            return .purple
        } else if model.contains("sonnet") {
            return .blue
        } else {
            return .green
        }
    }
}

// MARK: - Token Usage Badge

struct TokenUsageBadge: View {
    let usage: TokenUsage

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "chart.bar.fill")
                .font(.system(size: 8))

            Text(usage.formattedUsage)
                .font(.system(size: 9, design: .monospaced))
        }
        .foregroundColor(.white)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            Capsule()
                .fill(usageColor)
        )
    }

    private var usageColor: Color {
        let efficiency = usage.cacheEfficiency
        if efficiency > 0.8 {
            return .green
        } else if efficiency > 0.5 {
            return .orange
        } else {
            return .red
        }
    }
}

// MARK: - Session Summary View

struct SessionSummaryView: View {
    let summary: SessionSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Session Summary")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(.secondary)

            HStack(spacing: 16) {
                summaryItem(icon: "bubble.left.and.bubble.right", label: "Messages", value: "\(summary.totalMessages)")
                summaryItem(icon: "person", label: "User", value: "\(summary.userMessages)")
                summaryItem(icon: "sparkles", label: "Claude", value: "\(summary.assistantMessages)")
            }

            HStack(spacing: 16) {
                summaryItem(icon: "wrench.and.screwdriver", label: "Tools", value: "\(summary.toolCalls)")
                summaryItem(icon: "chart.bar", label: "Tokens", value: formatNumber(summary.totalTokens))
                summaryItem(icon: "clock", label: "Duration", value: summary.formattedDuration)
            }

            if summary.totalTokens > 0 {
                HStack(spacing: 4) {
                    Text("Cache efficiency:")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)

                    Text("\(Int(summary.cacheEfficiency * 100))%")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(efficiencyColor)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
    }

    private func summaryItem(icon: String, label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)

                Text(label)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }

            Text(value)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.primary)
        }
    }

    private var efficiencyColor: Color {
        let eff = summary.cacheEfficiency
        if eff > 0.8 {
            return .green
        } else if eff > 0.5 {
            return .orange
        } else {
            return .red
        }
    }

    private func formatNumber(_ num: Int) -> String {
        if num >= 1_000_000 {
            return String(format: "%.1fM", Double(num) / 1_000_000.0)
        } else if num >= 1_000 {
            return String(format: "%.1fK", Double(num) / 1_000.0)
        }
        return "\(num)"
    }
}

// MARK: - Preview

#if DEBUG
struct EnhancedMessageView_Previews: PreviewProvider {
    static var previews: some View {
        VStack(spacing: 12) {
            // User message
            EnhancedMessageView(message: EnhancedClaudeMessage(
                role: .user,
                content: "Fix the stop hook issue",
                timestamp: Date(),
                workingDirectory: "~/projects/OllamaUI"
            ))

            // Assistant message with metadata
            EnhancedMessageView(message: EnhancedClaudeMessage(
                role: .assistant,
                content: "I'll help you investigate why the stop hook isn't sending messages to your app.",
                timestamp: Date(),
                model: "claude-sonnet-4-5-20250929",
                requestId: "req_011CXfGCqz6vCRhBuMsugQMK",
                tokenUsage: TokenUsage(
                    inputTokens: 42910,
                    outputTokens: 1,
                    cacheReadTokens: 42910,
                    cacheCreationTokens: 891
                ),
                toolCalls: [
                    ToolCallSummary(toolName: "Read", input: "~/.claude/settings.json"),
                    ToolCallSummary(toolName: "Grep", input: "api/claude/context")
                ]
            ))

            // Session summary
            SessionSummaryView(summary: SessionSummary(
                totalMessages: 42,
                userMessages: 21,
                assistantMessages: 21,
                toolCalls: 15,
                totalTokens: 2_100_000,
                cachedTokens: 1_800_000,
                duration: 5040  // 1h 24m
            ))
        }
        .padding()
        .frame(width: 600)
    }
}
#endif
