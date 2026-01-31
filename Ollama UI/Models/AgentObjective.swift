//
//  AgentObjective.swift
//  Ollama UI
//
//  Manus-style objective model that groups tool calls under high-level goals
//

import Foundation

/// Status of an objective in the agent workflow
enum ObjectiveStatus: String, Codable {
    case pending
    case inProgress
    case completed
    case failed

    var icon: String {
        switch self {
        case .pending: return "circle"
        case .inProgress: return "circle.dotted"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        }
    }

    var color: String {
        switch self {
        case .pending: return "secondary"
        case .inProgress: return "blue"
        case .completed: return "gray"
        case .failed: return "red"
        }
    }
}

/// A high-level objective that groups related tool calls (Manus-style)
struct AgentObjective: Identifiable, Codable {
    let id: UUID
    var title: String
    var description: String?
    var toolCalls: [ToolCallRecord]
    var status: ObjectiveStatus
    var timestamp: Date

    // Not persisted - UI state
    var isExpanded: Bool = true

    enum CodingKeys: String, CodingKey {
        case id, title, description, toolCalls, status, timestamp
    }

    init(
        id: UUID = UUID(),
        title: String,
        description: String? = nil,
        toolCalls: [ToolCallRecord] = [],
        status: ObjectiveStatus = .pending,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.toolCalls = toolCalls
        self.status = status
        self.timestamp = timestamp
    }

    /// Compute status from tool call results
    var computedStatus: ObjectiveStatus {
        guard !toolCalls.isEmpty else { return .pending }

        let hasFailure = toolCalls.contains { $0.result?.success == false }
        if hasFailure { return .failed }

        let allComplete = toolCalls.allSatisfy { $0.result != nil }
        if allComplete { return .completed }

        let hasInProgress = toolCalls.contains { $0.result == nil }
        if hasInProgress { return .inProgress }

        return .pending
    }

    /// Progress as fraction (0.0 - 1.0)
    var progress: Double {
        guard !toolCalls.isEmpty else { return 0.0 }
        let completed = toolCalls.filter { $0.result != nil }.count
        return Double(completed) / Double(toolCalls.count)
    }

    /// Formatted timestamp for display
    var formattedTime: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: timestamp)
    }
}

// MARK: - Objective Parsing

extension AgentObjective {

    /// Parse objectives from LLM content and tool calls
    /// Strategy:
    /// 1. Look for explicit objective markers ("**Objective:", "## Step", etc.)
    /// 2. Split content by double newlines
    /// 3. Associate tool calls with preceding text segments
    static func parseObjectives(
        from content: String,
        toolCalls: [ToolCallRecord]
    ) -> [AgentObjective] {
        // If no tool calls, return empty
        guard !toolCalls.isEmpty else { return [] }

        // Try explicit objective markers first
        if let objectives = parseExplicitObjectives(from: content, toolCalls: toolCalls) {
            return objectives
        }

        // Fall back to segment-based parsing
        return parseSegmentedObjectives(from: content, toolCalls: toolCalls)
    }

