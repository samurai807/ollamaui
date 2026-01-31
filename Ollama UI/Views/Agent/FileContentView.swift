//
//  FileContentView.swift
//  Ollama UI
//
//  Displays file content with syntax highlighting
//

import SwiftUI
import AppKit

struct FileContentView: View {
    let content: String
    let filePath: String?
    @State private var isLoading = false

    private var fileExtension: String {
        guard let path = filePath else { return "" }
        return (path as NSString).pathExtension.lowercased()
    }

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
                    Text(SyntaxHighlighter.highlight(content, fileType: fileExtension))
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
        case "js", "ts", "jsx", "tsx": return "curlybraces"
        case "html", "htm": return "globe"
        case "css", "scss": return "paintbrush"
        case "json": return "curlybraces.square"
        case "md": return "doc.richtext"
        case "txt": return "doc.text"
        case "sh", "bash", "zsh": return "terminal"
        case "swift": return "swift"
        case "yaml", "yml": return "doc.plaintext"
        default: return "doc"
        }
    }

    private func copyToClipboard() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(content, forType: .string)
    }
}

// MARK: - Syntax Highlighter

struct SyntaxHighlighter {
    // Color scheme (GitHub-inspired)
    static let keywordColor = Color(red: 0, green: 0.4, blue: 0.8)       // Blue
    static let stringColor = Color(red: 0.84, green: 0.23, blue: 0.29)   // Red/Orange
    static let commentColor = Color(red: 0.42, green: 0.45, blue: 0.49)  // Gray
    static let functionColor = Color(red: 0.44, green: 0.26, blue: 0.76) // Purple
    static let numberColor = Color(red: 0, green: 0.36, blue: 0.73)      // Teal
    static let headerColor = Color(red: 0, green: 0.4, blue: 0.8)        // Blue

    static func highlight(_ content: String, fileType: String) -> AttributedString {
        var attributedString = AttributedString(content)

        switch fileType {
        case "md":
            highlightMarkdown(&attributedString, content: content)
        case "js", "ts", "jsx", "tsx":
            highlightJavaScript(&attributedString, content: content)
        case "py":
            highlightPython(&attributedString, content: content)
        case "html", "htm":
            highlightHTML(&attributedString, content: content)
        case "css", "scss":
            highlightCSS(&attributedString, content: content)
        case "json":
            highlightJSON(&attributedString, content: content)
        case "swift":
            highlightSwift(&attributedString, content: content)
        case "sh", "bash", "zsh":
            highlightShell(&attributedString, content: content)
        default:
            // No highlighting for unknown types
            break
        }

        return attributedString
    }

    // MARK: - Markdown Highlighting

