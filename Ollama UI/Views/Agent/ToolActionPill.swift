//
//  ToolActionPill.swift
//  Ollama UI
//
//  Compact inline tool action pill (Manus-style)
//

import SwiftUI

/// Compact pill component for displaying tool actions inline (Manus-style)
/// Design: "⊙ Browsing https://example.com..." - minimal, inline, light background
struct ToolActionPill: View {
    let record: ToolCallRecord
    var indentLevel: Int = 0
    var onSelect: (() -> Void)?
    var onOpen: (() -> Void)?

    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    /// Status icon based on result
    private var statusIcon: String {
        guard let result = record.result else { return "circle.dotted" }
        return result.success ? "checkmark.circle.fill" : "xmark.circle.fill"
    }

    /// Status color
    private var statusColor: Color {
        guard let result = record.result else { return .secondary }
        return result.success ? .green : .red
    }

    /// Normalize tool name
    private var normalizedTool: String {
        var tool = record.tool.lowercased()
        let prefixes = ["tool.", "tool_", "tools.", "tools_", "function.", "functions."]
        for prefix in prefixes {
            if tool.hasPrefix(prefix) {
                tool = String(tool.dropFirst(prefix.count))
                break
            }
        }
        return tool
    }

    /// Action icon (small, contextual)
    private var actionIcon: String {
        let tool = normalizedTool
        if tool.contains("navigate") || tool.contains("browse") || tool.contains("url") || tool.contains("http") {
            return "globe"
        } else if tool.contains("view") || tool.contains("screenshot") || tool.contains("look") {
            return "eye"
        } else if tool.contains("click") {
            return "cursorarrow.click"
        } else if tool.contains("type") || tool.contains("input") || tool.contains("key") {
            return "keyboard"
        } else if tool.contains("scroll") {
            return "arrow.up.arrow.down"
        } else if tool.contains("search") {
            return "magnifyingglass"
        } else if tool.contains("write") || tool.contains("create") || tool.contains("append") {
            return "doc.badge.plus"
        } else if tool.contains("edit") || tool.contains("modify") || tool.contains("patch") {
            return "pencil"
        } else if tool.contains("read") {
            return "doc.text"
        } else if tool.contains("mkdir") || tool.contains("directory") {
            return "folder.badge.plus"
        } else if tool.contains("delete") || tool.contains("remove") {
            return "trash"
        } else if tool.contains("list") {
            return "list.bullet"
        } else if tool.contains("python") || tool.contains("execute") || tool.contains("run") {
            return "terminal"
        }
        return "gearshape"
    }

    /// Action verb (concise, present tense - Manus style)
    private var actionVerb: String {
        let tool = normalizedTool
        if tool.contains("navigate") { return "Browsing" }
        if tool.contains("view") || tool.contains("screenshot") { return "Viewing the page" }
        if tool.contains("click") { return "Clicking element" }
        if tool.contains("type") || tool.contains("input") { return "Typing" }
        if tool.contains("scroll") { return "Scrolling down" }
        if tool.contains("search") { return "Searching" }
        if tool.contains("write") || tool.contains("create") { return "Creating" }
        if tool.contains("edit") || tool.contains("patch") { return "Editing" }
        if tool.contains("read") { return "Reading" }
        if tool.contains("mkdir") { return "Creating directory" }
        if tool.contains("delete") { return "Deleting" }
        if tool.contains("list") { return "Listing" }
        if tool.contains("python") || tool.contains("run") { return "Running" }
        if tool.contains("browser") { return "Browsing" }
        // Fallback: clean tool name
        return cleanToolName(record.tool)
    }

    private func cleanToolName(_ name: String) -> String {
        var cleaned = name
        let prefixes = ["Tool.", "tool.", "Tools.", "tools.", "tool_", "Tool_"]
        for prefix in prefixes {
            if cleaned.hasPrefix(prefix) {
                cleaned = String(cleaned.dropFirst(prefix.count))
                break
            }
        }
        return cleaned
            .replacingOccurrences(of: "_", with: " ")
            .split(separator: " ")
            .map { $0.capitalized }
            .joined(separator: " ")
    }

    /// Target (URL, path, or text - truncated)
    private var target: String {
        // URL
        if let url = record.arguments["url"]?.value as? String {
            return truncateTarget(url)
        }
        // Path
        let pathKeys = ["path", "file_path", "filepath", "filename", "file"]
        for key in pathKeys {
            if let path = record.arguments[key]?.value as? String, !path.isEmpty {
                return truncateTarget(path)
            }
        }
        // Text input
        if let text = record.arguments["text"]?.value as? String, !text.isEmpty {
            return truncateTarget(text)
        }
        // Query
        if let query = record.arguments["query"]?.value as? String, !query.isEmpty {
            return truncateTarget(query)
        }
        // Code (extract file op)
        if let code = record.arguments["code"]?.value as? String {
            if let fileOp = extractFileOpFromCode(code) {
                return fileOp
            }
        }
        return ""
    }

