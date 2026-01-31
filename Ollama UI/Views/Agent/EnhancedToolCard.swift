//
//  EnhancedToolCard.swift
//  Ollama UI
//
//  Expandable tool execution card with clickable file actions (Manus-style)
//

import SwiftUI

/// Represents an action extracted from a tool call
struct ToolAction: Identifiable {
    let id = UUID()
    let type: ToolActionType
    let target: String      // file path, URL, or command
    let content: String?    // file content or command output

    var icon: String {
        type.icon
    }

    var verb: String {
        type.verb
    }
}

enum ToolActionType: String {
    case createFile
    case modifyFile
    case deleteFile
    case createDirectory
    case executeCommand
    case fetchURL
    case readFile

    var icon: String {
        switch self {
        case .createFile: return "doc.badge.plus"
        case .modifyFile: return "doc.badge.arrow.up"
        case .deleteFile: return "doc.badge.minus"
        case .createDirectory: return "folder.badge.plus"
        case .executeCommand: return "terminal"
        case .fetchURL: return "globe"
        case .readFile: return "doc.text"
        }
    }

    var verb: String {
        switch self {
        case .createFile: return "Creating"
        case .modifyFile: return "Modifying"
        case .deleteFile: return "Deleting"
        case .createDirectory: return "Creating directory"
        case .executeCommand: return "Executing"
        case .fetchURL: return "Fetching"
        case .readFile: return "Reading"
        }
    }
}

/// Enhanced tool card with expandable actions
struct EnhancedToolCard: View {
    let record: ToolCallRecord
    let onFileSelect: ((String) -> Void)?
    let onOpenFile: ((String) -> Void)?

    @State private var isExpanded = false
    @State private var parsedActions: [ToolAction] = []

    private var statusIcon: String {
        guard let result = record.result else { return "clock" }
        return result.success ? "checkmark.circle.fill" : "xmark.circle.fill"
    }

    private var statusColor: Color {
        guard let result = record.result else { return .orange }
        return result.success ? .green : .red
    }