    /// Parse when LLM uses explicit objective markers
    private static func parseExplicitObjectives(
        from content: String,
        toolCalls: [ToolCallRecord]
    ) -> [AgentObjective]? {
        // Patterns for explicit objective markers
        let patterns = [
            "\\*\\*Objective \\d+:\\s*(.+?)\\*\\*",
            "## Step \\d+:\\s*(.+)",
            "### \\d+\\.\\s*(.+)",
            "\\*\\*Step \\d+:\\s*(.+?)\\*\\*"
        ]

        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                let range = NSRange(content.startIndex..., in: content)
                let matches = regex.matches(in: content, options: [], range: range)

                if matches.count >= 2 {
                    return parseWithRegex(regex, content: content, toolCalls: toolCalls)
                }
            }
        }

        return nil
    }

    /// Parse content using a regex pattern
    private static func parseWithRegex(
        _ regex: NSRegularExpression,
        content: String,
        toolCalls: [ToolCallRecord]
    ) -> [AgentObjective] {
        let range = NSRange(content.startIndex..., in: content)
        let matches = regex.matches(in: content, options: [], range: range)

        var objectives: [AgentObjective] = []
        var usedToolIndices = Set<Int>()

        for (i, match) in matches.enumerated() {
            guard let titleRange = Range(match.range(at: 1), in: content) else { continue }
            let title = String(content[titleRange]).trimmingCharacters(in: .whitespaces)

            // Get the content range for this objective (from this match to next match or end)
            let startIndex = match.range.location
            let endIndex = (i + 1 < matches.count)
                ? matches[i + 1].range.location
                : content.count

            // Extract description (text after title, before tool calls)
            let sectionRange = NSRange(location: match.range.location + match.range.length,
                                       length: endIndex - match.range.location - match.range.length)
            var description: String? = nil
            if let descRange = Range(sectionRange, in: content) {
                let sectionContent = String(content[descRange])
                // Get text before first tool_call block
                if let toolCallStart = sectionContent.range(of: "```tool_call") {
                    description = String(sectionContent[..<toolCallStart.lowerBound])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    description = sectionContent.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if description?.isEmpty == true { description = nil }
            }

            // Find tool calls that belong to this section
            var sectionToolCalls: [ToolCallRecord] = []
            for (j, toolCall) in toolCalls.enumerated() {
                if usedToolIndices.contains(j) { continue }

                // Check if tool call appears in this section
                let toolId = toolCall.identifier ?? toolCall.tool
                let sectionContent = (Range(NSRange(location: startIndex, length: endIndex - startIndex), in: content))
                    .map { String(content[$0]) } ?? ""

                if sectionContent.contains(toolId) || sectionContent.contains(toolCall.tool) {
                    sectionToolCalls.append(toolCall)
                    usedToolIndices.insert(j)
                }
            }

            // If no tool calls found by matching, assign remaining ones proportionally
            if sectionToolCalls.isEmpty && i == matches.count - 1 {
                // Last objective gets remaining tool calls
                for (j, toolCall) in toolCalls.enumerated() {
                    if !usedToolIndices.contains(j) {
                        sectionToolCalls.append(toolCall)
                        usedToolIndices.insert(j)
                    }
                }
            }

            let objective = AgentObjective(
                title: title,
                description: description,
                toolCalls: sectionToolCalls
            )
            objectives.append(objective)
        }

        // Assign any remaining tool calls to last objective
        if !objectives.isEmpty {
            var lastObjective = objectives.removeLast()
            for (j, toolCall) in toolCalls.enumerated() {
                if !usedToolIndices.contains(j) {
                    lastObjective.toolCalls.append(toolCall)
                }
            }
            objectives.append(lastObjective)
        }

        return objectives
    }

    /// Parse by splitting content into segments
    private static func parseSegmentedObjectives(
        from content: String,
        toolCalls: [ToolCallRecord]
    ) -> [AgentObjective] {
        // Split by double newlines or markdown headers
        let segments = content.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("```") }

        // If only one segment or few segments, create single objective
        if segments.count <= 1 {
            let title = inferTitle(from: content, toolCalls: toolCalls)
            return [AgentObjective(
                title: title,
                description: extractDescription(from: content),
                toolCalls: toolCalls
            )]
        }

        // Group tool calls by their position in content
        var objectives: [AgentObjective] = []
        var remainingTools = toolCalls

        for segment in segments {
            // Skip if segment looks like code
            if segment.hasPrefix("```") || segment.hasPrefix("{") { continue }

            // Find tools mentioned in this segment
            var segmentTools: [ToolCallRecord] = []
            remainingTools = remainingTools.filter { tool in
                let toolId = tool.identifier ?? tool.tool
                if segment.contains(toolId) || segment.contains(tool.tool) {
                    segmentTools.append(tool)
                    return false
                }
                return true
            }

            // Only create objective if we have tools or it's descriptive
            if !segmentTools.isEmpty || segment.count > 50 {
                let title = inferTitleFromSegment(segment)
                let description = segment.count > title.count + 10 ? segment : nil

                objectives.append(AgentObjective(
                    title: title,
                    description: description,
                    toolCalls: segmentTools
                ))
            }
        }

        // If no objectives created, fall back to single objective
        if objectives.isEmpty {
            return [AgentObjective(
                title: inferTitle(from: content, toolCalls: toolCalls),
                description: extractDescription(from: content),
                toolCalls: toolCalls
            )]
        }

        // Assign remaining tools to last objective
        if !remainingTools.isEmpty && !objectives.isEmpty {
            objectives[objectives.count - 1].toolCalls.append(contentsOf: remainingTools)
        }

        return objectives
    }

    /// Infer title from segment
    private static func inferTitleFromSegment(_ segment: String) -> String {
        // Get first sentence
        let firstLine = segment.components(separatedBy: .newlines).first ?? segment

        // Remove markdown formatting
        var title = firstLine
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "##", with: "")
            .replacingOccurrences(of: "#", with: "")
            .trimmingCharacters(in: .whitespaces)

        // Truncate if too long
        if title.count > 60 {
            let endIndex = title.index(title.startIndex, offsetBy: 57)
            title = String(title[..<endIndex]) + "..."
        }

        return title.isEmpty ? "Working on task" : title
    }

    /// Extract description from content
    private static func extractDescription(from content: String) -> String? {
        // Remove tool_call blocks
        var cleaned = content
        while let start = cleaned.range(of: "```tool_call"),
              let end = cleaned.range(of: "```", range: start.upperBound..<cleaned.endIndex) {
            // Use half-open range (..<) instead of closed range (...) to avoid crash
            // when end.upperBound equals endIndex
            cleaned.removeSubrange(start.lowerBound..<end.upperBound)
        }

        let description = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return description.isEmpty ? nil : description
    }

    /// Infer title using TaskTitleInference (existing logic)
    private static func inferTitle(from content: String, toolCalls: [ToolCallRecord]) -> String {
        return TaskTitleInference.inferTitle(from: content, toolCalls: toolCalls)
    }
}
