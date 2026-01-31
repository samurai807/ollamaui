//
//  FileBrowserTab.swift
//  Ollama UI
//
//  Main container for the file browser, combining tree, search, breadcrumbs, and detail panel
//

import SwiftUI
import Combine

struct FileBrowserTab: View {
    @ObservedObject var agentManager: AgentManager
    @StateObject private var fileSystemState: FileSystemState
    @State private var selectedFilePath: String?

    // Split view configuration
    @State private var treeWidth: CGFloat = 250
    private let minTreeWidth: CGFloat = 180
    private let maxTreeWidth: CGFloat = 400

    init(agentManager: AgentManager) {
        self.agentManager = agentManager

        // Initialize FileSystemState with workspace path
        // When agent mode is active, show only the current session folder
        // Otherwise, show the full workspace
        let sessionPath = agentManager.workspaceInfo?.sessionPath
        let hostPath = agentManager.dockerManager.workspaceHostPath
        let isSessionActive = sessionPath != nil
        let workspacePath = sessionPath ?? hostPath ?? ""
        let rootName = isSessionActive ? "Session" : "Workspace"

        #if DEBUG
        print("[FileBrowserTab] init:")
        print("  - sessionPath: \(sessionPath ?? "nil")")
        print("  - hostPath: \(hostPath ?? "nil")")
        print("  - isSessionActive: \(isSessionActive)")
        print("  - workspacePath: \(workspacePath)")
        print("  - rootName: \(rootName)")
        #endif

        _fileSystemState = StateObject(wrappedValue: FileSystemState(workspacePath: workspacePath, rootDisplayName: rootName))
    }

    var body: some View {
        VStack(spacing: 0) {
            // Breadcrumb navigation
            BreadcrumbBar(
                components: fileSystemState.breadcrumbComponents,
                onNavigate: { path in
                    fileSystemState.navigateTo(path)
                }
            )

            Divider()

            // Search bar
            FileSearchBar(
                searchText: $fileSystemState.searchQuery,
                sortOrder: $fileSystemState.sortOrder,
                onRefresh: {
                    Task {
                        await fileSystemState.refresh()
                    }
                }
            )

            Divider()

            // Main content: Split view with tree and detail panel
            HSplitView {
                // Left: File tree
                // No need for currentSessionPath since we're viewing the session folder directly
                FileTreeView(
                    state: fileSystemState,
                    currentSessionPath: nil,
                    onFileSelect: { path in
                        selectedFilePath = path
                        agentManager.selectedFilePath = path
                    }
                )
                .frame(minWidth: minTreeWidth, maxWidth: maxTreeWidth)
                .frame(width: treeWidth)

                // Right: Detail panel
                FileDetailPanel(state: fileSystemState)
                    .frame(minWidth: 200)
            }

            // Error banner
            if let error = fileSystemState.error {
                errorBanner(error)
            }
        }
        .background(Color(NSColor.windowBackgroundColor))
        .task {
            // Load content on initial appearance using either active session or base workspace
            await loadInitialContentAsync()
        }
        .onChange(of: agentManager.workspaceInfo) { oldValue, newValue in
            // Reload when workspace info changes (session created/destroyed)
            let oldSessionPath = oldValue?.sessionPath
            let newSessionPath = newValue?.sessionPath
            #if DEBUG
            print("[FileBrowserTab] onChange workspaceInfo: oldSessionPath=\(oldSessionPath ?? "nil"), newSessionPath=\(newSessionPath ?? "nil")")
            #endif
            if oldSessionPath != newSessionPath {
                Task {
                    await loadInitialContentAsync()
                }
            }
        }
        .onReceive(agentManager.$workspaceInfo.debounce(for: .milliseconds(100), scheduler: DispatchQueue.main)) { newValue in
            // Additional observation to catch workspace changes that SwiftUI might miss
            let currentIsSession = fileSystemState.rootDisplayName.lowercased() == "session"
            let shouldBeSession = newValue?.sessionPath != nil
            #if DEBUG
            print("[FileBrowserTab] onReceive workspaceInfo: currentIsSession=\(currentIsSession), shouldBeSession=\(shouldBeSession)")
            #endif
            if currentIsSession != shouldBeSession {
                Task {
                    await loadInitialContentAsync()
                }
            }
        }
        .onChange(of: agentManager.selectedFilePath) { oldPath, newPath in
            // Sync from external selection (e.g., ToolActionPill click)
            // Navigate if the path changed and is different from current selection
            if let path = newPath, path != fileSystemState.selectedPath {
                fileSystemState.navigateTo(path)
            }
        }
    }

    /// Async version for use with .task modifier - ensures proper sequencing
    private func loadInitialContentAsync() async {
        // When agent mode is active, show only the current session folder
        // Otherwise, show the full workspace
        let sessionPath = agentManager.workspaceInfo?.sessionPath
        let hostPath = agentManager.dockerManager.workspaceHostPath
        let isSessionActive = sessionPath != nil
        let workspacePath = sessionPath ?? hostPath ?? ""
        let rootName = isSessionActive ? "Session" : "Workspace"

        #if DEBUG
        print("[FileBrowserTab] loadInitialContentAsync:")
        print("  - sessionPath: \(sessionPath ?? "nil")")
        print("  - hostPath: \(hostPath ?? "nil")")
        print("  - isSessionActive: \(isSessionActive)")
        print("  - using workspacePath: \(workspacePath)")
        print("  - rootName: \(rootName)")
        print("  - current fileSystemState.workspacePath: \(fileSystemState.workspacePath)")
        print("  - current fileSystemState.rootDisplayName: \(fileSystemState.rootDisplayName)")
        #endif

        guard !workspacePath.isEmpty else {
            #if DEBUG
            print("[FileBrowserTab] workspacePath is empty, returning early")
            #endif
            return
        }

        // Update the workspace path if it changed (handles case where path was empty at init)
        if fileSystemState.workspacePath != workspacePath || fileSystemState.rootDisplayName != rootName {
            #if DEBUG
            print("[FileBrowserTab] Updating workspace path from '\(fileSystemState.workspacePath)' to '\(workspacePath)'")
            #endif
            fileSystemState.updateWorkspacePath(workspacePath, rootDisplayName: rootName)
        }

        // Load the root directory
        await fileSystemState.loadRootDirectory()

        // IMPORTANT: Navigate to existing selection AFTER root is loaded
        // This handles the case where the file was selected before this view appeared
        // (onChange won't fire for values set before the view exists)
        if let existingPath = agentManager.selectedFilePath,
           existingPath != fileSystemState.selectedPath {
            fileSystemState.navigateTo(existingPath)
        }
    }

    private func loadInitialContent() {
        guard agentManager.workspaceInfo != nil else { return }

        Task {
            await loadInitialContentAsync()
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)

            Text(message)
                .font(.system(size: 11))
                .lineLimit(1)

            Spacer()

            Button {
                fileSystemState.error = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.1))
    }
}

// MARK: - Loading Overlay

struct FileBrowserLoadingOverlay: View {
    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .scaleEffect(0.8)

            Text("Loading workspace...")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(NSColor.windowBackgroundColor).opacity(0.9))
    }
}

// MARK: - Preview

#Preview("File Browser") {
    let agentManager = AgentManager()

    return FileBrowserTab(agentManager: agentManager)
        .frame(width: 700, height: 500)
}
