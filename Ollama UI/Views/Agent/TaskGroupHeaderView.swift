//
//  TaskGroupHeaderView.swift
//  Ollama UI
//
//  Manus-style collapsible task group header with nested tool action pills
//  Supports both list view and DAG visualization
//

import SwiftUI

/// View mode for tool actions display
enum ToolViewMode: String, CaseIterable {
    case list
    case dag

    var icon: String {
        switch self {
        case .list: return "list.bullet"
        case .dag: return "point.3.connected.trianglepath.dotted"
        }
    }

    var label: String {
        switch self {
        case .list: return "List"
        case .dag: return "Graph"
        }
    }
}

/// Collapsible task group header that groups tool actions under a single header (Manus-style)
struct TaskGroupHeaderView: View {
    let title: String
    let toolCalls: [ToolCallRecord]
    var onFileSelect: ((String) -> Void)?

    @State private var isExpanded: Bool = true
    @State private var viewMode: ToolViewMode?

    /// Smart default view mode based on graph structure
    private var effectiveViewMode: ToolViewMode {
        if let mode = viewMode {
            return mode
        }
        // Auto-detect: use DAG when dependencies or parallel execution exist
        return shouldDefaultToDAG ? .dag : .list
    }

    /// Determine if DAG view should be the default
    private var shouldDefaultToDAG: Bool {
        // Check for explicit dependencies
        let hasDependencies = toolCalls.contains { !$0.dependsOn.isEmpty }
        if hasDependencies { return true }

        // Check for parallel execution (multiple tools at same depth level)
        let engine = DAGLayoutEngine()
        let layout = engine.computeLayout(from: toolCalls)
        return layout.hasParallelExecution
    }

    /// Calculate overall status from tool call results
    private var isCompleted: Bool {
        guard !toolCalls.isEmpty else { return false }
        return toolCalls.allSatisfy { $0.result?.success == true }
    }

