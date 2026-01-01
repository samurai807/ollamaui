//
//  FileContentView.swift
//  Ollama UI
//
//  Displays file content with syntax highlighting (basic)
//

import SwiftUI
import AppKit

struct FileContentView: View {
    let content: String
    let filePath: String?
    @State private var isLoading = false

    var body: some View {
        VStack(spacing: 0) {
            // File path header
            if let path = filePath {
                HStack {
                    Image(systemName: iconForFile(path))
                        .foregroundColor(.secondary)
                    Text(path)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()

                    // Copy button
                    Button(action: copyToClipboard) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.borderless)
                    .help("Copy to clipboard")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color(NSColor.controlBackgroundColor))

                Divider()
            }

            // Content area
            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if content.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 40))
                        .foregroundColor(.secondary.opacity(0.5))
                    Text("No file selected")
                        .font(.system(size: 14))
                        .foregroundColor(.secondary)
                    Text("Click on a file action to view its contents")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary.opacity(0.7))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView([.horizontal, .vertical]) {
                    Text(content)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Color(NSColor.textBackgroundColor))
            }
        }
    }

    private func iconForFile(_ path: String) -> String {
        let ext = (path as NSString).pathExtension.lowercased()
        switch ext {
        case "py": return "chevron.left.forwardslash.chevron.right"
        case "js", "ts": return "curlybraces"
        case "html", "htm": return "globe"
        case "css": return "paintbrush"
        case "json": return "curlybraces.square"
        case "md": return "doc.richtext"
        case "txt": return "doc.text"
        case "sh": return "terminal"
        case "swift": return "swift"
        default: return "doc"
        }
    }

    private func copyToClipboard() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(content, forType: .string)
    }
}

#Preview {
    FileContentView(
        content: """
        # Sample Markdown File

        ## Section 1
        - Item 1
        - Item 2

        ```python
        def hello():
            print("Hello World")
        ```
        """,
        filePath: "plan/todo.md"
    )
    .frame(width: 400, height: 300)
}
