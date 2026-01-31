//
//  WorkspaceFileViewer.swift
//  Ollama UI
//
//  Main workspace panel with tabs for Files, Browser, and Console (Manus-style)
//

import SwiftUI

struct WorkspaceFileViewer: View {
    @ObservedObject var agentManager: AgentManager
    @ObservedObject var chatManager: ChatManager
    @Binding var selectedFilePath: String?
    @State private var selectedTab: WorkspaceTab = .timeline

    var body: some View {
        VStack(spacing: 0) {
            // Header
            header

            Divider()

            // Activity status bar
            AgentActivityBar(agentManager: agentManager)

            Divider()

            // Tab bar
            WorkspaceTabBar(selectedTab: $selectedTab)

            Divider()

            // Content based on selected tab
            Group {
                switch selectedTab {
                case .timeline:
                    SessionTimelineView(
                        sessionManager: agentManager.sessionManager,
                        agentManager: agentManager
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .files:
                    FileBrowserTab(agentManager: agentManager)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .browser:
                    browserContentWithToolCalls
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .console:
                    // Combined browser + terminal view (50/50 split)
                    ConsoleWithBrowserView(agentManager: agentManager)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped() // Prevent content from overflowing
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(NSColor.windowBackgroundColor))
        .onChange(of: selectedFilePath) { _, newPath in
            if newPath != nil {
                selectedTab = .files // Auto-switch to files tab
                agentManager.selectedFilePath = newPath
            }
        }
        .onChange(of: agentManager.toolCallHistory.count) { oldCount, newCount in
            // Auto-switch to browser tab when a browser tool is invoked
            if newCount > oldCount, let lastTool = agentManager.toolCallHistory.last {
                if ToolManager.isBrowserTool(lastTool.tool) {
                    selectedTab = .browser
                }
            }
        }
    }

    // MARK: - Browser Content with Tool Calls

    private var browserContentWithToolCalls: some View {
        VStack(spacing: 0) {
            // Browser view
            MinimalBrowserView(agentManager: agentManager)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Tool calls section (below browser, not overlay)
            ToolCallsSection(agentManager: agentManager)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            Label("Agent's Workspace", systemImage: "desktopcomputer")
                .font(.system(size: 13, weight: .semibold))

            Spacer()

            if agentManager.workspaceInfo != nil {
                Button(action: agentManager.openSessionManifest) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 12))
                }
                .buttonStyle(.borderless)
                .help("Open session manifest")

                Button(action: agentManager.openWorkspaceFolder) {
                    Image(systemName: "folder")
                        .font(.system(size: 12))
                }
                .buttonStyle(.borderless)
                .help("Open workspace in Finder")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

}

// MARK: - Helper to load workspace file

extension AgentManager {
    func loadWorkspaceFile(relativePath: String) -> String? {
        guard let workspaceInfo = workspaceInfo else { return nil }
        let fullPath = (workspaceInfo.hostPath as NSString).appendingPathComponent(relativePath)
        return try? String(contentsOfFile: fullPath, encoding: .utf8)
    }

    func setActivity(tool: String, action: String, target: String? = nil) {
        currentActivity = AgentActivity(tool: tool, action: action, target: target)
    }

    func clearActivity() {
        currentActivity = nil
    }
}

#Preview {
    WorkspaceFileViewer(
        agentManager: AgentManager(),
        chatManager: ChatManager(),
        selectedFilePath: .constant("plan/todo.md")
    )
    .frame(width: 450, height: 500)
}