    static func highlightMarkdown(_ attr: inout AttributedString, content: String) {
        // Headers: # ## ### etc.
        highlightPattern(&attr, content: content, pattern: #"^#{1,6}\s+.+$"#, color: headerColor, bold: true, options: .anchorsMatchLines)

        // Bold: **text** or __text__
        highlightPattern(&attr, content: content, pattern: #"\*\*[^*]+\*\*|__[^_]+__"#, color: nil, bold: true)

        // Inline code: `code`
        highlightPattern(&attr, content: content, pattern: #"`[^`]+`"#, color: stringColor)

        // Links: [text](url)
        highlightPattern(&attr, content: content, pattern: #"\[[^\]]+\]\([^)]+\)"#, color: keywordColor)

        // List items: - or * or numbers
        highlightPattern(&attr, content: content, pattern: #"^[\s]*[-*]\s+"#, color: commentColor, options: .anchorsMatchLines)
        highlightPattern(&attr, content: content, pattern: #"^[\s]*\d+\.\s+"#, color: commentColor, options: .anchorsMatchLines)
    }

    // MARK: - JavaScript/TypeScript Highlighting

    static func highlightJavaScript(_ attr: inout AttributedString, content: String) {
        let keywords = ["const", "let", "var", "function", "return", "if", "else", "for", "while", "class", "import", "export", "from", "default", "async", "await", "try", "catch", "throw", "new", "this", "super", "extends", "static", "get", "set", "typeof", "instanceof", "true", "false", "null", "undefined"]
        highlightKeywords(&attr, content: content, keywords: keywords, color: keywordColor)

        // Strings: 'string' or "string" or `template`
        highlightPattern(&attr, content: content, pattern: #"'[^']*'|"[^"]*"|`[^`]*`"#, color: stringColor)

        // Comments: // and /* */
        highlightPattern(&attr, content: content, pattern: #"//.*$"#, color: commentColor, options: .anchorsMatchLines)
        highlightPattern(&attr, content: content, pattern: #"/\*[\s\S]*?\*/"#, color: commentColor)

        // Numbers
        highlightPattern(&attr, content: content, pattern: #"\b\d+\.?\d*\b"#, color: numberColor)

        // Function names
        highlightPattern(&attr, content: content, pattern: #"\b\w+(?=\s*\()"#, color: functionColor)
    }

    // MARK: - Python Highlighting

    static func highlightPython(_ attr: inout AttributedString, content: String) {
        let keywords = ["def", "class", "return", "if", "elif", "else", "for", "while", "try", "except", "finally", "with", "as", "import", "from", "raise", "pass", "break", "continue", "lambda", "yield", "global", "nonlocal", "assert", "True", "False", "None", "and", "or", "not", "in", "is"]
        highlightKeywords(&attr, content: content, keywords: keywords, color: keywordColor)

        // Strings: 'string' or "string" or """docstring"""
        highlightPattern(&attr, content: content, pattern: #"'''[\s\S]*?'''|"""[\s\S]*?"""|'[^']*'|"[^"]*""#, color: stringColor)

        // Comments: #
        highlightPattern(&attr, content: content, pattern: #"#.*$"#, color: commentColor, options: .anchorsMatchLines)

        // Numbers
        highlightPattern(&attr, content: content, pattern: #"\b\d+\.?\d*\b"#, color: numberColor)

        // Function/class names
        highlightPattern(&attr, content: content, pattern: #"(?<=def\s)\w+"#, color: functionColor)
        highlightPattern(&attr, content: content, pattern: #"(?<=class\s)\w+"#, color: functionColor)
    }

    // MARK: - HTML Highlighting

    static func highlightHTML(_ attr: inout AttributedString, content: String) {
        // Tags: <tag> </tag>
        highlightPattern(&attr, content: content, pattern: #"</?[\w-]+[^>]*>"#, color: keywordColor)

        // Attributes: attr="value"
        highlightPattern(&attr, content: content, pattern: #"[\w-]+="[^"]*""#, color: stringColor)

        // Comments: <!-- -->
        highlightPattern(&attr, content: content, pattern: #"<!--[\s\S]*?-->"#, color: commentColor)
    }

    // MARK: - CSS Highlighting

    static func highlightCSS(_ attr: inout AttributedString, content: String) {
        // Selectors (before {)
        highlightPattern(&attr, content: content, pattern: #"[^{}]+(?=\s*\{)"#, color: keywordColor)

        // Properties: property:
        highlightPattern(&attr, content: content, pattern: #"[\w-]+(?=\s*:)"#, color: functionColor)

        // Values
        highlightPattern(&attr, content: content, pattern: #":\s*[^;{}]+"#, color: stringColor)

        // Comments
        highlightPattern(&attr, content: content, pattern: #"/\*[\s\S]*?\*/"#, color: commentColor)
    }

    // MARK: - JSON Highlighting

    static func highlightJSON(_ attr: inout AttributedString, content: String) {
        // Keys: "key":
        highlightPattern(&attr, content: content, pattern: #""[^"]+"\s*:"#, color: keywordColor)

        // String values
        highlightPattern(&attr, content: content, pattern: #":\s*"[^"]*""#, color: stringColor)

        // Numbers
        highlightPattern(&attr, content: content, pattern: #":\s*-?\d+\.?\d*"#, color: numberColor)

        // Booleans and null
        highlightPattern(&attr, content: content, pattern: #"\b(true|false|null)\b"#, color: keywordColor)
    }

    // MARK: - Swift Highlighting

    static func highlightSwift(_ attr: inout AttributedString, content: String) {
        let keywords = ["func", "var", "let", "class", "struct", "enum", "protocol", "extension", "import", "return", "if", "else", "guard", "for", "while", "switch", "case", "default", "break", "continue", "throw", "try", "catch", "throws", "async", "await", "self", "Self", "super", "init", "deinit", "true", "false", "nil", "private", "public", "internal", "fileprivate", "open", "static", "override", "final", "lazy", "weak", "unowned", "@State", "@Binding", "@Published", "@ObservedObject", "@EnvironmentObject", "@MainActor"]
        highlightKeywords(&attr, content: content, keywords: keywords, color: keywordColor)

        // Strings
        highlightPattern(&attr, content: content, pattern: #""[^"]*""#, color: stringColor)

        // Comments
        highlightPattern(&attr, content: content, pattern: #"//.*$"#, color: commentColor, options: .anchorsMatchLines)
        highlightPattern(&attr, content: content, pattern: #"/\*[\s\S]*?\*/"#, color: commentColor)

        // Numbers
        highlightPattern(&attr, content: content, pattern: #"\b\d+\.?\d*\b"#, color: numberColor)

        // Function names
        highlightPattern(&attr, content: content, pattern: #"(?<=func\s)\w+"#, color: functionColor)
    }

    // MARK: - Shell Highlighting

    static func highlightShell(_ attr: inout AttributedString, content: String) {
        let keywords = ["if", "then", "else", "elif", "fi", "for", "do", "done", "while", "case", "esac", "function", "return", "exit", "export", "source", "echo", "cd", "pwd", "ls", "mkdir", "rm", "cp", "mv", "cat", "grep", "sed", "awk", "chmod", "chown"]
        highlightKeywords(&attr, content: content, keywords: keywords, color: keywordColor)

        // Strings
        highlightPattern(&attr, content: content, pattern: #"'[^']*'|"[^"]*""#, color: stringColor)

        // Comments
        highlightPattern(&attr, content: content, pattern: #"#.*$"#, color: commentColor, options: .anchorsMatchLines)

        // Variables: $VAR or ${VAR}
        highlightPattern(&attr, content: content, pattern: #"\$\w+|\$\{[^}]+\}"#, color: functionColor)
    }

    // MARK: - Helper Methods

    static func highlightKeywords(_ attr: inout AttributedString, content: String, keywords: [String], color: Color) {
        for keyword in keywords {
            let pattern = "\\b\(keyword)\\b"
            highlightPattern(&attr, content: content, pattern: pattern, color: color)
        }
    }

    static func highlightPattern(_ attr: inout AttributedString, content: String, pattern: String, color: Color?, bold: Bool = false, options: NSRegularExpression.Options = []) {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return }

        let range = NSRange(content.startIndex..., in: content)
        let matches = regex.matches(in: content, options: [], range: range)

        for match in matches {
            guard let swiftRange = Range(match.range, in: content),
                  let attrRange = Range(swiftRange, in: attr) else { continue }

            if let color = color {
                attr[attrRange].foregroundColor = color
            }
            if bold {
                attr[attrRange].font = .system(size: 12, weight: .semibold, design: .monospaced)
            }
        }
    }
}

#Preview("Markdown") {
    FileContentView(
        content: """
        # Sample Markdown File

        ## Section 1
        This is **bold** and this is `code`.

        - Item 1
        - Item 2

        [Link](https://example.com)

        ```python
        def hello():
            print("Hello World")
        ```
        """,
        filePath: "plan/todo.md"
    )
    .frame(width: 500, height: 400)
}

#Preview("JavaScript") {
    FileContentView(
        content: """
        // This is a comment
        const greeting = "Hello World";
        let count = 42;

        function sayHello(name) {
            console.log(`Hello, ${name}!`);
            return true;
        }

        class Button extends Component {
            render() {
                return <button onClick={this.handleClick}>Click me</button>;
            }
        }
        """,
        filePath: "src/app.js"
    )
    .frame(width: 500, height: 400)
}

#Preview("Python") {
    FileContentView(
        content: """
        # Python example
        import os
        from typing import List

        def process_data(items: List[str]) -> None:
            \"\"\"Process the given items.\"\"\"
            for item in items:
                if item is not None:
                    print(f"Processing: {item}")

        class DataProcessor:
            def __init__(self):
                self.count = 0

            def run(self):
                return True
        """,
        filePath: "script.py"
    )
    .frame(width: 500, height: 400)
}