    private var displayTitle: String {
        switch record.tool {
        case "run_python":
            return "Python Execution"
        case "computer":
            if let action = record.arguments["action"]?.value as? String {
                return "Computer: \(action)"
            }
            return "Computer Action"
        default:
            return record.tool.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    /// Check if this is a native Swift tool (fast) or Docker-based
    private var isNativeTool: Bool {
        let nativeTools = ["write_file", "edit_file", "native_read_file", "mkdir", "delete_file", "list_files"]
        return nativeTools.contains(record.tool)
    }

    private var toolTypeBadge: some View {
        HStack(spacing: 3) {
            Image(systemName: isNativeTool ? "bolt.fill" : "shippingbox.fill")
                .font(.system(size: 8))
            Text(isNativeTool ? "Native" : "Docker")
                .font(.system(size: 9, weight: .medium))
        }
        .foregroundColor(isNativeTool ? .green : .blue)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            Capsule().fill(isNativeTool ? Color.green.opacity(0.12) : Color.blue.opacity(0.12))
        )
    }

    private var executionTimeText: String {
        guard let result = record.result else { return "" }
        return String(format: "%.1fs", result.executionTime)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header row (clickable to expand)
            Button(action: { withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() } }) {
                HStack(spacing: 10) {
                    // Status icon
                    Image(systemName: statusIcon)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(statusColor)

                    // Title
                    Text(displayTitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.primary)

                    // Native/Docker badge
                    toolTypeBadge

                    Spacer()

                    // Execution time
                    if !executionTimeText.isEmpty {
                        Text(executionTimeText)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }

                    // Expand/collapse chevron
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Expanded content: list of actions
            if isExpanded {
                Divider()
                    .padding(.horizontal, 12)

                VStack(alignment: .leading, spacing: 6) {
                    if !parsedActions.isEmpty {
                        ForEach(parsedActions) { action in
                            ToolActionRow(
                                action: action,
                                onSelect: {
                                    onFileSelect?(action.target)
                                },
                                onOpen: {
                                    onOpenFile?(action.target)
                                }
                            )
                        }
                    } else {
                        // Show raw output if no actions parsed
                        if let result = record.result, let output = result.output, !output.isEmpty {
                            ScrollView {
                                Text(output)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxHeight: 150)
                            .padding(.horizontal, 12)
                        }

                        if let result = record.result, let error = result.error, !error.isEmpty {
                            Text(error)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.red)
                                .padding(.horizontal, 12)
                        }
                    }
                }
                .padding(.vertical, 8)
            }
        }
        .background(Color(NSColor.textBackgroundColor))
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(statusColor.opacity(0.3), lineWidth: 1)
        )
        .onAppear {
            parsedActions = parseActions(from: record)
        }
    }

    /// Parse tool call to extract individual actions
    private func parseActions(from record: ToolCallRecord) -> [ToolAction] {
        var actions: [ToolAction] = []

        switch record.tool {
        case "run_python":
            // Parse Python code to extract file operations
            if let code = record.arguments["code"]?.value as? String {
                actions.append(contentsOf: parseFileOperationsFromPython(code))
            }

        case "computer":
            // Parse computer actions
            if let action = record.arguments["action"]?.value as? String {
                switch action {
                case "screenshot":
                    actions.append(ToolAction(type: .readFile, target: "screenshot.png", content: nil))
                case "click", "type", "scroll":
                    let coordinate = record.arguments["coordinate"]?.value as? String
                    let text = record.arguments["text"]?.value as? String
                    let target = coordinate ?? text ?? ""
                    actions.append(ToolAction(type: .executeCommand, target: "\(action): \(target)", content: nil))
                default:
                    break
                }
            }

        default:
            break
        }

        return actions
    }

    /// Parse Python code to extract file operations like write_file, mkdir, etc.
    private func parseFileOperationsFromPython(_ code: String) -> [ToolAction] {
        var actions: [ToolAction] = []

        // Pattern for write_file("path", "content") or write_file('path', 'content')
        let writeFilePattern = #"write_file\s*\(\s*[\"']([^\"']+)[\"']"#
        if let regex = try? NSRegularExpression(pattern: writeFilePattern, options: []) {
            let range = NSRange(code.startIndex..., in: code)
            let matches = regex.matches(in: code, options: [], range: range)
            for match in matches {
                if let pathRange = Range(match.range(at: 1), in: code) {
                    let path = String(code[pathRange])
                    actions.append(ToolAction(type: .createFile, target: path, content: nil))
                }
            }
        }

        // Pattern for read_file("path")
        let readFilePattern = #"read_file\s*\(\s*[\"']([^\"']+)[\"']"#
        if let regex = try? NSRegularExpression(pattern: readFilePattern, options: []) {
            let range = NSRange(code.startIndex..., in: code)
            let matches = regex.matches(in: code, options: [], range: range)
            for match in matches {
                if let pathRange = Range(match.range(at: 1), in: code) {
                    let path = String(code[pathRange])
                    actions.append(ToolAction(type: .readFile, target: path, content: nil))
                }
            }
        }

        // Pattern for mkdir("path") or os.makedirs("path")
        let mkdirPattern = #"(?:mkdir|os\.makedirs?)\s*\(\s*[\"']([^\"']+)[\"']"#
        if let regex = try? NSRegularExpression(pattern: mkdirPattern, options: []) {
            let range = NSRange(code.startIndex..., in: code)
            let matches = regex.matches(in: code, options: [], range: range)
            for match in matches {
                if let pathRange = Range(match.range(at: 1), in: code) {
                    let path = String(code[pathRange])
                    actions.append(ToolAction(type: .createDirectory, target: path, content: nil))
                }
            }
        }

        // Pattern for run_command("command") or subprocess calls
        let commandPattern = #"(?:run_command|subprocess\.run|os\.system)\s*\(\s*[\"'\[]([^\"'\]]+)"#
        if let regex = try? NSRegularExpression(pattern: commandPattern, options: []) {
            let range = NSRange(code.startIndex..., in: code)
            let matches = regex.matches(in: code, options: [], range: range)
            for match in matches {
                if let cmdRange = Range(match.range(at: 1), in: code) {
                    let cmd = String(code[cmdRange])
                    actions.append(ToolAction(type: .executeCommand, target: cmd, content: nil))
                }
            }
        }

        // Pattern for fetch_webpage or requests.get
        let fetchPattern = #"(?:fetch_webpage|requests\.get)\s*\(\s*[\"']([^\"']+)[\"']"#
        if let regex = try? NSRegularExpression(pattern: fetchPattern, options: []) {
            let range = NSRange(code.startIndex..., in: code)
            let matches = regex.matches(in: code, options: [], range: range)
            for match in matches {
                if let urlRange = Range(match.range(at: 1), in: code) {
                    let url = String(code[urlRange])
                    actions.append(ToolAction(type: .fetchURL, target: url, content: nil))
                }
            }
        }

        return actions
    }
}

