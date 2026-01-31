//
//  GroupedMessageView.swift
//  Ollama UI
//
//  Consolidated view for grouped messages (combines multiple assistant messages into one)
//

import SwiftUI

/// Consolidated view that renders multiple consecutive messages as one unified bubble
struct GroupedMessageView: View {
    let group: MessageGroup
    var onFileSelect: ((String) -> Void)?
    var onFileOpen: ((String) -> Void)?

    @State private var isHovering = false
    @State private var showThinking = false
    @Environment(\.colorScheme) private var colorScheme

    private var avatarColor: Color {
        group.role == .user ? .blue : .purple
    }

    private var accentColor: Color {
        group.role == .assistant
            ? Color(red: 0.78, green: 0.63, blue: 1.0)
            : Color(red: 0.45, green: 0.72, blue: 1.0)
    }

    private var metadataColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.55) : Color.black.opacity(0.45)
    }

    private var identityIcon: String {
        group.role == .user ? "person" : "sparkles"
    }

    /// Consolidate all interleaved segments from all messages in this group
    private var consolidatedSegments: [InterleavedSegment] {
        var segments: [InterleavedSegment] = []
        for message in group.messages {
            segments.append(contentsOf: message.interleavedSegments)
        }
        return segments
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            avatar

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    identityBadge

                    if let thinking = group.combinedThinking, !thinking.isEmpty {
                        ManusCapsuleLabel(
                            text: "Reasoning",
                            icon: "brain.head.profile",
                            tint: Color.green.opacity(0.7)
                        )
                    }

                    if !group.allToolCalls.isEmpty {
                        ManusCapsuleLabel(
                            text: "\(group.allToolCalls.count) tool\(group.allToolCalls.count == 1 ? "" : "s")",
                            icon: "wrench.and.screwdriver.fill",
                            tint: Color.blue.opacity(0.6)
                        )
                    }
                }

                if let thinking = group.combinedThinking, !thinking.isEmpty {
                    ManusThinkingDisclosure(text: thinking, isExpanded: $showThinking)
                }

                InterleavedMessageContent(
                    segments: consolidatedSegments,
                    onFileSelect: onFileSelect,
                    onFileOpen: onFileOpen
                )

                HStack(spacing: 14) {
                    Label {
                        Text(group.lastTimestamp, style: .time)
                    } icon: {
                        Image(systemName: "clock")
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(metadataColor)

                    if let lastMessage = group.messages.last,
                       let tokens = lastMessage.tokensOut {
                        Label("\(tokens) out", systemImage: "arrow.up.to.line.compact")
                            .font(.system(size: 11))
                            .foregroundStyle(metadataColor)
                    }
                }
            }
            .padding(18)
            .manusCardStyle(group.role == .assistant ? .assistant : .user)
            .scaleEffect(isHovering ? 1.01 : 1.0)
            .animation(.easeInOut(duration: 0.15), value: isHovering)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
    }

    private var avatar: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [avatarColor.opacity(0.8), avatarColor.opacity(0.5)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 40, height: 40)
                .shadow(color: avatarColor.opacity(0.35), radius: 6, x: 0, y: 4)

            Image(systemName: group.role == .user ? "person.fill" : "sparkles")
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(.white)
        }
    }

    private var identityBadge: some View {
        HStack(spacing: 6) {
            Image(systemName: identityIcon)
                .font(.system(size: 12, weight: .semibold))
            Text(group.role == .user ? "You" : "Assistant")
                .font(.system(size: 12, weight: .semibold))
        }
        .foregroundColor(accentColor)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            Capsule(style: .continuous)
                .fill(accentColor.opacity(0.12))
        )
    }
}

#Preview("Grouped Assistant Messages") {
    GroupedMessageView(
        group: MessageGroup(
            role: .assistant,
            messages: [
                Message(
                    id: UUID(),
                    role: .assistant,
                    content: "",
                    thinking: "Let me create the project structure...",
                    timestamp: Date(),
                    tokensIn: nil,
                    tokensOut: nil,
                    latencyMs: nil,
                    isStreaming: false,
                    parentId: nil,
                    images: nil,
                    toolCalls: [
                        ToolCallRecord(
                            tool: "mkdir",
                            arguments: ["path": AnyCodableValue("src")],
                            result: ToolResultRecord(success: true, output: "Created", error: nil, executionTime: 0.01)
                        )
                    ]
                ),
                Message(
                    id: UUID(),
                    role: .assistant,
                    content: "",
                    thinking: nil,
                    timestamp: Date(),
                    tokensIn: nil,
                    tokensOut: nil,
                    latencyMs: nil,
                    isStreaming: false,
                    parentId: nil,
                    images: nil,
                    toolCalls: [
                        ToolCallRecord(
                            tool: "write_file",
                            arguments: ["path": AnyCodableValue("src/index.js"), "content": AnyCodableValue("console.log('Hello');")],
                            result: ToolResultRecord(success: true, output: "Created", error: nil, executionTime: 0.02)
                        )
                    ]
                ),
                Message(
                    id: UUID(),
                    role: .assistant,
                    content: "I've created the project structure with the source directory and main file.",
                    thinking: nil,
                    timestamp: Date(),
                    tokensIn: 100,
                    tokensOut: 50,
                    latencyMs: 200,
                    isStreaming: false,
                    parentId: nil,
                    images: nil,
                    toolCalls: nil
                )
            ]
        ),
        onFileSelect: { path in print("Selected: \(path)") }
    )
    .frame(width: 500)
    .padding()
}
