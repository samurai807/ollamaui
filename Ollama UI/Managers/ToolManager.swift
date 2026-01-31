//
//  ToolManager.swift
//  Ollama UI
//
//  Orchestrates tool execution and coordinates with Docker
//

import Foundation

private struct CachedSearchResult {
    let result: ToolResult
    let timestamp: Date
    let query: String
}

/// Manages tool execution and orchestration
@MainActor
class ToolManager: ObservableObject {
    // MARK: - Published Properties

    @Published var isExecuting: Bool = false
    @Published var lastResult: ToolResult?
    @Published var executionHistory: [TrackedToolResult] = []

    // MARK: - Dependencies

    private weak var dockerManager: DockerManager?
    private var searchResultCache: [String: [String: CachedSearchResult]] = [:]
    private let duplicateSearchWindow: TimeInterval = 180

    // MARK: - Native Tools (don't require Docker container to be running)

    /// Tools that operate directly on the host filesystem without Docker
    private static let nativeToolNames: Set<String> = [
        "write_file",
        "append_file",
        "apply_patch",
        "copy_file",
        "delete_file",
        "edit_file",
        "fetch_url",
        "list_files",
        "mkdir",
        "move_file",
        "native_read_file",
        "tree",
        "web_search",
        "todo",
        "start_new_session"
    ]

    /// Browser tools that can work with native WKWebView
    private static let browserToolNames: Set<String> = [
        // Core browser interaction tools
        "browser_navigate",
        "browser_view",
        "browser_click",
        "browser_input",
        "browser_scroll",
        "browser_keyboard",
        "browser_move_mouse",
        "browser_press_key",
        "browser_scroll_up",
        "browser_scroll_down",
        "browser_scroll_left",
        "browser_scroll_right",
        "browser_select_option",
        "browser_console_exec",
        "browser_console_view",
        "browser_blueprint",
        "browser_restart",
        // Navigation tools
        "browser_back",
        "browser_forward",
        "browser_refresh",
        // Mouse action tools
        "browser_hover",
        "browser_double_click",
        "browser_right_click",
        "browser_drag_drop",
        // Focus tools
        "browser_focus",
        "browser_blur",
        // Wait tools
        "browser_wait_for_element",
        "browser_wait_for_navigation",
        // Inspection tools
        "browser_get_element",
        "browser_select_text",
        "browser_upload_file",
        // Tab management tools
        "browser_new_tab",
        "browser_switch_tab",
        "browser_close_tab",
        "browser_get_tabs",
        // Other browser tools
        "browser_get_cookies",
        "browser_screenshot_element",
        // Stagehand AI tools (natural language browser automation)
        "browser_act",
        "browser_extract",
        "browser_observe",
        "browser_get_outline",
        // AI search tools (use browser automation)
        "perplexity_search",
        "chatgpt_search",
        "ai_search",
        "github_search"
    ]

    /// Search tools that should short-circuit when duplicates are detected
    private static let searchToolNames: Set<String> = [
        "perplexity_search",
        "chatgpt_search",
        "ai_search",
        "web_search"
    ]

    /// Tool-specific format instructions for LLM responses
    private static let toolFormatInstructions: [String: String] = [
        "perplexity_search": "⚠️ FORMAT: Reply with ONLY 3-5 simple bullet points. One line per bullet. No sub-bullets. No headers. No explanations. Just the key facts. If this answers the user, stop and summarize immediately—do NOT call another search tool.",
        "chatgpt_search": "⚠️ FORMAT: Reply with ONLY 3-5 simple bullet points. One line per bullet. No sub-bullets. No headers. No explanations. Just the key facts. If this answers the user, stop and summarize immediately—do NOT call another search tool.",
        "ai_search": "⚠️ FORMAT: Reply with ONLY 3-5 simple bullet points. One line per bullet. No sub-bullets. No headers. No explanations. Just the key facts. If this answers the user, stop and summarize immediately—do NOT call another search tool.",
        "web_search": "⚠️ FORMAT: Summarize the snippets you already have. If a snippet answers the user, stop here instead of launching another search.",
        "browser_extract": "⚠️ FORMAT: Preserve the JSON structure exactly as shown in the tool output. Present the extracted data to the user in the same JSON format. Do not summarize or paraphrase—show the exact fields and values.",
        "browser_navigate": "⚠️ FORMAT: Use the metadata already provided (structured_content, text_preview, element list). Skip browser_view unless the DOM actually changed, and jump straight to analysis or extraction.",
        "browser_blueprint": "⚠️ FORMAT: Return the blueprint JSON exactly as generated. Reuse its interaction steps, extraction mappings, cache hints, and fallback strategies instead of recomputing them."
    ]

