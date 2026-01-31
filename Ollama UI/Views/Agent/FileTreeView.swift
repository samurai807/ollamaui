//
//  FileTreeView.swift
//  Ollama UI
//
//  Recursive tree view displaying files and directories
//

import SwiftUI

struct FileTreeView: View {
    @ObservedObject var state: FileSystemState
    var currentSessionPath: String?
    var onFileSelect: ((String) -> Void)?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let _ = state.rootNode?.children {
                        ForEach(state.filteredChildren) { node in
                            FileTreeNode(
                                node: node,
                                depth: 0,
                                isSelected: state.selectedPath == node.relativePath,
                                currentSessionPath: currentSessionPath,
                                workspacePath: state.workspacePath,
                                onToggle: { node in
                                    await state.toggleNode(node)
                                },
                                onSelect: { node in
                                    if !node.isDirectory {
                                        state.selectedPath = node.relativePath
                                        state.loadFileContent(at: node.relativePath)
                                        onFileSelect?(node.relativePath)
                                    }
                                },
                                onDelete: { path in
                                    try? state.deleteItem(at: path)
                                },
                                onFileSelect: onFileSelect
                            )
                        }
                    }

                    if state.filteredChildren.isEmpty && !state.isLoading {
                        emptyState
                    }
                }
                .padding(.vertical, 4)
            }
            .background(Color(NSColor.controlBackgroundColor))
            .onAppear {
                scrollToSelection(proxy, path: state.selectedPath)
            }
            .onChange(of: state.selectedPath) { _, newPath in
                scrollToSelection(proxy, path: newPath)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: state.searchQuery.isEmpty ? "folder" : "magnifyingglass")
                .font(.system(size: 24))
                .foregroundColor(.secondary.opacity(0.5))

            Text(state.searchQuery.isEmpty ? "Empty directory" : "No results found")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }

    private func scrollToSelection(_ proxy: ScrollViewProxy, path: String?) {
        guard let path = path else { return }
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.25)) {
                proxy.scrollTo(path, anchor: .center)
            }
        }
    }
}

// MARK: - Recursive Tree Node

struct FileTreeNode: View {
    let node: FileSystemNode
    let depth: Int
    let isSelected: Bool
    let currentSessionPath: String?
    let workspacePath: String
    let onToggle: (FileSystemNode) async -> Void
    let onSelect: (FileSystemNode) -> Void
    let onDelete: (String) -> Void
    let onFileSelect: ((String) -> Void)?

    /// Check if this node is the current session folder
    private var isCurrentSession: Bool {
        guard let sessionPath = currentSessionPath, node.isDirectory else { return false }
        return node.relativePath == sessionPath
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FileTreeRow(
                node: node,
                depth: depth,
                isSelected: isSelected,
                isCurrentSession: isCurrentSession,
                onToggle: {
                    Task {
                        await onToggle(node)
                    }
                },
                onSelect: {
                    onSelect(node)
                }
            )
            .contextMenu {
                FileContextMenu(
                    node: node,
                    workspacePath: workspacePath,
                    onRefresh: onToggle,
                    onDelete: onDelete
                )
            }

            // Render children if expanded
            if node.isExpanded, let children = node.children {
                ForEach(children) { child in
                    FileTreeNode(
                        node: child,
                        depth: depth + 1,
                        isSelected: false,
                        currentSessionPath: currentSessionPath,
                        workspacePath: workspacePath,
                        onToggle: onToggle,
                        onSelect: onSelect,
                        onDelete: onDelete,
                        onFileSelect: onFileSelect
                    )
                }
            }
        }
        .id(node.relativePath)
    }
}

// MARK: - Context Menu

struct FileContextMenu: View {
    let node: FileSystemNode
    let workspacePath: String
    let onRefresh: (FileSystemNode) async -> Void
    let onDelete: (String) -> Void
    @State private var showDeleteConfirmation = false

    var body: some View {
        Group {
            if !node.isDirectory {
                Button {
                    openInDefaultApp()
                } label: {
                    Label("Open in Default App", systemImage: "arrow.up.forward.app")
                }
            }

            Button {
                copyPath()
            } label: {
                Label("Copy Path", systemImage: "doc.on.doc")
            }

            Divider()

            Button {
                revealInFinder()
            } label: {
                Label("Reveal in Finder", systemImage: "folder")
            }

            if node.isDirectory {
                Button {
                    Task {
                        await onRefresh(node)
                    }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }

            Divider()

            Button(role: .destructive) {
                showDeleteConfirmation = true
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .alert("Delete \(node.isDirectory ? "Directory" : "File")?", isPresented: $showDeleteConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                onDelete(node.relativePath)
            }
        } message: {
            Text("Are you sure you want to delete \"\(node.name)\"? This action cannot be undone.")
        }
    }

    private func fullPath(for relativePath: String) -> String {
        (workspacePath as NSString).appendingPathComponent(relativePath)
    }

    private func openInDefaultApp() {
        let path = fullPath(for: node.relativePath)
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    private func copyPath() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(node.relativePath, forType: .string)
    }

    private func revealInFinder() {
        let path = fullPath(for: node.relativePath)
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}

// MARK: - Preview

#Preview("File Tree") {
    FileTreeView(state: .preview)
        .frame(width: 250, height: 400)
}
