//
//  ConsoleWithBrowserView.swift
//  Ollama UI
//
//  Combined view showing browser and terminal in a 50/50 resizable split
//  Used when Console tab is selected in the Agent Workspace
//

import SwiftUI

/// Combined view with browser (top) and terminal (bottom) in a vertical split
struct ConsoleWithBrowserView: View {
    @ObservedObject var agentManager: AgentManager
    @State private var topHeight: CGFloat = 0
    @State private var isDragging: Bool = false
    @State private var terminalRestartTrigger = UUID()
    @State private var currentDirectory: String = ""

    // Minimum heights for each section
    private let minTopHeight: CGFloat = 100
    private let minBottomHeight: CGFloat = 100
    private let dividerHeight: CGFloat = 8

    var body: some View {
        GeometryReader { geometry in
            let totalHeight = geometry.size.height
            let initialTopHeight = (totalHeight - dividerHeight) / 2

            VStack(spacing: 0) {
                // Top: Browser
                browserSection
                    .frame(height: topHeight > 0 ? topHeight : initialTopHeight)
                    .frame(maxWidth: .infinity)

                // Draggable divider
                divider(totalHeight: totalHeight)

                // Bottom: Terminal
                terminalSection
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .onAppear {
                if topHeight == 0 {
                    topHeight = initialTopHeight
                }
            }
        }
    }

    // MARK: - Browser Section

    private var browserSection: some View {
        VStack(spacing: 0) {
            // Browser header
            HStack {
                Image(systemName: "globe")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                Text("Browser")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(NSColor.windowBackgroundColor))

            Divider()

            // Browser content
            MinimalBrowserView(agentManager: agentManager)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Terminal Section

    private var terminalSection: some View {
        VStack(spacing: 0) {
            // Terminal header
            HStack {
                Image(systemName: "terminal")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                Text("Terminal")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)

                // Show current directory if available
                if !currentDirectory.isEmpty {
                    Text(abbreviatePath(currentDirectory))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.secondary.opacity(0.7))
                        .lineLimit(1)
                }

                Spacer()

                // Restart terminal button
                Button(action: {
                    terminalRestartTrigger = UUID()
                }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10))
                }
                .buttonStyle(.borderless)
                .help("Restart terminal")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(NSColor.windowBackgroundColor))

            Divider()

            // SwiftTerm terminal (full PTY emulation)
            SwiftTermView(
                agentManager: agentManager,
                initialDirectory: agentManager.workspaceInfo?.hostPath,
                configuration: .default,
                onDirectoryChange: { dir in
                    currentDirectory = dir
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(terminalRestartTrigger)
        }
    }

    // MARK: - Helper Methods

    private func abbreviatePath(_ path: String) -> String {
        var display = path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if display.hasPrefix(home) {
            display = "~" + display.dropFirst(home.count)
        }
        if display.count > 40 {
            display = "..." + String(display.suffix(37))
        }
        return display
    }

    // MARK: - Divider

    private func divider(totalHeight: CGFloat) -> some View {
        Rectangle()
            .fill(isDragging ? Color.accentColor.opacity(0.5) : Color(NSColor.separatorColor))
            .frame(height: dividerHeight)
            .overlay(
                // Drag handle indicator
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.secondary.opacity(0.5))
                    .frame(width: 36, height: 4)
            )
            .contentShape(Rectangle())
            .cursor(.resizeUpDown)
            .gesture(
                DragGesture()
                    .onChanged { value in
                        isDragging = true
                        let newTopHeight = topHeight + value.translation.height

                        // Clamp to min/max bounds
                        let maxTopHeight = totalHeight - minBottomHeight - dividerHeight
                        topHeight = max(minTopHeight, min(maxTopHeight, newTopHeight))
                    }
                    .onEnded { _ in
                        isDragging = false
                    }
            )
    }
}

// MARK: - Cursor Extension

extension View {
    func cursor(_ cursor: NSCursor) -> some View {
        self.onHover { hovering in
            if hovering {
                cursor.push()
            } else {
                NSCursor.pop()
            }
        }
    }
}

// MARK: - Preview

#Preview {
    ConsoleWithBrowserView(agentManager: AgentManager())
        .frame(width: 450, height: 600)
}
