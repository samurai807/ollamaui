//
//  ToolCallOverlayPanel.swift
//  Ollama UI
//
//  Floating draggable panel showing agent tool calls as compact pills
//

import SwiftUI

/// Floating, draggable overlay panel displaying tool call history
struct ToolCallOverlayPanel: View {
    @ObservedObject var agentManager: AgentManager

    @State private var isDragging: Bool = false
    @State private var dragOffset: CGSize = .zero
    @State private var localPosition: CGPoint
    @State private var isVisible: Bool = true
    @Environment(\.colorScheme) private var colorScheme
    @State private var parentSize: CGSize = .zero

    // Panel dimensions
    private let panelWidth: CGFloat = 320
    private let collapsedHeight: CGFloat = 44
    private let expandedMaxHeight: CGFloat = 400

    init(agentManager: AgentManager) {
        self.agentManager = agentManager
        _localPosition = State(initialValue: agentManager.overlayPanelPosition)
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if isVisible {
                    panelContent
                        .frame(width: panelWidth)
                        .background(
                            ZStack {
                                // Backdrop blur effect
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(.ultraThinMaterial)

                                // Semi-transparent background color
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(overlayBackgroundColor)
                            }
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(borderColor, lineWidth: 0.5)
                        )
                        .shadow(color: shadowColor, radius: shadowRadius, x: 0, y: shadowOffset)
                        .position(
                            x: clamp(localPosition.x + dragOffset.width, minValue: panelWidth / 2, maxValue: parentSize.width - panelWidth / 2),
                            y: clamp(localPosition.y + dragOffset.height, minValue: collapsedHeight / 2, maxValue: parentSize.height - collapsedHeight / 2)
                        )
                        .gesture(dragGesture)
                        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: agentManager.overlayPanelCollapsed)
                        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: localPosition)
                        .onAppear {
                            parentSize = geometry.size
                        }
                        .onChange(of: geometry.size) { _, newSize in
                            parentSize = newSize
                        }
                }
            }
        }
        .onChange(of: localPosition) { _, newPosition in
            agentManager.overlayPanelPosition = newPosition
        }
        .onChange(of: agentManager.overlayPanelPosition) { _, newPosition in
            localPosition = newPosition
        }
    }

    // MARK: - Panel Content

    @ViewBuilder
    private var panelContent: some View {
        VStack(spacing: 0) {
            // Header with drag handle and controls
            headerView

            if !agentManager.overlayPanelCollapsed {
                Divider()
                    .background(dividerColor)

                // Tool call pills list
                toolCallsList
            }
        }
    }

    // MARK: - Header

    private var headerView: some View {
        HStack(spacing: 8) {
            // Drag handle indicator
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.secondary)
                .frame(width: 16)

            // Title
            Text("Tool Calls")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.primary)

            Spacer()

            // Count badge
            if !agentManager.toolCallHistory.isEmpty {
                Text("\(agentManager.toolCallHistory.count)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill(countBadgeColor)
                    )
                    .transition(.scale.combined(with: .opacity))
            }

            // Collapse/Expand toggle
            Button(action: {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                    agentManager.overlayPanelCollapsed.toggle()
                }
            }) {
                Image(systemName: agentManager.overlayPanelCollapsed ? "chevron.down" : "chevron.up")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)

            // Close button
            Button(action: {
                withAnimation(.easeOut(duration: 0.2)) {
                    isVisible = false
                }
            }) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.secondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help("Hide panel")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    // MARK: - Tool Calls List

    private var toolCallsList: some View {
        ZStack {
            if agentManager.toolCallHistory.isEmpty {
                emptyStateView
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(Array(agentManager.toolCallHistory.enumerated()), id: \.element.id) { index, record in
                            ToolActionPill(
                                record: record,
                                onSelect: {
                                    // Handle file selection
                                    if let filePath = record.filePath {
                                        agentManager.selectedFilePath = filePath
                                    }
                                },
                                onOpen: {
                                    // Handle open in Finder
                                    if let filePath = record.filePath,
                                       let hostPath = agentManager.workspaceInfo?.hostPath {
                                        let fullPath = "\(hostPath)/\(filePath)"
                                        let url = URL(fileURLWithPath: fullPath)
                                        NSWorkspace.shared.activateFileViewerSelecting([url])
                                    }
                                }
                            )
                            .padding(.horizontal, 10)
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .move(edge: .top)),
                                removal: .opacity
                            ))
                        }
                    }
                    .padding(.vertical, 10)
                }
                .frame(maxHeight: expandedMaxHeight)
            }
        }
    }

    // MARK: - Empty State

    private var emptyStateView: some View {
        VStack(spacing: 8) {
            Image(systemName: "list.bullet.rectangle")
                .font(.system(size: 24))
                .foregroundColor(.secondary.opacity(0.5))

            Text("No tool calls yet")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    // MARK: - Drag Gesture

    private var dragGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                isDragging = true
                dragOffset = value.translation
            }
            .onEnded { value in
                isDragging = false

                // Update position with proper clamping
                var newPosition = CGPoint(
                    x: localPosition.x + value.translation.width,
                    y: localPosition.y + value.translation.height
                )

                // Clamp to parent bounds
                newPosition.x = clamp(newPosition.x, minValue: panelWidth / 2, maxValue: max(parentSize.width - panelWidth / 2, panelWidth / 2))
                newPosition.y = clamp(newPosition.y, minValue: collapsedHeight / 2, maxValue: max(parentSize.height - collapsedHeight / 2, collapsedHeight / 2))

                localPosition = newPosition
                agentManager.overlayPanelPosition = newPosition
                dragOffset = .zero
            }
    }

    // MARK: - Helper Functions

    private func clamp(_ value: CGFloat, minValue: CGFloat, maxValue: CGFloat) -> CGFloat {
        return Swift.min(Swift.max(value, minValue), maxValue)
    }

    // MARK: - Colors

    private var overlayBackgroundColor: Color {
        colorScheme == .dark
            ? Color.black.opacity(0.6)
            : Color.white.opacity(0.7)
    }

    private var borderColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.1)
            : Color.black.opacity(0.05)
    }

    private var dividerColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.1)
            : Color.black.opacity(0.05)
    }

    private var shadowColor: Color {
        colorScheme == .dark
            ? Color.black.opacity(0.5)
            : Color.black.opacity(0.15)
    }

    private var shadowRadius: CGFloat {
        colorScheme == .dark ? 30 : 20
    }

    private var shadowOffset: CGFloat {
        colorScheme == .dark ? 15 : 10
    }

    private var countBadgeColor: Color {
        agentManager.toolCallHistory.allSatisfy { $0.result?.success == true }
            ? Color.green
            : agentManager.toolCallHistory.contains(where: { $0.result?.success == false })
                ? Color.red
                : Color.orange
    }
}

