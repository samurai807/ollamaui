//
//  MessageView.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 9/8/25.
//

import SwiftUI

struct MessageView: View {
    let message: Message
    let isEditing: Bool
    @Binding var editingText: String
    let onEdit: () -> Void
    let onRegenerate: () -> Void
    let onCopy: () -> Void
    let onBranch: (() -> Void)?
    var onFileSelect: ((String) -> Void)? = nil
    var onFileOpen: ((String) -> Void)? = nil

    @State private var isHovering = false
    @State private var showThinking = false
    @State private var appearAnimationDone = false
    @Environment(\.colorScheme) private var colorScheme

    private var avatarColor: Color {
        message.role == .user ? .blue : .purple
    }

    private var accentColor: Color {
        message.role == .assistant
            ? Color(red: 0.78, green: 0.63, blue: 1.0)
            : Color(red: 0.45, green: 0.72, blue: 1.0)
    }

    private var metadataColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.55) : Color.black.opacity(0.45)
    }

    private var cardBorderColor: Color {
        colorScheme == .dark ? Color.white : Color.black
    }

    private var identityIcon: String {
        message.role == .user ? "person" : "sparkles"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            avatarView

            VStack(alignment: .leading, spacing: 14) {
                header

                if isEditing {
                    TextEditor(text: $editingText)
                        .font(.system(size: 14))
                        .frame(minHeight: 60)
                        .padding(10)
                        .background(Color(NSColor.controlBackgroundColor))
                        .cornerRadius(10)
                } else {
                    contentStack
                }

                if !message.isStreaming {
                    metadataRow
                }
            }
            .padding(18)
            .manusCardStyle(message.role == .assistant ? .assistant : .user)
            .scaleEffect(isHovering ? 1.01 : 1.0)
            .animation(.easeInOut(duration: 0.15), value: isHovering)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
        .onAppear {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.7).delay(0.1)) {
                appearAnimationDone = true
            }
        }
    }

    private var avatarView: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [avatarColor.opacity(0.8), avatarColor.opacity(0.5)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 40, height: 40)
                .shadow(color: avatarColor.opacity(0.35), radius: 6, x: 0, y: 4)

            Image(systemName: message.role == .user ? "person.fill" : "sparkles")
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(.white)
        }
        .scaleEffect(appearAnimationDone ? 1.0 : 0.5)
        .opacity(appearAnimationDone ? 1.0 : 0)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            identityBadge

            if message.isStreaming {
                ManusCapsuleLabel(
                    text: "Thinking...",
                    icon: "waveform.path.ecg",
                    tint: Color.green.opacity(0.6)
                )
            } else if let count = message.toolCalls?.count, count > 0 {
                ManusCapsuleLabel(
                    text: "\(count) tool\(count == 1 ? "" : "s")",
                    icon: "hammer.fill",
                    tint: Color.blue.opacity(0.5)
                )
            }

            Spacer()

            if isHovering && !message.isStreaming {
                HStack(spacing: 6) {
                    MessageActionButton(icon: "doc.on.doc", help: "Copy", action: onCopy)

                    if message.role == .user {
                        MessageActionButton(icon: "pencil", help: "Edit", action: onEdit)
                    }

                    if message.role == .assistant {
                        MessageActionButton(icon: "arrow.clockwise", help: "Regenerate", action: onRegenerate)
                    }

                    if let onBranch = onBranch {
                        MessageActionButton(icon: "arrow.branch", help: "Branch", action: onBranch)
                    }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }
        }
    }

    private var identityBadge: some View {
        HStack(spacing: 6) {
            Image(systemName: identityIcon)
                .font(.system(size: 12, weight: .semibold))
            Text(message.role == .user ? "You" : "Assistant")
                .font(.system(size: 12, weight: .semibold))
        }
        .foregroundColor(accentColor)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            Capsule(style: .continuous)
                .fill(accentColor.opacity(0.12))
        )
    }

    @ViewBuilder
    private var contentStack: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Show attached images if present
            if let images = message.images, !images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(images.enumerated()), id: \.offset) { _, imageData in
                            if let nsImage = NSImage(data: imageData) {
                                Image(nsImage: nsImage)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(maxHeight: 220)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(cardBorderColor.opacity(0.5), lineWidth: 0.8)
                                    )
                            }
                        }
                    }
                    .padding(10)
                }
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(cardBorderColor.opacity(colorScheme == .dark ? 0.1 : 0.2))
                )
            }

            if message.role == .assistant,
               let thinking = message.thinking,
               !thinking.isEmpty {
                ManusThinkingDisclosure(text: thinking, isExpanded: $showThinking)
            }

            // Priority: Action Groups > Objectives > Interleaved Segments
            if message.shouldUseActionGroups {
                ActionGroupListView(
                    groups: message.actionGroups,
                    onFileSelect: onFileSelect,
                    onFileOpen: onFileOpen
                )
            } else if message.shouldUseObjectiveRendering {
                ObjectiveListView(
                    objectives: message.objectives,
                    onFileSelect: onFileSelect
                )
            } else {
                InterleavedMessageContent(
                    segments: message.interleavedSegments,
                    onFileSelect: onFileSelect
                )
            }
        }
    }

    private var metadataRow: some View {
        HStack(spacing: 14) {
            Label {
                Text(message.timestamp, style: .time)
            } icon: {
                Image(systemName: "clock")
            }
            .font(.system(size: 11))
            .foregroundStyle(metadataColor)

            if let tokensIn = message.tokensIn {
                Label("\(tokensIn) in", systemImage: "arrow.down.to.line.compact")
                    .font(.system(size: 11))
                    .foregroundStyle(metadataColor)
            }

            if let tokensOut = message.tokensOut {
                Label("\(tokensOut) out", systemImage: "arrow.up.to.line.compact")
                    .font(.system(size: 11))
                    .foregroundStyle(metadataColor)
            }

            if let latency = message.latencyMs {
                Label("\(latency)ms", systemImage: "bolt.badge.clock")
                    .font(.system(size: 11))
                    .foregroundStyle(metadataColor)
            }
        }
    }
}

