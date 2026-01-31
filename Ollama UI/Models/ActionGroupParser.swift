//
//  ActionGroupParser.swift
//  Ollama UI
//
//  Parses LLM content and tool calls into Manus-style action groups
//

import Foundation

// MARK: - Text Summarizer (Manus-style concise output)

/// Utility to convert verbose LLM reasoning into concise, Manus-style descriptions
enum TextSummarizer {

    /// Maximum characters for inline descriptions (Manus-style)
    static let maxInlineLength = 120

    /// Maximum characters for group descriptions
    static let maxGroupDescLength = 150

    /// Patterns that indicate verbose reasoning to filter out
    private static let verbosePatterns: [String] = [
        // Task breakdown patterns
        "The user wants me to",
        "The user is asking",
        "I need to",
        "I should",
        "I will",
        "Let me",
        "First, I'll",
        "Now I need to",
        "Now I will",
        "My task is to",
        "My goal is to",
        // Numbered lists indicators
        "1\\.",
        "2\\.",
        "3\\.",
        // Verbose transitions
        "In order to",
        "To accomplish this",
        "To do this",
        "For this task",
        "Based on the above",
        "As mentioned",
        "As requested"
    ]

    /// Summarize verbose reasoning to concise Manus-style text
    static func summarize(_ text: String, maxLength: Int = maxInlineLength) -> String? {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Return nil if empty
        guard !cleaned.isEmpty else { return nil }

        // Remove markdown formatting
        cleaned = cleaned
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "##", with: "")
            .replacingOccurrences(of: "#", with: "")

        // Filter out verbose patterns by finding first non-verbose sentence
        let sentences = extractSentences(from: cleaned)

        // Find the first "action-oriented" sentence (what was done, not planning)
        var bestSentence: String? = nil
        for sentence in sentences {
            if isActionSentence(sentence) && !isVerboseSentence(sentence) {
                bestSentence = sentence
                break
            }
        }

        // Fallback: use first non-verbose sentence
        if bestSentence == nil {
            bestSentence = sentences.first { !isVerboseSentence($0) }
        }

        // Final fallback: just truncate the original
        guard var result = bestSentence else {
            return truncate(cleaned, to: maxLength)
        }