// MARK: - Preview

#Preview("Tool Call Overlay Panel") {
    ZStack(alignment: .topLeading) {
        // Background simulating browser content
        Color(nsColor: .controlBackgroundColor)

        ToolCallOverlayPanel(agentManager: {
            let manager = AgentManager()
            // Add sample tool calls
            manager.toolCallHistory = [
                ToolCallRecord(
                    tool: "mkdir",
                    arguments: ["path": AnyCodableValue("tic_tac_toe/plan")],
                    result: ToolResultRecord(success: true, output: "Created", error: nil, executionTime: 0.01)
                ),
                ToolCallRecord(
                    tool: "write_file",
                    arguments: [
                        "path": AnyCodableValue("index.html"),
                        "content": AnyCodableValue("<!DOCTYPE html>...")
                    ],
                    result: ToolResultRecord(success: true, output: "Created", error: nil, executionTime: 0.015)
                ),
                ToolCallRecord(
                    tool: "run_python",
                    arguments: [
                        "code": AnyCodableValue("ls -lh /home/ubuntu/..."),
                        "label": AnyCodableValue("list_files")
                    ],
                    result: ToolResultRecord(success: true, output: "Listed", error: nil, executionTime: 0.35)
                ),
                ToolCallRecord(
                    tool: "load_url",
                    arguments: ["url": AnyCodableValue("https://example.com/api/data")],
                    result: ToolResultRecord(success: true, output: "Fetched", error: nil, executionTime: 1.2)
                ),
            ]
            return manager
        }())
        .padding(16)
    }
    .frame(width: 800, height: 600)
}

#Preview("Tool Call Overlay Panel - Empty") {
    ZStack(alignment: .topLeading) {
        Color(nsColor: .controlBackgroundColor)

        ToolCallOverlayPanel(agentManager: AgentManager())
            .padding(16)
    }
    .frame(width: 800, height: 600)
}