    /// Check if a tool is a native tool (doesn't require Docker)
    private func isNativeTool(_ name: String) -> Bool {
        Self.nativeToolNames.contains(name)
    }

    /// Check if a tool is a browser tool
    private func isBrowserTool(_ name: String) -> Bool {
        Self.browserToolNames.contains(name)
    }

    /// Public check if a tool name is a browser tool (for UI auto-switching)
    static func isBrowserTool(_ name: String) -> Bool {
        browserToolNames.contains(name)
    }

    // MARK: - Initialization

    init(dockerManager: DockerManager? = nil) {
        self.dockerManager = dockerManager
    }

    /// Set the Docker manager reference
    func setDockerManager(_ manager: DockerManager) {
        self.dockerManager = manager
    }

    // MARK: - Tool Execution

    /// Normalize tool name to match registry format
    private func normalizeToolName(_ name: String) -> String {
        var normalized = name.lowercased()

        // Strip common prefixes
        let prefixes = ["tool.", "tool_", "tools.", "tools_", "function.", "functions."]
        for prefix in prefixes {
            if normalized.hasPrefix(prefix) {
                normalized = String(normalized.dropFirst(prefix.count))
                break
            }
        }

        // Map common aliases to registered names
        let aliases: [String: String] = [
            "writefile": "write_file",
            "createfile": "write_file",
            "appendfile": "append_file",
            "readfile": "read_file",
            "editfile": "edit_file",
            "deletefile": "delete_file",
            "removefile": "delete_file",
            "copyfile": "copy_file",
            "duplicatefile": "copy_file",
            "movefile": "move_file",
            "renamefile": "move_file",
            "mv": "move_file",
            "cp": "copy_file",
            "makedir": "mkdir",
            "makedirectory": "mkdir",
            "createdirectory": "mkdir",
            "listfiles": "list_files",
            "ls": "list_files",
            "python": "run_python",
            "runpython": "run_python",
            "executepython": "run_python",
            "execute_python": "run_python",
            "node": "run_node",
            "runnode": "run_node",
            "executenode": "run_node",
            "execute_node": "run_node",
            "javascript": "run_node",
            "js": "run_node",
            "runjs": "run_node",
            "typescript": "run_node",
            "ts": "run_node",
            "runts": "run_node",
            "npm": "run_node",
            "loadurl": "load_url",
            "fetchurl": "load_url",
            "fetch": "load_url",
            "browsernavigate": "browser_navigate",
            "navigatebrowser": "browser_navigate",
            "gotourl": "browser_navigate",
            "browserview": "browser_view",
            "viewbrowser": "browser_view",
            "browserrestart": "browser_restart",
            "restartbrowser": "browser_restart",
            "browserclick": "browser_click",
            "clickbrowser": "browser_click",
            "browserinput": "browser_input",
            "inputbrowser": "browser_input",
            "scrollup": "browser_scroll_up",
            "scrolldown": "browser_scroll_down",
            "consoleexec": "browser_console_exec",
            "consoleview": "browser_console_view",
            "call": "run_python", // Generic "call" often means Python execution
            "applypatch": "apply_patch",
            "repobrowserapplypatch": "apply_patch"
        ]

        // Check aliases (case-insensitive, without underscores)
        let simpleName = normalized
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
        if let alias = aliases[simpleName] {
            return alias
        }

        return normalized
    }