    private func truncateTarget(_ text: String) -> String {
        let maxLen = 45
        guard text.count > maxLen else { return text }
        // For URLs, try to keep domain + truncate path
        if text.contains("://") {
            if let url = URL(string: text), let host = url.host {
                let path = url.path
                let truncPath = path.count > 20 ? String(path.prefix(17)) + "…" : path
                return host + truncPath
            }
        }
        return String(text.prefix(maxLen - 1)) + "…"
    }

    private func extractFileOpFromCode(_ code: String) -> String? {
        let patterns = [
            (#"write_file\s*\(\s*[\"']([^\"']+)[\"']"#, "→"),
            (#"read_file\s*\(\s*[\"']([^\"']+)[\"']"#, "←"),
            (#"mkdir\s*\(\s*[\"']([^\"']+)[\"']"#, "📁")
        ]
        for (pattern, prefix) in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)),
               let pathRange = Range(match.range(at: 1), in: code) {
                return "\(prefix) \(code[pathRange])"
            }
        }
        return nil
    }

    /// Should this tool be hidden?
    var shouldHide: Bool {
        record.tool.contains("<|") || record.tool.contains("|>")
    }

    private var pillBackground: Color {
        colorScheme == .dark
            ? Color.gray.opacity(isHovering ? 0.25 : 0.15)
            : Color.gray.opacity(isHovering ? 0.15 : 0.08)
    }

    private var borderColor: Color {
        colorScheme == .dark
            ? Color.gray.opacity(0.3)
            : Color.gray.opacity(0.2)
    }

    var body: some View {
        Button(action: {
            onSelect?()
        }) {
            HStack(spacing: 6) {
                // Status indicator (small circle)
                Image(systemName: statusIcon)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(statusColor)

                // Action verb
                Text(actionVerb)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.primary)

                // Target (monospace, truncated)
                if !target.isEmpty {
                    Text(target)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(pillBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(borderColor, lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.1)) {
                isHovering = hovering
            }
        }
        .help(target)
        .contextMenu {
            if record.arguments["path"]?.value as? String != nil {
                Button {
                    onSelect?()
                } label: {
                    Label("View in Workspace", systemImage: "eye")
                }
                Button {
                    onOpen?()
                } label: {
                    Label("Open in Finder", systemImage: "arrow.up.forward.app")
                }
            }
            if let url = record.arguments["url"]?.value as? String {
                Button {
                    if let nsUrl = URL(string: url) {
                        NSWorkspace.shared.open(nsUrl)
                    }
                } label: {
                    Label("Open in Browser", systemImage: "safari")
                }
            }
        }
    }
}

/// File path extraction extension
extension ToolCallRecord {
    var filePath: String? {
        arguments["path"]?.value as? String
    }

    var fileContent: String? {
        arguments["content"]?.value as? String
    }
}

#Preview("Manus-style Tool Pills") {
    VStack(alignment: .leading, spacing: 8) {
        ToolActionPill(
            record: ToolCallRecord(
                tool: "browser_navigate",
                arguments: ["url": AnyCodableValue("https://www.ycombinator.com/companies?batch=w25")],
                result: ToolResultRecord(success: true, output: "OK", error: nil, executionTime: 1.5)
            )
        )

        ToolActionPill(
            record: ToolCallRecord(
                tool: "browser_view",
                arguments: [:],
                result: ToolResultRecord(success: true, output: "OK", error: nil, executionTime: 0.3)
            )
        )

        ToolActionPill(
            record: ToolCallRecord(
                tool: "browser_click",
                arguments: ["element": AnyCodableValue("Companies link")],
                result: ToolResultRecord(success: true, output: "OK", error: nil, executionTime: 0.2)
            )
        )

        ToolActionPill(
            record: ToolCallRecord(
                tool: "browser_type",
                arguments: ["text": AnyCodableValue("W25 B2B")],
                result: ToolResultRecord(success: true, output: "OK", error: nil, executionTime: 0.1)
            )
        )

        ToolActionPill(
            record: ToolCallRecord(
                tool: "browser_scroll",
                arguments: [:],
                result: ToolResultRecord(success: true, output: "OK", error: nil, executionTime: 0.1)
            )
        )

        ToolActionPill(
            record: ToolCallRecord(
                tool: "write_file",
                arguments: ["path": AnyCodableValue("src/components/App.tsx")],
                result: ToolResultRecord(success: true, output: "Created", error: nil, executionTime: 0.02)
            )
        )
    }
    .padding()
    .frame(width: 400)
}
