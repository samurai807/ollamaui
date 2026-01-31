//
//  FileTreeRow.swift
//  Ollama UI
//
//  Single row in the file tree (icon, name, chevron for directories)
//

import SwiftUI

struct FileTreeRow: View {
    let node: FileSystemNode
    let depth: Int
    let isSelected: Bool
    var isCurrentSession: Bool = false
    var onToggle: () -> Void
    var onSelect: () -> Void

    private let indentWidth: CGFloat = 16
    private let rowHeight: CGFloat = 24

    var body: some View {
        HStack(spacing: 4) {
            // Indentation
            Spacer()
                .frame(width: CGFloat(depth) * indentWidth)

            // Expand/collapse chevron for directories
            if node.isDirectory {
                Button(action: onToggle) {
                    if node.isLoading {
                        ProgressView()
                            .scaleEffect(0.5)
                            .frame(width: 16, height: 16)
                    } else {
                        Image(systemName: node.isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.secondary)
                            .frame(width: 16, height: 16)
                    }
                }
                .buttonStyle(.plain)
            } else {
                Spacer()
                    .frame(width: 16)
            }

            // File/folder icon
            Image(systemName: isCurrentSession ? "folder.fill.badge.gearshape" : node.icon)
                .font(.system(size: 13))
                .foregroundColor(isCurrentSession ? .green : iconColor)
                .frame(width: 18)

            // File name
            Text(node.displayName)
                .font(.system(size: 12, weight: isCurrentSession ? .semibold : .regular))
                .lineLimit(1)
                .truncationMode(.middle)

            // Current session badge
            if isCurrentSession {
                Text("ACTIVE")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Color.green)
                    .cornerRadius(3)
            }

            Spacer()

            // File size for files (optional, compact)
            if !node.isDirectory, let size = node.fileSize, size > 0 {
                Text(node.formattedSize)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .padding(.trailing, 4)
            }
        }
        .frame(height: rowHeight)
        .padding(.horizontal, 8)
        .background(rowBackground)
        .cornerRadius(4)
        .contentShape(Rectangle())
        .onTapGesture {
            if node.isDirectory {
                onToggle()
            }
            onSelect()
        }
    }

    private var rowBackground: Color {
        if isSelected {
            return Color.accentColor.opacity(0.2)
        } else if isCurrentSession {
            return Color.green.opacity(0.1)
        }
        return Color.clear
    }

    private var iconColor: Color {
        if node.isDirectory {
            return Color(red: 0.4, green: 0.6, blue: 0.9) // Folder blue
        }

        switch node.fileExtension.lowercased() {
        case "py":
            return Color(red: 0.3, green: 0.5, blue: 0.8) // Python blue
        case "js", "ts", "jsx", "tsx":
            return Color(red: 0.9, green: 0.8, blue: 0.2) // JavaScript yellow
        case "swift":
            return Color(red: 0.95, green: 0.45, blue: 0.25) // Swift orange
        case "html", "htm":
            return Color(red: 0.9, green: 0.4, blue: 0.3) // HTML red
        case "css", "scss":
            return Color(red: 0.3, green: 0.5, blue: 0.9) // CSS blue
        case "json":
            return Color(red: 0.5, green: 0.5, blue: 0.5) // JSON gray
        case "md":
            return Color(red: 0.2, green: 0.6, blue: 0.8) // Markdown teal
        case "sh", "bash", "zsh":
            return Color(red: 0.3, green: 0.7, blue: 0.3) // Shell green
        case "png", "jpg", "jpeg", "gif", "webp":
            return Color(red: 0.8, green: 0.4, blue: 0.6) // Image pink
        default:
            return .secondary
        }
    }
}

// MARK: - Preview

#Preview("File Row") {
    VStack(spacing: 0) {
        FileTreeRow(
            node: FileSystemNode(
                id: "src",
                name: "src",
                relativePath: "src",
                isDirectory: true,
                children: [],
                isExpanded: true
            ),
            depth: 0,
            isSelected: false,
            onToggle: {},
            onSelect: {}
        )

        FileTreeRow(
            node: FileSystemNode(
                id: "src/main.py",
                name: "main.py",
                relativePath: "src/main.py",
                isDirectory: false,
                fileSize: 2048,
                fileExtension: "py"
            ),
            depth: 1,
            isSelected: true,
            onToggle: {},
            onSelect: {}
        )

        FileTreeRow(
            node: FileSystemNode(
                id: "README.md",
                name: "README.md",
                relativePath: "README.md",
                isDirectory: false,
                fileSize: 512,
                fileExtension: "md"
            ),
            depth: 0,
            isSelected: false,
            onToggle: {},
            onSelect: {}
        )
    }
    .frame(width: 250)
    .padding()
}