    /// Execute a tool by name with given arguments
    /// - Parameters:
    ///   - toolName: Name of the tool to execute
    ///   - arguments: Arguments to pass to the tool
    /// - Returns: Result of tool execution
    func executeTool(name toolName: String, arguments: [String: Any]) async throws -> ToolResult {
        let normalizedName = normalizeToolName(toolName)

        #if DEBUG
        print("[ToolManager] executeTool called:")
        print("[ToolManager]   - Original name: '\(toolName)'")
        print("[ToolManager]   - Normalized name: '\(normalizedName)'")
        print("[ToolManager]   - Arguments keys: \(arguments.keys.joined(separator: ", "))")
        for (key, value) in arguments {
            print("[ToolManager]   - \(key): \(type(of: value)) = \(String(describing: value).prefix(100))")
        }
        #endif

        guard let dockerManager = dockerManager else {
            return ToolResult.failure(error: "Docker manager not configured")
        }

        // Native tools only need workspace configured, not Docker running
        if isNativeTool(normalizedName) {
            guard dockerManager.workspaceHostPath != nil else {
                return ToolResult.failure(error: "Workspace not configured. Please activate agent mode first.")
            }
        } else if isBrowserTool(normalizedName) && dockerManager.useNativeBrowser {
            // Browser tools with native WKWebView don't need Docker
            // Just ensure browser automation is available
        } else {
            // Non-native tools require Docker to be running
            guard dockerManager.containerState == .running else {
                return ToolResult.failure(error: "Docker container is not running. Please activate agent mode first.")
            }
        }

        let searchQueryInfo: (key: String, display: String)? = Self.searchToolNames.contains(normalizedName)
            ? normalizedSearchQuery(from: arguments)
            : nil

        if let duplicateResult = duplicateSearchResultIfNeeded(toolName: normalizedName, queryInfo: searchQueryInfo) {
            return duplicateResult
        }

        guard let tool = ToolRegistry.shared.getTool(name: normalizedName) else {
            print("[ToolManager] Tool not found: '\(toolName)' (normalized: '\(normalizedName)')")
            return ToolResult.failure(error: "Tool not found: \(toolName) (tried: \(normalizedName))")
        }

        isExecuting = true
        let startTime = Date()

        do {
            // Validate arguments
            let toolType = type(of: tool)
            try toolType.validateArguments(arguments)

            // Execute the tool
            let result = try await tool.execute(arguments: arguments, dockerManager: dockerManager)

            // Track execution
            let tracked = TrackedToolResult(
                toolName: normalizedName,
                arguments: arguments,
                result: result
            )
            executionHistory.append(tracked)
            if let queryInfo = searchQueryInfo {
                cacheSearchResult(toolName: normalizedName, queryKey: queryInfo.key, displayQuery: queryInfo.display, result: result)
            }
            lastResult = result

            isExecuting = false
            return result

        } catch {
            isExecuting = false
            let executionTime = Date().timeIntervalSince(startTime)
            let result = ToolResult.failure(from: error, executionTime: executionTime)

            let tracked = TrackedToolResult(
                toolName: toolName,
                arguments: arguments,
                result: result
            )
            executionHistory.append(tracked)
            lastResult = result

            return result
        }
    }

    /// Execute a parsed tool call
    /// - Parameter parsedCall: The parsed tool call from LLM response
    /// - Returns: Tool call record with result
    func execute(parsedCall: ParsedToolCall) async -> ToolCallRecord {
        var record = ToolCallRecord(from: parsedCall)

        let optionalResult: ToolResult? = try? await executeTool(name: parsedCall.tool, arguments: parsedCall.arguments)
        let result = optionalResult ?? ToolResult.failure(error: "Execution failed")

        record.result = ToolResultRecord(from: result)

        return record
    }

    /// Execute multiple tool calls sequentially
    /// - Parameter calls: Array of parsed tool calls
    /// - Returns: Array of tool call records with results
    func executeAll(calls: [ParsedToolCall]) async -> [ToolCallRecord] {
        var records: [ToolCallRecord] = []

        for call in calls {
            let record = await execute(parsedCall: call)
            records.append(record)
        }

        return records
    }

    // MARK: - Tool Discovery

    /// Get all available tool names
    var availableTools: [String] {
        ToolRegistry.shared.toolNames
    }