@MainActor
extension Message {
    private var displayMetadata: MessageDisplayCache.Entry {
        MessageDisplayCache.shared.metadata(for: self)
    }

    /// Parse message into Manus-style objectives (groups tool calls under high-level goals)
    var objectives: [AgentObjective] {
        displayMetadata.objectives
    }

    /// Whether this message should use objective-based rendering
    /// Use objectives when there are multiple tool calls or explicit objective markers
    var shouldUseObjectiveRendering: Bool {
        displayMetadata.shouldUseObjectives
    }

    /// Parse message into action groups (Manus-style collapsible groups)
    var actionGroups: [ActionGroup] {
        displayMetadata.actionGroups
    }

    /// Whether this message should use action group rendering
    /// Prioritized over objective rendering when **Action:** markers are present
    var shouldUseActionGroups: Bool {
        displayMetadata.shouldUseActionGroups
    }

    /// Messages that should be completely hidden from the chat transcript
    var shouldHideFromTranscript: Bool {
        // Hide streaming messages (they're displayed via StreamingMessageView)
        if isStreaming {
            return true
        }
        // Hide tool results messages (synthetic messages sent back to the model)
        if role == .user && content.hasPrefix("[Tool Results]") {
            return true
        }
        // Hide empty user messages
        if role == .user && content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        // Hide assistant messages ONLY if they have no content AND no tool calls
        // (messages with tool calls should show even if content is empty)
        if role == .assistant {
            let hasContent = !cleanedContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasToolCalls = !(toolCalls ?? []).isEmpty
            if !hasContent && !hasToolCalls {
                return true
            }
        }
        return false
    }

    /// UI helper for filtering which tool calls should appear in transcript bubbles
    var displayableToolCalls: [ToolCallRecord] {
        (toolCalls ?? []).filter { $0.shouldDisplayInTranscript }
    }

    /// Content with tool_call code blocks stripped out (for clean UI display)
    var cleanedContent: String {
        displayMetadata.cleanedContent
    }

    /// Parse content into interleaved segments of text and tool calls (Manus-style)
    var interleavedSegments: [InterleavedSegment] {
        displayMetadata.interleavedSegments
    }
}