    private var isInProgress: Bool {
        toolCalls.contains { $0.result == nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Collapsible header row
            Button(action: {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                    isExpanded.toggle()
                }
            }) {
                HStack(spacing: 10) {
                    // Status indicator - simple gray checkmark like Manus
                    if isInProgress {
                        ProgressView()
                            .scaleEffect(0.5)
                            .frame(width: 18, height: 18)
                    } else {
                        Image(systemName: isCompleted ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 16))
                            .foregroundColor(isCompleted ? Color(NSColor.systemGray) : .secondary)
                    }

                    // Title in bold
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer()

                    // View mode toggle (only show when expanded and more than 1 tool call)
                    if toolCalls.count > 1 {
                        viewModeToggle
                    }

                    // Expand/collapse chevron
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Content area (when expanded)
            if isExpanded {
                contentView
                    .padding(.top, 8)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    /// View mode toggle buttons
    private var viewModeToggle: some View {
        HStack(spacing: 2) {
            ForEach(ToolViewMode.allCases, id: \.self) { mode in
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        viewMode = mode
                    }
                } label: {
                    Image(systemName: mode.icon)
                        .font(.system(size: 10))
                        .foregroundColor(effectiveViewMode == mode ? .accentColor : .secondary)
                        .frame(width: 22, height: 18)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(effectiveViewMode == mode ? Color.accentColor.opacity(0.15) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .help(mode.label)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color(NSColor.controlBackgroundColor))
        )
    }

    /// Content view based on selected mode
    @ViewBuilder
    private var contentView: some View {
        switch effectiveViewMode {
        case .list:
            listView
        case .dag:
            dagView
        }
    }

    /// List view with indented pills
    private var listView: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(graphRecords, id: \.record.id) { entry in
                ToolActionPill(
                    record: entry.record,
                    indentLevel: entry.depth,
                    onSelect: {
                        if let path = entry.record.arguments["path"]?.value as? String {
                            onFileSelect?(path)
                        }
                    }
                )
            }
        }
        .padding(.leading, 28) // Align with title text
    }

    /// DAG visualization view
    private var dagView: some View {
        DAGVisualizationView(
            toolCalls: toolCalls,
            onFileSelect: onFileSelect
        )
        .frame(minHeight: max(150, CGFloat(toolCalls.count) * 35))
        .frame(maxHeight: 400)
    }

    private var graphRecords: [(record: ToolCallRecord, depth: Int)] {
        var helper = ToolCallGraphHelper(records: toolCalls)
        return helper.sortedRecordsWithDepth()
    }
}

/// Helper to infer task title from message content
struct TaskTitleInference {
    /// Extract a meaningful task title from LLM response content
    static func inferTitle(from content: String, toolCalls: [ToolCallRecord]) -> String {
        // Try to find action-oriented sentences
        let patterns = [
            "I'll ", "I will ", "Let me ", "I'm going to ",
            "Now I'll ", "First, I'll ", "Starting to ", "Next, I'll ",
            "I need to ", "I'm ", "I am "
        ]

        for pattern in patterns {
            if let range = content.range(of: pattern, options: .caseInsensitive) {
                // Get the rest of the sentence
                let afterPattern = content[range.upperBound...]
                if let endIndex = afterPattern.firstIndex(where: { $0 == "." || $0 == "\n" || $0 == ":" }) {
                    let sentence = String(afterPattern[..<endIndex])
                    if sentence.count > 5 && sentence.count < 80 {
                        return sentence.trimmingCharacters(in: .whitespaces).capitalizedFirstLetter
                    }
                }
            }
        }

        // Try to extract first sentence if it's action-oriented
        if let firstSentenceEnd = content.firstIndex(where: { $0 == "." || $0 == "\n" }) {
            let firstSentence = String(content[..<firstSentenceEnd]).trimmingCharacters(in: .whitespaces)
            // Check if it starts with an action verb (including browser/research actions)
            let actionStarts = [
                // File operations
                "Create", "Build", "Make", "Set up", "Initialize", "Add", "Write",
                "Update", "Modify", "Fix", "Implement", "Generate", "Configure",
                // Browser/research actions (Manus-style)
                "Visit", "Navigate", "Browse", "Go to", "Open", "Load",
                "Search", "Find", "Look up", "Research", "Explore", "Discover",
                "Click", "Select", "Interact", "Submit", "Fill", "Enter",
                "Extract", "Collect", "Gather", "Compile", "Scrape", "Fetch"
            ]
            for action in actionStarts {
                if firstSentence.hasPrefix(action) && firstSentence.count < 80 {
                    return firstSentence.capitalizedFirstLetter
                }
            }
        }

        // Fallback: derive descriptive title from tool calls
        if !toolCalls.isEmpty {
            return inferTitleFromToolCalls(toolCalls)
        }

        return "Working on task"
    }