    /// Check if a tool is available
    func isToolAvailable(_ name: String) -> Bool {
        ToolRegistry.shared.isRegistered(name: name)
    }

    /// Get the system prompt section for all tools
    var toolsSystemPrompt: String {
        ToolRegistry.shared.systemPromptSection
    }

    // MARK: - History Management

    /// Clear execution history
    func clearHistory() {
        executionHistory.removeAll()
        lastResult = nil
        searchResultCache.removeAll()
    }

    /// Get recent execution history
    /// - Parameter limit: Maximum number of entries to return
    /// - Returns: Recent execution history
    func recentHistory(limit: Int = 10) -> [TrackedToolResult] {
        Array(executionHistory.suffix(limit))
    }
}

// MARK: - Tool Result Formatting

extension ToolManager {
    /// Format tool results for injection into LLM conversation
    /// - Parameter records: Tool call records to format
    /// - Returns: Formatted string for LLM context
    static func formatResultsForLLM(_ records: [ToolCallRecord]) -> String {
        guard !records.isEmpty else {
            return ""
        }

        var formatted = "## Tool Execution Results\n\n"

        for record in records {
            formatted += "### \(record.tool)\n"
            formatted += "Arguments: \(record.formattedArguments)\n"

            if let result = record.result {
                if result.success {
                    formatted += "Status: Success\n"
                    formatted += "Output:\n```\n\(result.output ?? "(empty)")\n```\n"

                    // Add tool-specific format instructions
                    if let instruction = Self.toolFormatInstructions[record.tool] {
                        formatted += "\n\(instruction)\n"
                    }
                } else {
                    formatted += "Status: Failed\n"
                    formatted += "Error: \(result.error ?? "Unknown error")\n"

                    // Add helpful hints for common errors
                    if let hint = errorHint(for: result.error, tool: record.tool) {
                        formatted += "💡 Hint: \(hint)\n"
                    }
                }

                if let metadata = result.metadata,
                   let metadataSection = Self.metadataDescription(for: record.tool, metadata: metadata) {
                    formatted += "\(metadataSection)\n"
                }

                formatted += "Execution time: \(String(format: "%.2f", result.executionTime))s\n"
            } else {
                formatted += "Status: Pending\n"
            }

            formatted += "\n"
        }

        return formatted
    }

    /// Generate a continuation prompt based on the tools that were executed
    static func continuationPrompt(for records: [ToolCallRecord]) -> String {
        // Check if any search tools were used
        let searchTools = Set(["perplexity_search", "chatgpt_search", "ai_search", "web_search"])
        let hasSearchTool = records.contains { searchTools.contains($0.tool) }

        if hasSearchTool {
            return "Reply with 3-5 bullet points only. Be extremely concise."
        }

        return "Please continue based on these tool results."
    }

    /// Generate helpful hints for common tool errors
    private static func errorHint(for error: String?, tool: String) -> String? {
        guard let error = error?.lowercased() else { return nil }

        // Missing argument errors
        if error.contains("missing required argument") {
            if error.contains("code") {
                return "run_python requires 'code' and 'intent' arguments. Example: {\"tool\": \"run_python\", \"code\": \"print('hello')\", \"intent\": \"data_processing\"}"
            }
            if error.contains("path") {
                return "This tool requires a 'path' argument. Example: {\"tool\": \"\(tool)\", \"path\": \"filename.txt\"}"
            }
            if error.contains("content") {
                return "write_file requires 'path' and 'content'. Example: {\"tool\": \"write_file\", \"path\": \"file.txt\", \"content\": \"text here\"}"
            }
            return "Check that all required arguments are included in your tool call."
        }

        // Edit file errors
        if error.contains("text not found") || error.contains("old_text") {
            return "The text you're trying to replace doesn't exist in the file. Use native_read_file first to see the actual file content, then use the exact text."
        }

        // File not found errors
        if error.contains("no such file") || error.contains("file not found") || error.contains("does not exist") {
            if tool == "edit_file" || tool == "native_read_file" {
                return "The file doesn't exist. Check the path or create it first with write_file."
            }
            return "File or directory not found. Check the path is correct."
        }

        // Directory errors
        if error.contains("is a directory") {
            return "This path is a directory, not a file. Use list_files or tree to explore directories."
        }

        if error.contains("not a directory") || error.contains("parent directory") {
            return "Create the parent directory first with mkdir before writing files."
        }

        // Intent errors for run_python
        if error.contains("invalid intent") {
            return "run_python intent must be one of: external_api, data_processing, automation"
        }

        // Tool not found
        if error.contains("tool not found") {
            return "Check the tool name spelling. Available: write_file, edit_file, mkdir, native_read_file, list_files, tree, delete_file, run_python, run_node"
        }

        // Node.js specific errors
        if error.contains("node.js is not available") || error.contains("nodenotavailable") {
            return "Node.js is not installed in the container. Run scripts/setup-agent-container.sh --rebuild to install the multi-runtime image."
        }

        return nil
    }