fileprivate enum MessageRegex {
    // Markdown code block format: ```tool_call ... ``` (properly closed)
    static let toolCallCleanup = Self.make("```tool_call\\s*\\n[\\s\\S]*?\\n```")
    static let toolCallExtraction = Self.make("```tool_call\\s*\\n([\\s\\S]*?)\\n```")

    // Unclosed markdown code blocks: ```tool_call { JSON } (with or without closing ```)
    // Fix: Use [^`]+ to match any non-backtick chars (JSON won't have backticks)
    // This avoids nested brace matching issues entirely
    static let markdownToolCallUnclosedCleanup = Self.make("```tool_call[^`]+(?:```)?")
    static let markdownToolCallUnclosedExtraction = Self.make("```tool_call\\s*\\n?([^`]+)(?:```)?")

    // XML tag format: <tool_call>...</tool_call> (with closing tag)
    static let xmlToolCallCleanup = Self.make("<tool_call>[\\s\\S]*?</tool_call>")
    static let xmlToolCallExtraction = Self.make("<tool_call>([\\s\\S]*?)</tool_call>")

    // Handle unclosed <tool_call> tags (model outputs without closing tag)
    // Fix: Match everything until </tool_call> or end of content (JSON won't have < except in strings)
    static let xmlToolCallUnclosedCleanup = Self.make("<tool_call>[^<]+(?:</tool_call>)?")
    static let xmlToolCallUnclosedExtraction = Self.make("<tool_call>\\s*([^<]+)(?:</tool_call>)?")

    static let excessNewlines = Self.make("\n\n\n+")

    private static func make(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [])
    }
}

@MainActor
final class MessageDisplayCache {
    struct Entry {
        let signature: Int
        let cleanedContent: String
        let interleavedSegments: [InterleavedSegment]
        let objectives: [AgentObjective]
        let actionGroups: [ActionGroup]      // NEW: Manus-style action groups
        let shouldUseObjectives: Bool
        let shouldUseActionGroups: Bool      // NEW: Flag to use action groups
    }

    static let shared = MessageDisplayCache()

    private var cache: [UUID: Entry] = [:]
    private var usageOrder: [UUID] = []
    private let maxEntries = 200

    func metadata(for message: Message) -> Entry {
        let tools = message.displayableToolCalls
        let signature = Self.signature(for: message, tools: tools)
        if let cached = cache[message.id], cached.signature == signature {
            return cached
        }

        let cleaned = Self.cleanedContent(from: message.content)
        let segments = Self.buildSegments(for: message, cleanedContent: cleaned, tools: tools)
        let objectives = tools.isEmpty ? [] : AgentObjective.parseObjectives(from: message.content, toolCalls: tools)

        // NEW: Parse action groups
        let actionGroups = tools.isEmpty ? [] : ActionGroupParser.parseGroups(from: message.content, toolCalls: tools)

        let shouldUseObjectives = Self.shouldUseObjectives(for: message, tools: tools)

        // NEW: Determine if action groups should be used
        let shouldUseActionGroups = Self.shouldUseActionGroups(for: message, tools: tools, actionGroups: actionGroups)

        let entry = Entry(
            signature: signature,
            cleanedContent: cleaned,
            interleavedSegments: segments,
            objectives: objectives,
            actionGroups: actionGroups,
            shouldUseObjectives: shouldUseObjectives,
            shouldUseActionGroups: shouldUseActionGroups
        )
        cache[message.id] = entry
        updateUsage(for: message.id)
        return entry
    }

    func clear() {
        cache.removeAll()
        usageOrder.removeAll()
    }

    private static func signature(for message: Message, tools: [ToolCallRecord]) -> Int {
        var hasher = Hasher()
        hasher.combine(message.content)
        hasher.combine(message.thinking ?? "")
        hasher.combine(tools.count)
        if let lastTool = tools.last {
            hasher.combine(lastTool.id)
        }
        return hasher.finalize()
    }

