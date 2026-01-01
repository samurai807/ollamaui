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
    @State private var selectedTab: WorkspaceTab = .files
    @State private var fileContent: String = ""
    @State private var isLoadingFile = false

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
                case .files:
                    FileContentView(
                        content: fileContent,
                        filePath: selectedFilePath
                    )
                case .browser:
                    BrowserPreviewView(agentManager: agentManager, chatManager: chatManager)
                case .console:
                    AgentConsoleView(agentManager: agentManager)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(NSColor.windowBackgroundColor))
        .onChange(of: selectedFilePath) { _, newPath in
            if let path = newPath {
                loadFileContent(path: path)
                selectedTab = .files // Auto-switch to files tab
            }
        }
    }

    private var header: some View {
        HStack {
            Label("Agent's Workspace", systemImage: "desktopcomputer")
                .font(.system(size: 13, weight: .semibold))

            Spacer()

            // Open in Finder button
            if agentManager.workspaceInfo != nil {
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

    private func loadFileContent(path: String) {
        guard let workspaceInfo = agentManager.workspaceInfo else {
            fileContent = "Workspace not available"
            return
        }

        isLoadingFile = true
        let fullPath = (workspaceInfo.hostPath as NSString).appendingPathComponent(path)

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let content = try String(contentsOfFile: fullPath, encoding: .utf8)
                DispatchQueue.main.async {
                    self.fileContent = content
                    self.isLoadingFile = false
                }
            } catch {
                DispatchQueue.main.async {
                    self.fileContent = "Error loading file: \(error.localizedDescription)"
                    self.isLoadingFile = false
                }
            }
        }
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