    /// Provide additional metadata context (DOM, structured text, etc.) so the LLM can reason without extra tools
    private static func metadataDescription(for tool: String, metadata: [String: AnyCodableValue]) -> String? {
        var handledKeys: Set<String> = ["screenshot_base64"]
        var sections: [String] = []

        var pageLines: [String] = []
        if let title = metadata["title"]?.value as? String, !title.isEmpty {
            pageLines.append("• Title: \(title)")
            handledKeys.insert("title")
        }
        if let url = metadata["url"]?.value as? String, !url.isEmpty {
            pageLines.append("• URL: \(url)")
            handledKeys.insert("url")
        }
        if !pageLines.isEmpty {
            sections.append("Page info:\n\(pageLines.joined(separator: "\n"))")
        }

        if let structured = metadata["structured_content"]?.value as? String, !structured.isEmpty {
            sections.append("Structured content snapshot:\n```\n\(structured)\n```")
            handledKeys.insert("structured_content")
        }

        if let preview = metadata["text_preview"]?.value as? String, !preview.isEmpty {
            sections.append("Text preview:\n```\n\(preview)\n```")
            handledKeys.insert("text_preview")
        }

        if let sanitized = metadata["sanitized_dom"]?.value as? String, !sanitized.isEmpty {
            sections.append("Sanitized DOM snippet:\n```html\n\(sanitized)\n```")
            handledKeys.insert("sanitized_dom")
        }

        if let elements = metadata["elements"]?.value as? [[String: Any]], !elements.isEmpty {
            let summary = formatElementList(elements, maxCount: 12)
            sections.append("Interactive elements (\(elements.count) total):\n\(summary)")
            handledKeys.insert("elements")
        }

        if let landmarks = metadata["landmarks"]?.value as? [[String: Any]], !landmarks.isEmpty {
            let summary = formatLandmarks(landmarks)
            sections.append("Landmarks:\n\(summary)")
            handledKeys.insert("landmarks")
        }

        if let details = metadata["details"]?.value as? [String: Any], !details.isEmpty {
            if let json = jsonString(from: details) {
                sections.append("Action details:\n```json\n\(json)\n```")
            } else {
                let joined = details.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
                sections.append("Action details: \(joined)")
            }
            handledKeys.insert("details")
        }

        // Include any remaining metadata that wasn't explicitly formatted
        let extras = metadata.filter { !handledKeys.contains($0.key) }
        if !extras.isEmpty {
            var extraValues: [String: Any] = [:]
            for (key, value) in extras {
                extraValues[key] = value.value
            }
            if let json = jsonString(from: extraValues) {
                sections.append("Additional metadata:\n```json\n\(json)\n```")
            } else {
                let fallback = extraValues.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
                sections.append("Additional metadata: \(fallback)")
            }
        }

        return sections.isEmpty ? nil : sections.joined(separator: "\n") + "\n"
    }