    private static func cleanedContent(from content: String) -> String {
        var cleaned = content

        // Order matters: try most specific patterns first
        // Remove markdown code block format: ```tool_call ... ``` (properly closed)
        if let markdownRegex = MessageRegex.toolCallCleanup {
            let range = NSRange(cleaned.startIndex..., in: cleaned)
            cleaned = markdownRegex.stringByReplacingMatches(
                in: cleaned,
                options: [],
                range: range,
                withTemplate: ""
            )
        }

        // NEW: Remove unclosed markdown code blocks: ```tool_call { JSON } (without closing ```)
        if let markdownUnclosedRegex = MessageRegex.markdownToolCallUnclosedCleanup {
            let range = NSRange(cleaned.startIndex..., in: cleaned)
            cleaned = markdownUnclosedRegex.stringByReplacingMatches(
                in: cleaned,
                options: [],
                range: range,
                withTemplate: ""
            )
        }

        // Remove XML tag format: <tool_call>...</tool_call> (with closing tag)
        if let xmlRegex = MessageRegex.xmlToolCallCleanup {
            let range = NSRange(cleaned.startIndex..., in: cleaned)
            cleaned = xmlRegex.stringByReplacingMatches(
                in: cleaned,
                options: [],
                range: range,
                withTemplate: ""
            )
        }

        // Remove unclosed <tool_call> tags (model outputs without closing tag)
        if let unclosedRegex = MessageRegex.xmlToolCallUnclosedCleanup {
            let range = NSRange(cleaned.startIndex..., in: cleaned)
            cleaned = unclosedRegex.stringByReplacingMatches(
                in: cleaned,
                options: [],
                range: range,
                withTemplate: ""
            )
        }

        // Normalize excess newlines
        let normalized = MessageRegex.excessNewlines?.stringByReplacingMatches(
            in: cleaned,
            options: [],
            range: NSRange(cleaned.startIndex..., in: cleaned),
            withTemplate: "\n\n"
        ) ?? cleaned

        return normalized.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func buildSegments(
        for message: Message,
        cleanedContent: String,
        tools: [ToolCallRecord]
    ) -> [InterleavedSegment] {
        var segments: [InterleavedSegment] = []

        guard !tools.isEmpty else {
            let trimmed = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                segments.append(.text(trimmed))
            }
            return segments
        }

        // Collect matches from markdown, XML, and unclosed tag formats
        let nsContent = message.content as NSString
        let fullRange = NSRange(location: 0, length: nsContent.length)
        var allMatches: [NSTextCheckingResult] = []

        // Find markdown format matches: ```tool_call ... ``` (properly closed)
        if let markdownRegex = MessageRegex.toolCallExtraction {
            allMatches.append(contentsOf: markdownRegex.matches(in: message.content, options: [], range: fullRange))
        }

        // NEW: Find unclosed markdown code block matches: ```tool_call { JSON }
        if let markdownUnclosedRegex = MessageRegex.markdownToolCallUnclosedExtraction {
            allMatches.append(contentsOf: markdownUnclosedRegex.matches(in: message.content, options: [], range: fullRange))
        }

        // Find XML format matches: <tool_call>...</tool_call> (with closing tag)
        if let xmlRegex = MessageRegex.xmlToolCallExtraction {
            allMatches.append(contentsOf: xmlRegex.matches(in: message.content, options: [], range: fullRange))
        }

        // Find unclosed <tool_call> matches (without closing tag)
        if let unclosedRegex = MessageRegex.xmlToolCallUnclosedExtraction {
            allMatches.append(contentsOf: unclosedRegex.matches(in: message.content, options: [], range: fullRange))
        }

        // If no tool call patterns found, use fallback
        guard !allMatches.isEmpty else {
            if !cleanedContent.isEmpty {
                segments.append(.text(cleanedContent))
            }
            for tool in tools {
                segments.append(.tool(tool))
            }
            return segments
        }

        // Sort matches by location for proper interleaving
        allMatches.sort { $0.range.location < $1.range.location }

        var lastEnd = 0
        var toolIndex = 0

        for match in allMatches {
            if match.range.location > lastEnd {
                let textRange = NSRange(location: lastEnd, length: match.range.location - lastEnd)
                let text = nsContent.substring(with: textRange)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    segments.append(.text(text))
                }
            }

            if toolIndex < tools.count {
                segments.append(.tool(tools[toolIndex]))
                toolIndex += 1
            }

            lastEnd = match.range.location + match.range.length
        }