/// Individual action row with View and Open buttons
struct ToolActionRow: View {
    let action: ToolAction
    let onSelect: () -> Void
    let onOpen: () -> Void

    @State private var isHovering = false
    @State private var isViewHovering = false
    @State private var isOpenHovering = false

    private var isViewable: Bool {
        switch action.type {
        case .createFile, .modifyFile, .readFile:
            return true
        default:
            return false
        }
    }

    private var isOpenable: Bool {
        switch action.type {
        case .createFile, .modifyFile, .readFile, .createDirectory:
            return true
        default:
            return false
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            // Action icon
            Image(systemName: action.icon)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .frame(width: 16)

            // Action verb
            Text(action.verb)
                .font(.system(size: 11))
                .foregroundColor(.secondary)

            // Target (file path, URL, etc.)
            Text(action.target)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.primary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer()

            // View button for viewable actions (files only)
            if isViewable {
                Button(action: onSelect) {
                    Text("View")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.blue)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(isViewHovering ? Color.blue.opacity(0.15) : Color.blue.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    isViewHovering = hovering
                }
            }

            // Open button for files and directories
            if isOpenable {
                Button(action: onOpen) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.forward.app")
                            .font(.system(size: 9))
                        Text("Open")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundColor(.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(isOpenHovering ? Color.green.opacity(0.15) : Color.green.opacity(0.08))
                    )
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    isOpenHovering = hovering
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(isHovering ? Color.gray.opacity(0.08) : Color.clear)
        )
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.1)) {
                isHovering = hovering
            }
        }
    }
}

#Preview("Enhanced Tool Card - Success") {
    let record = ToolCallRecord(
        tool: "run_python",
        arguments: [
            "code": AnyCodableValue("""
                import urllib.request, json
                data = json.load(urllib.request.urlopen("https://api.github.com/repos/ollama/ollama"))
                print(f"Repo stars: {data['stargazers_count']}")
                """)
            ,
            "intent": AnyCodableValue("external_api")
        ],
        result: ToolResultRecord(
            success: true,
            output: "Files created successfully",
            error: nil,
            executionTime: 0.35
        )
    )

    return EnhancedToolCard(record: record, onFileSelect: { path in
        print("Selected: \(path)")
    }, onOpenFile: { path in
        print("Open: \(path)")
    })
    .padding()
    .frame(width: 400)
}

#Preview("Enhanced Tool Card - Error") {
    let record = ToolCallRecord(
        tool: "run_python",
        arguments: [
            "code": AnyCodableValue("invalid code"),
            "intent": AnyCodableValue("data_processing")
        ],
        result: ToolResultRecord(
            success: false,
            output: nil,
            error: "SyntaxError: invalid syntax",
            executionTime: 0.1
        )
    )

    return EnhancedToolCard(record: record, onFileSelect: nil, onOpenFile: nil)
        .padding()
        .frame(width: 400)
}

#Preview("Enhanced Tool Card - Native Tool") {
    let record = ToolCallRecord(
        tool: "write_file",
        arguments: [
            "path": AnyCodableValue("src/app.js"),
            "content": AnyCodableValue("console.log('Hello');")
        ],
        result: ToolResultRecord(
            success: true,
            output: "Created: src/app.js (22 bytes)",
            error: nil,
            executionTime: 0.015  // 15ms - native speed!
        )
    )

    return EnhancedToolCard(record: record, onFileSelect: nil, onOpenFile: nil)
        .padding()
        .frame(width: 400)
}