    /// Infer title from tool calls when content parsing fails
    private static func inferTitleFromToolCalls(_ toolCalls: [ToolCallRecord]) -> String {
        // Get primary targets (file paths, URLs)
        let filePaths = toolCalls.compactMap { $0.arguments["path"]?.value as? String }
        let urls = toolCalls.compactMap { $0.arguments["url"]?.value as? String }
        let primaryPath = filePaths.first
        let primaryUrl = urls.first

        // Determine tool operation type
        let toolTypes = Set(toolCalls.map { $0.tool.lowercased() })

        // Browser navigation actions
        if toolTypes.contains("browser_navigate") || toolTypes.contains("navigate") {
            if let url = primaryUrl {
                let domain = extractDomain(from: url)
                return "Visit \(domain)"
            }
            return "Navigate to page"
        }

        // Browser interaction actions
        if toolTypes.contains("browser_click") || toolTypes.contains("click") {
            return "Interact with page element"
        }

        if toolTypes.contains("browser_scroll") || toolTypes.contains("scroll") {
            return "Scroll page"
        }

        if toolTypes.contains("browser_input") || toolTypes.contains("browser_type") ||
           toolTypes.contains("input") || toolTypes.contains("type") {
            return "Enter text"
        }

        if toolTypes.contains("browser_screenshot") || toolTypes.contains("screenshot") {
            return "Capture screenshot"
        }

        // Search actions
        if toolTypes.contains("web_search") || toolTypes.contains("search") {
            if let query = toolCalls.first?.arguments["query"]?.value as? String {
                let shortQuery = query.count > 30 ? String(query.prefix(27)) + "..." : query
                return "Search for \(shortQuery)"
            }
            return "Search the web"
        }

        // File operations
        if toolTypes.contains("write_file") || toolTypes.contains("edit_file") {
            if let path = primaryPath {
                let filename = (path as NSString).lastPathComponent
                if toolCalls.count == 1 {
                    return "Creating \(filename)"
                } else {
                    return "Creating \(filename) and \(toolCalls.count - 1) more file\(toolCalls.count > 2 ? "s" : "")"
                }
            }
            return "Creating project files"
        }

        if toolTypes.contains("mkdir") {
            if let path = primaryPath {
                let dirname = (path as NSString).lastPathComponent
                return "Setting up \(dirname) directory"
            }
            return "Creating project structure"
        }

        if toolTypes.contains("run_python") {
            // Check for intent or label
            if let intent = toolCalls.first?.arguments["intent"]?.value as? String {
                return intent.capitalizedFirstLetter
            }
            if let label = toolCalls.first?.arguments["label"]?.value as? String {
                return label.replacingOccurrences(of: "_", with: " ").capitalizedFirstLetter
            }
            return "Running Python code"
        }

        if toolTypes.contains("load_url") {
            if let url = primaryUrl {
                let domain = extractDomain(from: url)
                return "Fetching from \(domain)"
            }
            return "Fetching web content"
        }

        if toolTypes.contains("native_read_file") || toolTypes.contains("read_file") {
            if let path = primaryPath {
                let filename = (path as NSString).lastPathComponent
                return "Reading \(filename)"
            }
            return "Reading files"
        }

        if toolTypes.contains("delete_file") {
            return "Cleaning up files"
        }

        if toolTypes.contains("list_files") || toolTypes.contains("list_directory") {
            return "Exploring directory"
        }

        // Generic fallback using first tool name
        if let firstTool = toolCalls.first {
            let toolName = firstTool.tool
                .replacingOccurrences(of: "_", with: " ")
                .replacingOccurrences(of: "-", with: " ")
            return "Execute \(toolName)"
        }

        return "Working on task"
    }

    /// Extract domain from URL for display
    private static func extractDomain(from url: String) -> String {
        guard let urlObj = URL(string: url), let host = urlObj.host else {
            return url.count > 30 ? String(url.prefix(27)) + "..." : url
        }
        return host.replacingOccurrences(of: "www.", with: "")
    }
}

extension String {
    var capitalizedFirstLetter: String {
        guard let first = first else { return self }
        return first.uppercased() + dropFirst()
    }
}

private struct ToolCallGraphHelper {
    let records: [ToolCallRecord]
    private let recordMap: [String: ToolCallRecord]
    private var depthCache: [String: Int] = [:]
    private var visiting: Set<String> = []

    init(records: [ToolCallRecord]) {
        self.records = records
        self.recordMap = Dictionary(uniqueKeysWithValues: records.map { ($0.graphIdentifier, $0) })
    }

    mutating func sortedRecordsWithDepth() -> [(record: ToolCallRecord, depth: Int)] {
        var visited = Set<String>()
        var result: [(ToolCallRecord, Int)] = []

        func visit(_ record: ToolCallRecord) {
            let key = record.graphIdentifier
            if visited.contains(key) { return }
            visited.insert(key)
            for dep in record.dependsOn {
                if let depRecord = recordMap[dep] {
                    visit(depRecord)
                }
            }
            let depthValue = depth(for: record)
            result.append((record, depthValue))
        }

        for record in records {
            visit(record)
        }

        return result
    }

