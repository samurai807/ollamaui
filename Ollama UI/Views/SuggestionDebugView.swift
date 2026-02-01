//
//  SuggestionDebugView.swift
//  Ollama UI
//
//  Debug view to preview all context sent to LLM for AI suggestions.
//

import SwiftUI

struct SuggestionDebugView: View {
    let debugContext: SuggestionDebugContext
    @Environment(\.dismiss) var dismiss

    var body: some View {
        VStack(spacing: 0) {
            // Header
            header

            Divider()

            // Content
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Settings Section
                    settingsSection

                    Divider()

                    // Persona Section
                    personaSection

                    Divider()

                    // User Prompt Section
                    userPromptSection

                    Divider()

                    // Messages Summary Section
                    messagesSummarySection

                    Divider()

                    // Session Info Section
                    sessionInfoSection
                }
                .padding(20)
            }
        }
        .frame(minWidth: 600, idealWidth: 700, maxWidth: 900,
               minHeight: 500, idealHeight: 600, maxHeight: 800)
        .background(Color(NSColor.windowBackgroundColor))
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [.orange.opacity(0.2), .orange.opacity(0.1)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 36, height: 36)

                    Image(systemName: "ant")
                        .font(.system(size: 16))
                        .foregroundColor(.orange)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Debug: LLM Context Preview")
                        .font(.system(size: 16, weight: .semibold))

                    Text("View all data sent to generate suggestions")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            Button("Done") {
                dismiss()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(20)
        .background(Color(NSColor.windowBackgroundColor))
    }

    // MARK: - Settings Section

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(icon: "gearshape", title: "Model Settings", color: .blue)

            HStack(spacing: 20) {
                settingPill(label: "Model", value: debugContext.model)
                settingPill(label: "Temperature", value: String(format: "%.1f", debugContext.temperature))
                settingPill(label: "Max Tokens", value: "\(debugContext.maxTokens)")
            }

            // Request size metrics
            HStack(spacing: 20) {
                settingPill(label: "Est. Tokens", value: "~\(debugContext.estimatedTokens)")
                settingPill(label: "Request Size", value: debugContext.formattedBytes)
                settingPill(label: "Total Chars", value: "\(debugContext.totalCharacters)")
            }
        }
    }

    private func settingPill(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.secondary)
            Text(value)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundColor(.primary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(NSColor.controlBackgroundColor))
        .cornerRadius(6)
    }

    // MARK: - Persona Section

    private var personaSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(icon: "person.fill", title: "Persona: \(debugContext.personaName)", color: .purple)

            Text("System Prompt")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.secondary)

            ScrollView {
                Text(debugContext.systemPrompt)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 150)
            .padding(10)
            .background(Color(NSColor.textBackgroundColor))
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
            )

            // Character count
            Text("\(debugContext.systemPrompt.count) characters")
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }
    }

    // MARK: - User Prompt Section

    private var userPromptSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(icon: "text.bubble", title: "Constructed User Prompt", color: .green)

            ScrollView {
                Text(debugContext.userPrompt)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 200)
            .padding(10)
            .background(Color(NSColor.textBackgroundColor))
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
            )

            // Character count and truncation info
            HStack {
                Text("\(debugContext.userPrompt.count) characters")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)

                if debugContext.lastResponseTruncated {
                    Text("(last response truncated to 1500 chars)")
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                }
            }
        }
    }

    // MARK: - Messages Summary Section

    private var messagesSummarySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(icon: "bubble.left.and.bubble.right", title: "Messages Context", color: .cyan)

            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Total Messages")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)
                    Text("\(debugContext.messageCount)")
                        .font(.system(size: 14, weight: .semibold))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Included in Context")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)
                    Text("\(debugContext.truncatedMessagePreviews.count) (last 5)")
                        .font(.system(size: 14, weight: .semibold))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(NSColor.controlBackgroundColor))
            .cornerRadius(6)

            // Message previews
            if !debugContext.truncatedMessagePreviews.isEmpty {
                Text("Recent Messages Preview")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(debugContext.truncatedMessagePreviews.enumerated()), id: \.offset) { index, msg in
                        HStack(alignment: .top, spacing: 8) {
                            Text(msg.role)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(msg.role == "User" ? .blue : .green)
                                .frame(width: 50, alignment: .leading)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(msg.preview)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(.primary)
                                    .lineLimit(2)

                                if msg.charCount > 100 {
                                    Text("(\(msg.charCount) chars, truncated to 500 in prompt)")
                                        .font(.system(size: 9))
                                        .foregroundColor(.orange)
                                }
                            }
                        }
                        .padding(8)
                        .background(Color(NSColor.controlBackgroundColor).opacity(0.5))
                        .cornerRadius(4)
                    }
                }
            }
        }
    }

    // MARK: - Session Info Section

    private var sessionInfoSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(icon: "info.circle", title: "Session Info", color: .gray)

            VStack(alignment: .leading, spacing: 8) {
                infoRow(label: "Session ID", value: debugContext.sessionId)

                if let cwd = debugContext.cwd {
                    infoRow(label: "Working Directory", value: cwd)
                }
            }
            .padding(12)
            .background(Color(NSColor.controlBackgroundColor))
            .cornerRadius(8)
        }
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.secondary)
                .frame(width: 120, alignment: .leading)

            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.primary)
                .textSelection(.enabled)

            Spacer()
        }
    }

    // MARK: - Helpers

    private func sectionHeader(icon: String, title: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundColor(color)

            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.primary)
        }
    }
}