    private static func formatElementList(_ elements: [[String: Any]], maxCount: Int) -> String {
        let previews = elements.prefix(maxCount)
        let lines = previews.map { element -> String in
            let index = extractInt(element["index"]) ?? -1
            let tag = (element["tag"] as? String) ?? "?"
            let label = (element["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanLabel = (label?.isEmpty ?? true) ? "—" : label!
            var attributes: [String] = []
            if let role = (element["role"] as? String), !role.isEmpty {
                attributes.append("role=\(role)")
            }
            if let aria = (element["aria_label"] as? String), !aria.isEmpty {
                attributes.append("aria-label=\(aria)")
            }
            if let name = (element["name"] as? String), !name.isEmpty {
                attributes.append("name=\(name)")
            }
            if let placeholder = (element["placeholder"] as? String), !placeholder.isEmpty {
                attributes.append("placeholder=\(placeholder)")
            }
            let x = extractInt(element["x"]) ?? 0
            let y = extractInt(element["y"]) ?? 0
            let attrSuffix = attributes.isEmpty ? "" : " [" + attributes.joined(separator: ", ") + "]"
            return "#\(index) <\(tag)> \(cleanLabel) @ (\(x), \(y))\(attrSuffix)"
        }
        var summary = lines.joined(separator: "\n")
        if elements.count > previews.count {
            summary += "\n…(+\(elements.count - previews.count) more)"
        }
        return summary
    }

    private static func formatLandmarks(_ landmarks: [[String: Any]]) -> String {
        landmarks.prefix(6).map { landmark in
            let type = (landmark["type"] as? String) ?? "unknown"
            let text = (landmark["text"] as? String) ?? ""
            return "\(type.capitalized): \(text)"
        }.joined(separator: "\n")
    }

    private static func extractInt(_ value: Any?) -> Int? {
        if let intValue = value as? Int { return intValue }
        if let doubleValue = value as? Double { return Int(doubleValue) }
        if let stringValue = value as? String, let intValue = Int(stringValue) { return intValue }
        return nil
    }

    private static func jsonString(from dictionary: [String: Any]) -> String? {
        guard !dictionary.isEmpty else { return nil }
        if JSONSerialization.isValidJSONObject(dictionary),
           let data = try? JSONSerialization.data(withJSONObject: dictionary, options: [.prettyPrinted]),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        return nil
    }

    private static func truncateForDisplay(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let index = text.index(text.startIndex, offsetBy: limit)
        return "\(text[..<index])…"
    }
}

// MARK: - Search Deduplication Helpers

private extension ToolManager {
    func normalizedSearchQuery(from arguments: [String: Any]) -> (key: String, display: String)? {
        guard let rawQuery = arguments["query"] as? String else { return nil }
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let condensed = trimmed
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .joined(separator: " ")
        let normalizedKey = condensed.lowercased()
        return (normalizedKey, condensed)
    }

    func duplicateSearchResultIfNeeded(toolName: String, queryInfo: (key: String, display: String)?) -> ToolResult? {
        guard let queryInfo else { return nil }
        cleanupSearchCache()
        guard let cached = searchResultCache[toolName]?[queryInfo.key] else {
            return nil
        }

        if Date().timeIntervalSince(cached.timestamp) <= duplicateSearchWindow {
            let previousOutput = cached.result.output ?? "(empty)"
            let message = """
            Duplicate search skipped: The query "\(cached.query)" already ran moments ago. Reuse these results and provide the final answer now—do NOT call another search tool.

            Previous result:
            \(previousOutput)
            """
            return ToolResult.success(
                output: message,
                metadata: [
                    "duplicate_query": AnyCodableValue(cached.query),
                    "duplicate_tool": AnyCodableValue(toolName)
                ]
            )
        }

        return nil
    }

    func cacheSearchResult(toolName: String, queryKey: String, displayQuery: String, result: ToolResult) {
        guard result.success else { return }
        cleanupSearchCache()
        let cached = CachedSearchResult(result: result, timestamp: Date(), query: displayQuery)
        var toolCache = searchResultCache[toolName] ?? [:]
        toolCache[queryKey] = cached
        searchResultCache[toolName] = toolCache
    }

    func cleanupSearchCache() {
        let cutoff = Date().addingTimeInterval(-duplicateSearchWindow)
        for (tool, entries) in searchResultCache {
            let filtered = entries.filter { $0.value.timestamp >= cutoff }
            if filtered.isEmpty {
                searchResultCache.removeValue(forKey: tool)
            } else {
                searchResultCache[tool] = filtered
            }
        }
    }
}