        if lastEnd < nsContent.length {
            let text = nsContent.substring(from: lastEnd)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                segments.append(.text(text))
            }
        }

        while toolIndex < tools.count {
            segments.append(.tool(tools[toolIndex]))
            toolIndex += 1
        }

        return segments
    }

    private func updateUsage(for id: UUID) {
        usageOrder.removeAll { $0 == id }
        usageOrder.append(id)

        guard usageOrder.count > maxEntries, let evicted = usageOrder.first else {
            return
        }

        usageOrder.removeFirst()
        cache.removeValue(forKey: evicted)
    }

    private static func shouldUseObjectives(for message: Message, tools: [ToolCallRecord]) -> Bool {
        guard tools.count >= 2 else { return false }

        let content = message.content
        let hasObjectiveMarkers = content.contains("**Objective") ||
            content.contains("## Step") ||
            content.contains("### 1.")

        return hasObjectiveMarkers || tools.count >= 3
    }

    // NEW: Determine if action groups should be used (Manus-style)
    private static func shouldUseActionGroups(
        for message: Message,
        tools: [ToolCallRecord],
        actionGroups: [ActionGroup]
    ) -> Bool {
        // Use action groups when:
        // 1. We have tool calls
        // 2. Action groups were successfully parsed
        guard !tools.isEmpty else { return false }
        guard !actionGroups.isEmpty else { return false }

        // Always show action groups for agent mode messages with tool calls
        // This gives the Manus-style collapsible UI for any tool execution
        if message.promptMode == .agent {
            return true
        }

        // Check if we have explicit **Action:** markers
        let content = message.content
        let hasActionMarkers = content.contains("**Action:")

        // Always use action groups if we have explicit markers
        if hasActionMarkers {
            return true
        }

        // Use action groups if we have meaningful headers (not just "Working on task")
        let hasMeaningfulHeaders = actionGroups.contains { group in
            group.header != "Working on task" && group.header.count > 5
        }
        if hasMeaningfulHeaders {
            return true
        }

        // For multiple tools, always show action groups
        if tools.count >= 2 {
            return true
        }

        // For single tool, show if header was inferred meaningfully
        return actionGroups.first?.header != "Working on task"
    }
}

/// Represents a segment of interleaved content (either text or a tool call)
enum InterleavedSegment: Identifiable {
    case text(String)
    case tool(ToolCallRecord)

    var id: String {
        switch self {
        case .text(let content):
            return "text-\(content.hashValue)"
        case .tool(let record):
            return "tool-\(record.id.uuidString)"
        }
    }
}

/// Manus-style interleaved content view showing text and tool pills inline
struct InterleavedMessageContent: View {
    let segments: [InterleavedSegment]
    var onFileSelect: ((String) -> Void)?
    var onFileOpen: ((String) -> Void)?

    @State private var showThinking = false

    /// Patterns that indicate LLM reasoning/thinking process
    private static let thinkingPatterns: [String] = [
        "The user wants",
        "The user is asking",
        "I need to",
        "I should",
        "Let me",
        "Looking at",
        "I can see",
        "I'll ",
        "I will ",
        "I can ",
        "First,",
        "Now I need",
        "This is ",
        "Based on",
        "Since today",
        "Since the",
        "However,",
        "But I need",
        "Let me check",
        "I can infer",
        "I can list",
        "That's "
    ]

    /// Check if content looks like thinking/reasoning (not final answer)
    private func isThinkingContent(_ content: String) -> Bool {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)

        // If content starts with markdown header, it's an answer, not thinking
        if trimmed.hasPrefix("#") {
            return false
        }

        // If content has formatting (bullets, numbers), it's likely an answer
        if trimmed.contains("• ") || trimmed.contains("- ") || trimmed.contains("* ") ||
           trimmed.contains("\n1.") || trimmed.contains("\n2.") {
            return false
        }

        // Check if it starts with thinking patterns
        for pattern in Self.thinkingPatterns {
            if trimmed.hasPrefix(pattern) {
                // If it starts with thinking, it's thinking (even if it has bullets at the end)
                // The bullets will be separated by splitMixedContent
                return true
            }
        }