    private mutating func depth(for record: ToolCallRecord) -> Int {
        let key = record.graphIdentifier
        if let cached = depthCache[key] {
            return cached
        }
        if visiting.contains(key) {
            return heuristicDepth(for: record)
        }
        visiting.insert(key)

        let depthValue: Int
        if !record.dependsOn.isEmpty {
            let candidate = record.dependsOn.compactMap { dep -> Int? in
                guard let parent = recordMap[dep] else { return nil }
                return depth(for: parent) + 1
            }.max()
            depthValue = candidate ?? heuristicDepth(for: record)
        } else {
            depthValue = heuristicDepth(for: record)
        }

        visiting.remove(key)
        depthCache[key] = depthValue
        return depthValue
    }

    private func heuristicDepth(for record: ToolCallRecord) -> Int {
        if let path = record.arguments["path"]?.value as? String {
            let components = path.split(separator: "/").filter { !$0.isEmpty }
            if components.count > 1 {
                // Treat first component (project folder) as level 0
                return max(0, components.count - 2)
            }
        }

        if let label = record.arguments["label"]?.value as? String {
            let components = label.split(separator: "/").filter { !$0.isEmpty }
            if components.count > 1 {
                return max(0, components.count - 2)
            }
        }

        switch record.tool {
        case "mkdir":
            return 0
        case "write_file", "edit_file":
            return 1
        case "run_python":
            return 1
        default:
            return 0
        }
    }
}

#Preview("Manus-style Task Group") {
    VStack(alignment: .leading, spacing: 20) {
        // Simple task group (list view default)
        TaskGroupHeaderView(
            title: "Enhance extracted images",
            toolCalls: [
                ToolCallRecord(
                    tool: "run_python",
                    arguments: ["code": AnyCodableValue("ls -lh /home/ubuntu/..."), "label": AnyCodableValue("list_images")],
                    result: ToolResultRecord(success: true, output: "Listed", error: nil, executionTime: 0.01)
                ),
                ToolCallRecord(
                    tool: "mkdir",
                    arguments: ["path": AnyCodableValue("enhanced_images")],
                    result: ToolResultRecord(success: true, output: "Created", error: nil, executionTime: 0.015)
                )
            ],
            onFileSelect: { print("Selected: \($0)") }
        )

        Divider()

        // Task group with dependencies (DAG view default)
        TaskGroupHeaderView(
            title: "Building project structure",
            toolCalls: [
                ToolCallRecord(
                    tool: "mkdir",
                    arguments: ["path": AnyCodableValue("project/src")],
                    result: ToolResultRecord(success: true, output: "Created", error: nil, executionTime: 0.01),
                    identifier: "mkdir_src"
                ),
                ToolCallRecord(
                    tool: "mkdir",
                    arguments: ["path": AnyCodableValue("project/tests")],
                    result: ToolResultRecord(success: true, output: "Created", error: nil, executionTime: 0.01),
                    identifier: "mkdir_tests"
                ),
                ToolCallRecord(
                    tool: "write_file",
                    arguments: ["path": AnyCodableValue("project/src/main.swift")],
                    result: ToolResultRecord(success: true, output: "Written", error: nil, executionTime: 0.02),
                    identifier: "write_main",
                    dependsOn: ["mkdir_src"]
                ),
                ToolCallRecord(
                    tool: "write_file",
                    arguments: ["path": AnyCodableValue("project/tests/test.swift")],
                    result: nil,  // In progress
                    identifier: "write_test",
                    dependsOn: ["mkdir_tests", "write_main"]
                )
            ],
            onFileSelect: { print("Selected: \($0)") }
        )
    }
    .padding()
    .frame(width: 550, height: 500)
}
