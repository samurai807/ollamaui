//
//  TerminalContentView.swift
//  Ollama UI
//
//  Created by Claude on 1/30/26.
//

import SwiftUI

struct TerminalContentView: View {
    let content: TerminalContent
    @State private var isExpanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            header

            // Content
            if isExpanded {
                contentBody
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
        )
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "terminal")
                .font(.system(size: 12))
                .foregroundColor(.green)

            VStack(alignment: .leading, spacing: 2) {
                Text(content.windowTitle)
                    .font(.system(size: 12, weight: .semibold))

                HStack(spacing: 6) {
                    Text(content.shellType)
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)

                    if let cwd = content.cwd {
                        Text("·")
                            .foregroundColor(.secondary)
                            .font(.system(size: 9))

                        Text(cwd)
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer()

            // Timestamp
            Text(content.timestamp, style: .relative)
                .font(.system(size: 9))
                .foregroundColor(.secondary)
                .padding(.trailing, 4)

            // Expand/collapse button
            Button(action: { isExpanded.toggle() }) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.primary.opacity(0.03))
        )
        .onTapGesture {
            isExpanded.toggle()
        }
    }

    private var contentBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Buffer content
            ScrollView {
                Text(content.bufferContent)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(maxHeight: 300)

            // Actions
            HStack(spacing: 8) {
                Button(action: copyBuffer) {
                    Label("Copy Buffer", systemImage: "doc.on.doc")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Text("\(content.bufferContent.count) characters")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
    }

    private func copyBuffer() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(content.bufferContent, forType: .string)
    }
}

// MARK: - Terminal Content Card (Compact Version)

struct TerminalContentCard: View {
    let content: TerminalContent
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                Image(systemName: "terminal.fill")
                    .font(.system(size: 14))
                    .foregroundColor(.green)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 3) {
                    Text(content.windowTitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.primary)

                    Text(previewText)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.primary.opacity(0.03))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.secondary.opacity(0.15), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var previewText: String {
        let lines = content.bufferContent.components(separatedBy: .newlines)
        let firstLine = lines.first(where: { !$0.isEmpty }) ?? "No content"
        return String(firstLine.prefix(50))
    }
}

// MARK: - Empty State

struct TerminalEmptyState: View {
    var hasPermission: Bool

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: hasPermission ? "terminal" : "lock.shield")
                .font(.system(size: 32))
                .foregroundColor(hasPermission ? .secondary : .orange.opacity(0.7))

            Text(hasPermission ? "No Terminal Detected" : "Accessibility Permission Required")
                .font(.system(size: 13, weight: .medium))

            Text(hasPermission
                 ? "Launch Terminal.app to see its content here"
                 : "Grant Accessibility permission to monitor native applications")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)

            if !hasPermission {
                Button("Open System Settings") {
                    AccessibilityPermissionManager.shared.openSystemSettings()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }
}

// MARK: - Preview

#Preview("Terminal Content") {
    TerminalContentView(
        content: TerminalContent(
            windowTitle: "master — zsh",
            shellType: "zsh",
            bufferContent: """
            $ git status
            On branch main
            Your branch is up to date with 'origin/main'.

            Changes not staged for commit:
            \tmodified:   ContentView.swift

            $ git diff
            diff --git a/ContentView.swift b/ContentView.swift
            index 1234567..abcdefg 100644
            --- a/ContentView.swift
            +++ b/ContentView.swift
            @@ -10,7 +10,7 @@
             -// Old code
             +// New code

            $ _
            """,
            cursorPosition: CursorPosition(row: 12, column: 3),
            cwd: "/Users/developer/projects",
            processId: 12345
        )
    )
    .padding()
    .frame(width: 500)
}

#Preview("Empty State - No Permission") {
    TerminalEmptyState(hasPermission: false)
        .frame(width: 400)
}

#Preview("Empty State - Has Permission") {
    TerminalEmptyState(hasPermission: true)
        .frame(width: 400)
}