        // Not thinking - treat as answer
        return false
    }

    /// Split content that has both thinking and answer (formatted content) into separate parts
    private func splitMixedContent(_ content: String) -> (thinking: String?, answer: String?) {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)

        // If content starts with header, it's all answer
        if trimmed.hasPrefix("#") {
            return (nil, trimmed)
        }

        // Find where formatted content starts (bullets, numbers, or headers)
        var splitIndex: String.Index? = nil

        // Check for bullet points
        let bulletPatterns = ["• ", "- ", "* "]
        for pattern in bulletPatterns {
            if let range = trimmed.range(of: "\n\(pattern)") {
                if splitIndex == nil || range.lowerBound < splitIndex! {
                    splitIndex = range.lowerBound
                }
            }
        }

        // Check for numbered lists
        if let range = trimmed.range(of: #"\n\d+\."#, options: .regularExpression) {
            if splitIndex == nil || range.lowerBound < splitIndex! {
                splitIndex = range.lowerBound
            }
        }

        // Check for headers
        if let range = trimmed.range(of: "\n#") {
            if splitIndex == nil || range.lowerBound < splitIndex! {
                splitIndex = range.lowerBound
            }
        }

        if let idx = splitIndex {
            let thinking = String(trimmed[..<idx]).trimmingCharacters(in: .whitespacesAndNewlines)
            let answer = String(trimmed[idx...]).trimmingCharacters(in: .whitespacesAndNewlines)
            return (thinking.isEmpty ? nil : thinking, answer.isEmpty ? nil : answer)
        }

        // No split needed - check if it's thinking or answer
        if isThinkingContent(content) {
            return (trimmed, nil)
        } else {
            return (nil, trimmed)
        }
    }

    /// Check if text content should be visible (filter out raw JSON, tool labels, etc.)
    private func isVisibleTextContent(_ content: String) -> Bool {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return false }

        // Filter out raw JSON blocks that look like tool calls or task updates
        if trimmed.hasPrefix("{") && (
            trimmed.contains("\"action\"") ||
            trimmed.contains("\"tool\"") ||
            trimmed.contains("\"status\"") ||
            trimmed.contains("\"title\"")
        ) {
            return false
        }

        // Filter out tool/task labels followed by JSON (e.g., "agent_task\n{...}")
        let lines = trimmed.components(separatedBy: .newlines).filter { !$0.isEmpty }
        if lines.count <= 2 {
            // Check if it's just a label like "agent_task", "Commentary", etc.
            let firstLine = lines.first?.trimmingCharacters(in: .whitespaces) ?? ""
            let labelPatterns = ["agent_task", "commentary", "tool.", "task_update"]
            for pattern in labelPatterns {
                if firstLine.lowercased().contains(pattern) {
                    return false
                }
            }
            // Check if second line is JSON
            if lines.count == 2 {
                let secondLine = lines[1].trimmingCharacters(in: .whitespaces)
                if secondLine.hasPrefix("{") && secondLine.hasSuffix("}") {
                    return false
                }
            }
        }

        return true
    }

    /// Summarize verbose text for Manus-style concise display
    /// Preserves formatted final answers (bullet points, numbered lists, headers)
    private func summarizeText(_ content: String) -> String {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)

        // Check if this looks like a final formatted answer
        // These should be rendered fully, not summarized
        let hasBulletPoints = trimmed.contains("• ") || trimmed.contains("- ") || trimmed.contains("* ")
        let hasNumberedList = trimmed.range(of: #"^\d+\."#, options: .regularExpression, range: nil, locale: nil) != nil ||
                              trimmed.contains("\n1.") || trimmed.contains("\n2.")
        let hasHeaders = trimmed.contains("\n#") || trimmed.hasPrefix("#")

        if hasBulletPoints || hasNumberedList || hasHeaders {
            // This is a final answer with formatting - render fully
            return content
        }

        // Use TextSummarizer for verbose reasoning between tool calls
        if let summarized = TextSummarizer.summarize(content, maxLength: 200) {
            return summarized
        }
        return content
    }

    /// Helper to render text content - uses MarkdownView for formatted content, Text for plain
    @ViewBuilder
    private func textContentView(for content: String) -> some View {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)

        // Detect formatted content: bullet points, numbered lists, or markdown headers
        let hasBulletPoints = trimmed.contains("• ") || trimmed.contains("- ") ||
                              trimmed.contains("* ")
        let hasNumberedList = trimmed.contains("\n1.") || trimmed.contains("\n2.")
        let hasHeaders = trimmed.contains("\n#") || trimmed.hasPrefix("#")
        let hasFormatting = hasBulletPoints || hasNumberedList || hasHeaders

        if hasFormatting {
            // Render formatted content with MarkdownView
            MarkdownView(markdown: content)
        } else {
            // Summarize verbose reasoning for Manus-style compact display
            Text(summarizeText(content))
                .font(.system(size: 13))
                .foregroundColor(.secondary)
        }
    }

    /// Process segments and separate thinking from answers
    private var processedContent: (thinking: String, segments: [(segment: InterleavedSegment, answerText: String?)]) {
        let visibleSegments = segments.filter { segment in
            switch segment {
            case .text(let content):
                return isVisibleTextContent(content)
            case .tool(let record):
                return !ToolActionPill(record: record).shouldHide
            }
        }

        var allThinking: [String] = []
        var processed: [(segment: InterleavedSegment, answerText: String?)] = []

        for segment in visibleSegments {
            switch segment {
            case .text(let content):
                let split = splitMixedContent(content)
                if let thinking = split.thinking {
                    allThinking.append(thinking)
                }
                if let answer = split.answer {
                    processed.append((segment, answer))
                } else if split.thinking == nil {
                    processed.append((segment, content))
                }
            case .tool:
                processed.append((segment, nil))
            }
        }

        return (allThinking.joined(separator: "\n\n"), processed)
    }

    var body: some View {
        let content = processedContent
        let combinedThinking = content.thinking
        let processedSegments = content.segments

        if processedSegments.isEmpty && combinedThinking.isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 8) {
                // Show thinking in collapsible section (if any)
                if !combinedThinking.isEmpty {
                    InlineThinkingDisclosure(
                        text: combinedThinking,
                        isExpanded: $showThinking
                    )
                }

                // Show answer segments prominently
                ForEach(Array(processedSegments.enumerated()), id: \.offset) { _, item in
                    switch item.segment {
                    case .text:
                        if let answerText = item.answerText {
                            textContentView(for: answerText)
                        }
                    case .tool(let record):
                        ToolActionPill(
                            record: record,
                            indentLevel: 0,
                            onSelect: {
                                if let path = record.arguments["path"]?.value as? String {
                                    onFileSelect?(path)
                                }
                            },
                            onOpen: {
                                if let path = record.arguments["path"]?.value as? String {
                                    onFileOpen?(path)
                                }
                            }
                        )
                    }
                }
            }
        }
    }
}