        // Clean up the result
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)

        // Truncate if needed
        return truncate(result, to: maxLength)
    }

    /// Extract sentences from text
    private static func extractSentences(from text: String) -> [String] {
        // Split on sentence boundaries
        let pattern = "[.!?]\\s+"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return [text]
        }

        var sentences: [String] = []
        var lastEnd = text.startIndex
        let nsText = text as NSString
        let range = NSRange(location: 0, length: nsText.length)

        let matches = regex.matches(in: text, options: [], range: range)
        for match in matches {
            guard let matchRange = Range(match.range, in: text) else { continue }
            let sentence = String(text[lastEnd..<matchRange.upperBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty {
                sentences.append(sentence)
            }
            lastEnd = matchRange.upperBound
        }

        // Add remaining text
        if lastEnd < text.endIndex {
            let remaining = String(text[lastEnd...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !remaining.isEmpty {
                sentences.append(remaining)
            }
        }

        return sentences.isEmpty ? [text] : sentences
    }

    /// Check if sentence is action-oriented (describes what was done)
    private static func isActionSentence(_ sentence: String) -> Bool {
        let lower = sentence.lowercased()
        let actionIndicators = [
            "navigated", "clicked", "found", "created", "wrote", "read",
            "searched", "located", "extracted", "identified", "filtered",
            "opened", "scrolled", "typed", "entered", "selected", "visited"
        ]
        return actionIndicators.contains { lower.contains($0) }
    }

    /// Check if sentence is verbose (planning/reasoning rather than action)
    private static func isVerboseSentence(_ sentence: String) -> Bool {
        let lower = sentence.lowercased()

        // Check for verbose patterns
        for pattern in verbosePatterns {
            if lower.contains(pattern.lowercased()) {
                return true
            }
        }

        // Check for numbered list start (1., 2., etc.)
        if let _ = sentence.range(of: "^\\s*\\d+\\.", options: .regularExpression) {
            return true
        }

        // Check for excessive colons (often indicates breakdown)
        if sentence.filter({ $0 == ":" }).count > 2 {
            return true
        }

        return false
    }

    /// Truncate text with ellipsis
    private static func truncate(_ text: String, to maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        let truncated = String(text.prefix(maxLength - 3))
        // Try to break at word boundary
        if let lastSpace = truncated.lastIndex(of: " ") {
            return String(truncated[..<lastSpace]) + "…"
        }
        return truncated + "…"
    }
}

struct ActionGroupParser {

    // MARK: - Main Entry Point

    /// Parse message content and tool calls into action groups
    /// Strategies:
    /// 1. Look for **Action:** markers from LLM (primary)
    /// 2. Look for **Objective N:** or **Step N:** patterns (fallback)
    /// 3. Infer from paragraphs preceding tool calls (fallback)
    /// 4. Fall back to semantic grouping by tool type
    static func parseGroups(
        from content: String,
        toolCalls: [ToolCallRecord]
    ) -> [ActionGroup] {
        guard !toolCalls.isEmpty else { return [] }

        // Strategy 1: Explicit **Action:** markers
        if let groups = parseActionMarkers(from: content, toolCalls: toolCalls), !groups.isEmpty {
            return groups
        }

        // Strategy 2: Explicit **Objective/Step:** markers
        if let groups = parseObjectiveMarkers(from: content, toolCalls: toolCalls), !groups.isEmpty {
            return groups
        }

        // Strategy 3: Paragraph-based grouping
        if let groups = parseParagraphGroups(from: content, toolCalls: toolCalls), !groups.isEmpty {
            return groups
        }

        // Strategy 4: Semantic inference (single group with all tools)
        return [createFallbackGroup(from: content, toolCalls: toolCalls)]
    }

    // MARK: - Strategy 1: **Action:** Markers

    private static func parseActionMarkers(
        from content: String,
        toolCalls: [ToolCallRecord]
    ) -> [ActionGroup]? {
        // Pattern: **Action: header text**
        guard let regex = try? NSRegularExpression(
            pattern: #"\*\*Action:\s*(.+?)\*\*"#,
            options: [.caseInsensitive]
        ) else { return nil }

        let nsContent = content as NSString
        let fullRange = NSRange(location: 0, length: nsContent.length)
        let matches = regex.matches(in: content, options: [], range: fullRange)

        guard !matches.isEmpty else { return nil }

        return buildGroupsFromMatches(
            matches: matches,
            content: content,
            toolCalls: toolCalls
        )
    }

    // MARK: - Strategy 2: **Objective/Step:** Markers

    private static func parseObjectiveMarkers(
        from content: String,
        toolCalls: [ToolCallRecord]
    ) -> [ActionGroup]? {
        let patterns = [
            #"\*\*(?:Objective|Step)\s*\d*[:\.]?\s*(.+?)\*\*"#,
            #"##\s*(?:Objective|Step)?\s*\d*[:\.]?\s*(.+)"#,
            #"###\s*\d+\.\s*(.+)"#
        ]

        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let nsContent = content as NSString
            let fullRange = NSRange(location: 0, length: nsContent.length)
            let matches = regex.matches(in: content, options: [], range: fullRange)

            if !matches.isEmpty {
                return buildGroupsFromMatches(
                    matches: matches,
                    content: content,
                    toolCalls: toolCalls
                )
            }
        }

        return nil
    }

    // MARK: - Strategy 3: Paragraph-Based

    private static func parseParagraphGroups(
        from content: String,
        toolCalls: [ToolCallRecord]
    ) -> [ActionGroup]? {
        // Split by double newlines and filter out code blocks
        let paragraphs = content
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { para in
                !para.isEmpty &&
                !para.hasPrefix("```") &&
                !para.hasPrefix("{") &&
                !para.hasPrefix("<tool_call>")
            }

        guard paragraphs.count >= 2 else { return nil }

        var groups: [ActionGroup] = []
        var remainingTools = toolCalls

        for paragraph in paragraphs {
            // Find tools mentioned or implied in this paragraph
            var paragraphActions: [ActionItem] = []
            var toolsToRemove: [Int] = []

            for (index, tool) in remainingTools.enumerated() {
                if paragraphMentionsTool(paragraph, tool: tool) {
                    paragraphActions.append(ActionItem(
                        toolCall: tool,
                        description: nil
                    ))
                    toolsToRemove.append(index)
                }
            }

            // Remove matched tools (in reverse order to preserve indices)
            for index in toolsToRemove.reversed() {
                remainingTools.remove(at: index)
            }

            if !paragraphActions.isEmpty {
                let header = extractHeaderFromParagraph(paragraph)
                groups.append(ActionGroup(
                    header: header,
                    description: paragraph.count > header.count + 10 ? paragraph : nil,
                    actions: paragraphActions
                ))
            }
        }

        // Add remaining tools to last group or create new one
        if !remainingTools.isEmpty {
            let actions = remainingTools.map { ActionItem(toolCall: $0, description: nil) }

            if var lastGroup = groups.popLast() {
                lastGroup.actions.append(contentsOf: actions)
                groups.append(lastGroup)
            } else {
                groups.append(ActionGroup(
                    header: inferHeader(from: content, toolCalls: remainingTools),
                    actions: actions
                ))
            }
        }

        return groups.isEmpty ? nil : groups
    }

    // MARK: - Helper: Build Groups from Regex Matches

    private static func buildGroupsFromMatches(
        matches: [NSTextCheckingResult],
        content: String,
        toolCalls: [ToolCallRecord]
    ) -> [ActionGroup] {
        var groups: [ActionGroup] = []
        var usedToolIndices = Set<Int>()
        let nsContent = content as NSString

        for (i, match) in matches.enumerated() {
            guard let titleRange = Range(match.range(at: 1), in: content) else { continue }
            let header = String(content[titleRange]).trimmingCharacters(in: .whitespaces)

            // Determine section bounds
            let sectionStart = match.range.location + match.range.length
            let sectionEnd = (i + 1 < matches.count)
                ? matches[i + 1].range.location
                : nsContent.length

            // Extract section content
            let sectionRange = NSRange(location: sectionStart, length: max(0, sectionEnd - sectionStart))
            let sectionContent = nsContent.substring(with: sectionRange)

            // Extract description (text before tool_call block)
            let description = extractDescription(from: sectionContent)

            // Find tool calls in this section
            var sectionActions: [ActionItem] = []
            for (j, toolCall) in toolCalls.enumerated() {
                guard !usedToolIndices.contains(j) else { continue }

                // Check if this tool call appears in this section
                if sectionContainsToolCall(sectionContent, toolCall: toolCall, allToolCalls: toolCalls, index: j) {
                    let actionDesc = extractActionDescription(before: toolCall, in: sectionContent)
                    sectionActions.append(ActionItem(
                        toolCall: toolCall,
                        description: actionDesc
                    ))
                    usedToolIndices.insert(j)
                }
            }

            // Only create group if it has actions, or if it's explicitly marked
            if !sectionActions.isEmpty || !header.isEmpty {
                groups.append(ActionGroup(
                    header: header,
                    description: description,
                    actions: sectionActions
                ))
            }
        }

        // Assign remaining tool calls to last group or create new one
        let remainingTools = toolCalls.enumerated()
            .filter { !usedToolIndices.contains($0.offset) }
            .map { $0.element }

        if !remainingTools.isEmpty {
            let actions = remainingTools.map { ActionItem(toolCall: $0, description: nil) }

            if var lastGroup = groups.popLast() {
                lastGroup.actions.append(contentsOf: actions)
                groups.append(lastGroup)
            } else {
                groups.append(ActionGroup(
                    header: inferHeader(from: content, toolCalls: remainingTools),
                    actions: actions
                ))
            }
        }

        return groups
    }

    // MARK: - Fallback Group

    private static func createFallbackGroup(
        from content: String,
        toolCalls: [ToolCallRecord]
    ) -> ActionGroup {
        let actions = toolCalls.map { ActionItem(toolCall: $0, description: nil) }
        return ActionGroup(
            header: inferHeader(from: content, toolCalls: toolCalls),
            actions: actions
        )
    }

    // MARK: - Helper Functions

    private static func sectionContainsToolCall(
        _ sectionContent: String,
        toolCall: ToolCallRecord,
        allToolCalls: [ToolCallRecord],
        index: Int
    ) -> Bool {
        // Check if section contains tool_call block
        let hasToolCallBlock = sectionContent.contains("```tool_call") ||
                               sectionContent.contains("<tool_call>")

        if hasToolCallBlock {
            // Check if this specific tool is mentioned
            if let toolId = toolCall.identifier, sectionContent.contains(toolId) {
                return true
            }
            if sectionContent.lowercased().contains(toolCall.tool.lowercased()) {
                return true
            }
            // If there's only one tool_call in section, assign it
            let toolCallCount = sectionContent.components(separatedBy: "tool_call").count - 1
            if toolCallCount == 1 {
                return true
            }
        }

        return false
    }

    private static func extractDescription(from sectionContent: String) -> String? {
        var text = sectionContent

        // Get text before first tool_call block
        if let toolCallStart = text.range(of: "```tool_call") {
            text = String(text[..<toolCallStart.lowerBound])
        }
        if let xmlStart = text.range(of: "<tool_call>") {
            text = String(text[..<xmlStart.lowerBound])
        }

        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Filter out empty or very short descriptions
        guard text.count > 5 else { return nil }

        // Use TextSummarizer to get concise, Manus-style description
        return TextSummarizer.summarize(text, maxLength: TextSummarizer.maxGroupDescLength)
    }

    private static func extractActionDescription(before tool: ToolCallRecord, in content: String) -> String? {
        // Look for text immediately before tool call marker
        guard let toolName = tool.identifier ?? Optional(tool.tool) else { return nil }

        // Find the tool mention or tool_call block
        var searchText = content
        if let toolRange = content.range(of: toolName) {
            searchText = String(content[..<toolRange.lowerBound])
        } else if let blockRange = content.range(of: "```tool_call") {
            searchText = String(content[..<blockRange.lowerBound])
        }

        let lines = searchText.components(separatedBy: .newlines).reversed()

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty &&
               !trimmed.hasPrefix("```") &&
               !trimmed.hasPrefix("{") &&
               !trimmed.hasPrefix("**Action") {
                // Use TextSummarizer to filter verbose reasoning
                return TextSummarizer.summarize(trimmed, maxLength: TextSummarizer.maxInlineLength)
            }
        }

        return nil
    }

    private static func paragraphMentionsTool(_ paragraph: String, tool: ToolCallRecord) -> Bool {
        let lower = paragraph.lowercased()

        // Check for tool name
        if lower.contains(tool.tool.lowercased()) {
            return true
        }

        // Check for path/url arguments
        if let path = tool.arguments["path"]?.value as? String {
            if lower.contains(path.lowercased()) || lower.contains((path as NSString).lastPathComponent.lowercased()) {
                return true
            }
        }
        if let url = tool.arguments["url"]?.value as? String {
            if lower.contains(url.lowercased()) {
                return true
            }
        }

        return false
    }

    private static func extractHeaderFromParagraph(_ paragraph: String) -> String {
        let firstLine = paragraph.components(separatedBy: .newlines).first ?? paragraph
        var header = firstLine
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "##", with: "")
            .replacingOccurrences(of: "#", with: "")
            .trimmingCharacters(in: .whitespaces)

        if header.count > 60 {
            header = String(header.prefix(57)) + "..."
        }

        return header.isEmpty ? "Working on task" : header
    }

    private static func inferHeader(from content: String, toolCalls: [ToolCallRecord]) -> String {
        // Try to extract from content first
        let firstSentence = content
            .components(separatedBy: CharacterSet(charactersIn: ".!?\n"))
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "*", with: "")

        if let sentence = firstSentence, sentence.count > 10 && sentence.count < 80 {
            return sentence
        }

        // Infer from first tool call
        if let firstTool = toolCalls.first {
            return inferHeaderFromToolCall(firstTool)
        }

        return "Working on task"
    }

    private static func inferHeaderFromToolCall(_ tool: ToolCallRecord) -> String {
        let toolName = tool.tool.lowercased()

        // Browser actions
        if toolName.contains("navigate") {
            if let url = tool.arguments["url"]?.value as? String {
                return "Visit \(extractDomain(from: url))"
            }
            return "Navigate to page"
        }

        if toolName.contains("click") {
            return "Interact with page element"
        }

        if toolName.contains("scroll") {
            return "Scroll page"
        }

        if toolName.contains("input") || toolName.contains("type") {
            return "Enter text"
        }

        // File operations
        if toolName.contains("write_file") || toolName.contains("create") {
            if let path = tool.arguments["path"]?.value as? String {
                return "Create \((path as NSString).lastPathComponent)"
            }
            return "Create file"
        }

        if toolName.contains("read") {
            if let path = tool.arguments["path"]?.value as? String {
                return "Read \((path as NSString).lastPathComponent)"
            }
            return "Read file"
        }

        if toolName.contains("edit") {
            if let path = tool.arguments["path"]?.value as? String {
                return "Edit \((path as NSString).lastPathComponent)"
            }
            return "Edit file"
        }

        // Search
        if toolName.contains("search") {
            if let query = tool.arguments["query"]?.value as? String {
                let shortQuery = query.count > 30 ? String(query.prefix(27)) + "..." : query
                return "Search for \(shortQuery)"
            }
            return "Search the web"
        }

        // Python
        if toolName.contains("python") || toolName.contains("run_python") {
            if let intent = tool.arguments["intent"]?.value as? String {
                return "Run Python: \(intent)"
            }
            return "Execute Python code"
        }

        return "Execute \(tool.tool)"
    }

    private static func extractDomain(from url: String) -> String {
        guard let urlObj = URL(string: url), let host = urlObj.host else {
            return url.count > 30 ? String(url.prefix(27)) + "..." : url
        }
        return host.replacingOccurrences(of: "www.", with: "")
    }
}
