//
//  MessageView.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 9/8/25.
//

import SwiftUI

struct MessageView: View {
    let message: Message
    let isEditing: Bool
    @Binding var editingText: String
    let onEdit: () -> Void
    let onRegenerate: () -> Void
    let onCopy: () -> Void
    let onBranch: (() -> Void)?
    var onFileSelect: ((String) -> Void)? = nil

    @State private var isHovering = false
    @State private var showThinking = false
    @State private var appearAnimationDone = false

    private var avatarColor: Color {
        message.role == .user ? .blue : .purple
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            // Enhanced avatar with gradient background
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [avatarColor.opacity(0.8), avatarColor.opacity(0.5)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 36, height: 36)
                    .shadow(color: avatarColor.opacity(0.3), radius: 4, x: 0, y: 2)

                Image(systemName: message.role == .user ? "person.fill" : "sparkles")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.white)
            }
            .scaleEffect(appearAnimationDone ? 1.0 : 0.5)
            .opacity(appearAnimationDone ? 1.0 : 0)
            
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(message.role == .user ? "You" : "Assistant")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.secondary)
                    
                    if message.isStreaming {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 6, height: 6)
                            Text("Streaming...")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }
                    
                    Spacer()
                    
                    if isHovering && !message.isStreaming {
                        HStack(spacing: 6) {
                            MessageActionButton(icon: "doc.on.doc", help: "Copy", action: onCopy)

                            if message.role == .user {
                                MessageActionButton(icon: "pencil", help: "Edit", action: onEdit)
                            }

                            if message.role == .assistant {
                                MessageActionButton(icon: "arrow.clockwise", help: "Regenerate", action: onRegenerate)
                            }

                            if let onBranch = onBranch {
                                MessageActionButton(icon: "arrow.branch", help: "Branch", action: onBranch)
                            }
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    }
                }
                
                if isEditing {
                    TextEditor(text: $editingText)
                        .font(.system(size: 14))
                        .frame(minHeight: 50)
                        .padding(8)
                        .background(Color(NSColor.controlBackgroundColor))
                        .cornerRadius(8)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        // Show attached images if present
                        if let images = message.images, !images.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(Array(images.enumerated()), id: \.offset) { index, imageData in
                                        if let nsImage = NSImage(data: imageData) {
                                            Image(nsImage: nsImage)
                                                .resizable()
                                                .aspectRatio(contentMode: .fit)
                                                .frame(maxHeight: 200)
                                                .cornerRadius(8)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 8)
                                                        .stroke(Color.gray.opacity(0.3), lineWidth: 1)
                                                )
                                        }
                                    }
                                }
                            }
                            .padding(.bottom, 8)
                        }
                        
                        // Show thinking section if available (only for assistant)
                        if message.role == .assistant, let thinking = message.thinking, !thinking.isEmpty {
                            DisclosureGroup(
                                isExpanded: $showThinking,
                                content: {
                                    Text(thinking)
                                        .font(.system(size: 13))
                                        .foregroundColor(.secondary)
                                        .padding(12)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(Color.gray.opacity(0.1))
                                        .cornerRadius(8)
                                        .textSelection(.enabled)
                                },
                                label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "brain")
                                            .font(.system(size: 12))
                                        Text("Thinking Process")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundColor(.secondary)
                                    }
                                }
                            )
                        }
                        
                        // Main content
                        MarkdownView(markdown: message.content)

                        if let toolCalls = message.toolCalls, !toolCalls.isEmpty {
                            ToolCallResultsList(records: toolCalls, onFileSelect: onFileSelect)
                        }
                    }
                }
                
                if !message.isStreaming {
                    HStack(spacing: 12) {
                        Text(message.timestamp, style: .time)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        
                        if let tokensIn = message.tokensIn {
                            Text("\(tokensIn) tokens in")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        
                        if let tokensOut = message.tokensOut {
                            Text("\(tokensOut) tokens out")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        
                        if let latency = message.latencyMs {
                            Text("\(latency)ms")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(isHovering ? avatarColor.opacity(0.03) : Color.clear)
        )
        .animation(.easeInOut(duration: 0.15), value: isHovering)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
        .onAppear {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.7).delay(0.1)) {
                appearAnimationDone = true
            }
        }
    }
}

extension Message {
    var shouldHideFromTranscript: Bool {
        role == .user && content.hasPrefix("[Tool Results]")
    }
}

struct ToolCallResultsList: View {
    let records: [ToolCallRecord]
    var onFileSelect: ((String) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Tool Execution")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.secondary)

            ForEach(records) { record in
                EnhancedToolCard(record: record, onFileSelect: onFileSelect)
            }
        }
        .padding(12)
        .background(Color.gray.opacity(0.05))
        .cornerRadius(10)
    }
}

struct ToolCallResultCard: View {
    let record: ToolCallRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(record.tool)
                .font(.system(size: 13, weight: .semibold))

            if !record.arguments.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Arguments")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                    Text(record.formattedArguments)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(.secondary)
                }
            }

            if let result = record.result {
                Text("Status: \(result.success ? "Success" : "Failed")")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(result.success ? .green : .red)

                if let output = result.output, !output.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Output")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.secondary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(output)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(.primary)
                                .textSelection(.enabled)
                        }
                        .padding(6)
                        .background(Color.black.opacity(0.08))
                        .cornerRadius(6)
                    }
                }

                if let error = result.error, !result.success {
                    Text("Error: \(error)")
                        .font(.system(size: 12))
                        .foregroundColor(.red)
                }

                Text(String(format: "Execution time: %.2fs", result.executionTime))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            } else {
                Text("Status: Pending")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
        }
        .padding(12)
        .background(Color(NSColor.textBackgroundColor))
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.gray.opacity(0.2), lineWidth: 1)
        )
    }
}

// Message action button with hover effect
struct MessageActionButton: View {
    let icon: String
    let help: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundColor(isHovering ? .accentColor : .secondary)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(isHovering ? Color.accentColor.opacity(0.1) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .help(help)
        .scaleEffect(isHovering ? 1.1 : 1.0)
        .onHover { hovering in
            withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) {
                isHovering = hovering
            }
        }
    }
}

// Note: Using the enhanced MarkdownView from MarkdownView.swift
// which provides syntax highlighting, code blocks, and rich formatting