/// Inline collapsible thinking disclosure for use within message content
struct InlineThinkingDisclosure: View {
    let text: String
    @Binding var isExpanded: Bool
    @Environment(\.colorScheme) private var colorScheme

    private var backgroundColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.05)
            : Color.black.opacity(0.03)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(action: { withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() } }) {
                HStack(spacing: 6) {
                    Image(systemName: "brain.head.profile")
                        .font(.system(size: 10))
                    Text("Reasoning")
                        .font(.system(size: 11, weight: .medium))
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9))
                    Spacer()
                }
                .foregroundColor(.secondary.opacity(0.8))
            }
            .buttonStyle(.plain)

            if isExpanded {
                Text(text)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary.opacity(0.7))
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(backgroundColor)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(.vertical, 2)
    }
}

struct ToolCallResultsList: View {
    let records: [ToolCallRecord]
    var onFileSelect: ((String) -> Void)? = nil
    var onFileOpen: ((String) -> Void)? = nil

    var body: some View {
        let filteredRecords = records.filter { $0.shouldDisplayInTranscript }
        if filteredRecords.isEmpty {
            EmptyView()
        } else {
            // Use compact Manus-style pills
            ToolActionsList(records: filteredRecords, onFileSelect: onFileSelect, onFileOpen: onFileOpen)
        }
    }
}

// Message action button with hover effect
struct MessageActionButton: View {
    let icon: String
    let help: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundColor(isHovering ? .accentColor : .secondary)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(isHovering ? Color.accentColor.opacity(0.1) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .help(help)
        .scaleEffect(isHovering ? 1.1 : 1.0)
        .onHover { hovering in
            withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) {
                isHovering = hovering
            }
        }
    }
}

// Note: Using the enhanced MarkdownView from MarkdownView.swift
// which provides syntax highlighting, code blocks, and rich formatting
