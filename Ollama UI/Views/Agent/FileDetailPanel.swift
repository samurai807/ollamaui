//
//  FileDetailPanel.swift
//  Ollama UI
//
//  Right panel showing file metadata and content preview
//

import SwiftUI

struct FileDetailPanel: View {
    @ObservedObject var state: FileSystemState
    @State private var showMetadata = true

    var body: some View {
        VStack(spacing: 0) {
            if let selectedPath = state.selectedPath {
                // Metadata header (collapsible)
                if let node = findNode(at: selectedPath) {
                    FileMetadataView(
                        node: node,
                        fullPath: state.fullPath(for: selectedPath),
                        isExpanded: $showMetadata
                    )

                    Divider()
                }

                // Content view
                if state.isLoadingContent {
                    loadingView
                } else {
                    FileContentView(
                        content: state.fileContent,
                        filePath: selectedPath
                    )
                }
            } else {
                emptyState
            }
        }
        .background(Color(NSColor.textBackgroundColor))
    }

    private var loadingView: some View {
        VStack {
            ProgressView()
                .scaleEffect(0.8)
            Text("Loading...")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.text")
                .font(.system(size: 40))
                .foregroundColor(.secondary.opacity(0.4))

            Text("No file selected")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.secondary)

            Text("Select a file from the tree to view its contents")
                .font(.system(size: 12))
                .foregroundColor(.secondary.opacity(0.7))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private func findNode(at path: String) -> FileSystemNode? {
        guard let root = state.rootNode else { return nil }
        return findNodeRecursive(in: [root], path: path)
    }

    private func findNodeRecursive(in nodes: [FileSystemNode], path: String) -> FileSystemNode? {
        for node in nodes {
            if node.relativePath == path {
                return node
            }
            if let children = node.children {
                if let found = findNodeRecursive(in: children, path: path) {
                    return found
                }
            }
        }
        return nil
    }
}

// MARK: - File Metadata View

struct FileMetadataView: View {
    let node: FileSystemNode
    let fullPath: String
    @Binding var isExpanded: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Header with toggle
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.secondary)
                        .frame(width: 12)

                    Text("File Info")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)

                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Metadata content
            if isExpanded {
                VStack(spacing: 8) {
                    MetadataRow(label: "Name", value: node.name)
                    MetadataRow(label: "Type", value: fileTypeDescription)
                    MetadataRow(label: "Size", value: node.formattedSize)
                    MetadataRow(label: "Modified", value: node.formattedDate)
                    MetadataRow(label: "Path", value: node.relativePath, isPath: true)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
        }
        .background(Color(NSColor.controlBackgroundColor).opacity(0.3))
    }

    private var fileTypeDescription: String {
        if node.fileExtension.isEmpty {
            return "File"
        }
        return "\(node.fileExtension.uppercased()) File"
    }
}

struct MetadataRow: View {
    let label: String
    let value: String
    var isPath: Bool = false

    var body: some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
                .frame(width: 60, alignment: .trailing)

            if isPath {
                Text(value)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.primary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            } else {
                Text(value)
                    .font(.system(size: 10))
                    .foregroundColor(.primary)
            }

            Spacer()
        }
    }
}

// MARK: - Preview

#Preview("Detail Panel - File Selected") {
    let state = FileSystemState.preview
    state.selectedPath = "README.md"
    state.fileContent = """
    # Sample Project

    This is a sample README file for testing the file browser.

    ## Features
    - Tree navigation
    - Search functionality
    - Context menus
    """

    return FileDetailPanel(state: state)
        .frame(width: 350, height: 400)
}

#Preview("Detail Panel - Empty") {
    FileDetailPanel(state: .preview)
        .frame(width: 350, height: 400)
}
