// Enhanced Message Structures for Claude Code Integration
// Add this to your project to replace the simple ClaudeMessage struct

import Foundation

// MARK: - Enhanced Message Models

/// Enhanced message with full metadata from Claude Code transcripts
struct EnhancedClaudeMessage: Identifiable, Codable {
    let id: UUID
    let role: Role
    let content: String
    let timestamp: Date

    // Enhanced metadata
    let workingDirectory: String?
    let model: String?
    let requestId: String?
    let tokenUsage: TokenUsage?
    let toolCalls: [ToolCallSummary]?
    let sessionId: String?

    enum Role: String, Codable {
        case user
        case assistant
        case system
        case tool
    }

    init(
        id: UUID = UUID(),
        role: Role,
        content: String,
        timestamp: Date,
        workingDirectory: String? = nil,
        model: String? = nil,
        requestId: String? = nil,
        tokenUsage: TokenUsage? = nil,
        toolCalls: [ToolCallSummary]? = nil,
        sessionId: String? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.timestamp = timestamp
        self.workingDirectory = workingDirectory
        self.model = model
        self.requestId = requestId
        self.tokenUsage = tokenUsage
        self.toolCalls = toolCalls
        self.sessionId = sessionId
    }

    // Backward compatibility with simple ClaudeMessage
    init(from simpleMessage: ClaudeMessage) {
        self.id = simpleMessage.id
        self.role = simpleMessage.role == .user ? .user : .assistant
        self.content = simpleMessage.content
        self.timestamp = simpleMessage.timestamp
        self.workingDirectory = nil
        self.model = nil
        self.requestId = nil
        self.tokenUsage = nil
        self.toolCalls = nil
        self.sessionId = nil
    }
}

// MARK: - Token Usage

struct TokenUsage: Codable, Equatable {
    let inputTokens: Int
    let outputTokens: Int
    let cacheReadTokens: Int
    let cacheCreationTokens: Int

    var totalTokens: Int {
        inputTokens + outputTokens
    }

    var cacheEfficiency: Double {
        let totalCacheable = cacheReadTokens + cacheCreationTokens
        guard totalCacheable > 0 else { return 0 }
        return Double(cacheReadTokens) / Double(totalCacheable)
    }

    var formattedUsage: String {
        let efficiency = Int(cacheEfficiency * 100)
        if cacheReadTokens > 0 {
            return "\(formatTokens(inputTokens))→\(formatTokens(outputTokens)) (\(efficiency)% cached)"
        } else {
            return "\(formatTokens(inputTokens))→\(formatTokens(outputTokens))"
        }
    }

    private func formatTokens(_ count: Int) -> String {
        if count >= 1000 {
            return String(format: "%.1fK", Double(count) / 1000.0)
        }
        return "\(count)"
    }

    static func from(usage: [String: Any]) -> TokenUsage? {
        guard let inputTokens = usage["input_tokens"] as? Int,
              let outputTokens = usage["output_tokens"] as? Int else {
            return nil
        }

        let cacheRead = usage["cache_read_input_tokens"] as? Int ?? 0
        let cacheCreation = usage["cache_creation_input_tokens"] as? Int ?? 0

        return TokenUsage(
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            cacheReadTokens: cacheRead,
            cacheCreationTokens: cacheCreation
        )
    }
}

// MARK: - Tool Call Summary

struct ToolCallSummary: Codable, Identifiable {
    let id: UUID
    let toolName: String
    let input: String?
    let output: String?
    let success: Bool

    init(id: UUID = UUID(), toolName: String, input: String? = nil, output: String? = nil, success: Bool = true) {
        self.id = id
        self.toolName = toolName
        self.input = input
        self.output = output
        self.success = success
    }

    var displayName: String {
        switch toolName.lowercased() {
        case "read": return "📖 Read"
        case "write": return "✏️ Write"
        case "edit": return "📝 Edit"
        case "bash": return "⚙️ Bash"
        case "grep": return "🔍 Grep"
        case "glob": return "📁 Glob"
        case "task": return "🎯 Task"
        default: return "🔧 \(toolName)"
        }
    }

    var summary: String {
        var parts: [String] = []

        if let input = input, !input.isEmpty {
            // Extract key info from input
            if toolName.lowercased() == "read" || toolName.lowercased() == "write" {
                // Extract file path
                if let path = extractFilePath(from: input) {
                    parts.append(path)
                }
            } else if toolName.lowercased() == "bash" {
                // Show command
                if let command = extractCommand(from: input) {
                    parts.append(command)
                }
            }
        }

        if parts.isEmpty {
            return displayName
        }

        return "\(displayName) • \(parts.joined(separator: " "))"
    }

    private func extractFilePath(from input: String) -> String? {
        // Simple path extraction - can be enhanced
        let pathPatterns = [
            "/[\\w/.]+",
            "~[\\w/.]+",
            "\\./[\\w/.]+"
        ]

        for pattern in pathPatterns {
            if let range = input.range(of: pattern, options: .regularExpression) {
                return String(input[range])
            }
        }
        return nil
    }

    private func extractCommand(from input: String) -> String? {
        // Extract first line of command
        return input.components(separatedBy: "\n").first?.trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - Session Summary

struct SessionSummary {
    let totalMessages: Int
    let userMessages: Int
    let assistantMessages: Int
    let toolCalls: Int
    let totalTokens: Int
    let cachedTokens: Int
    let duration: TimeInterval

    var cacheEfficiency: Double {
        guard totalTokens > 0 else { return 0 }
        return Double(cachedTokens) / Double(totalTokens)
    }

    var formattedDuration: String {
        let hours = Int(duration) / 3600
        let minutes = (Int(duration) % 3600) / 60

        if hours > 0 {
            return "\(hours)h \(minutes)m"
        } else {
            return "\(minutes)m"
        }
    }

    static func calculate(from messages: [EnhancedClaudeMessage]) -> SessionSummary {
        let userCount = messages.filter { $0.role == .user }.count
        let assistantCount = messages.filter { $0.role == .assistant }.count
        let toolCallCount = messages.flatMap { $0.toolCalls ?? [] }.count

        let totalTokens = messages.compactMap { $0.tokenUsage?.totalTokens }.reduce(0, +)
        let cachedTokens = messages.compactMap { $0.tokenUsage?.cacheReadTokens }.reduce(0, +)

        let duration: TimeInterval
        if let first = messages.first?.timestamp, let last = messages.last?.timestamp {
            duration = last.timeIntervalSince(first)
        } else {
            duration = 0
        }

        return SessionSummary(
            totalMessages: messages.count,
            userMessages: userCount,
            assistantMessages: assistantCount,
            toolCalls: toolCallCount,
            totalTokens: totalTokens,
            cachedTokens: cachedTokens,
            duration: duration
        )
    }
}

// MARK: - Parsing Helpers

extension EnhancedClaudeMessage {
    /// Parse from raw transcript entry
    static func from(transcriptEntry: [String: Any]) -> EnhancedClaudeMessage? {
        guard let type = transcriptEntry["type"] as? String else { return nil }

        // Determine role
        let role: Role
        switch type {
        case "user":
            role = .user
        case "assistant":
            role = .assistant
        case "system":
            role = .system
        case "tool_use":
            role = .tool
        default:
            return nil
        }

        // Extract message content
        var content = ""
        if let message = transcriptEntry["message"] as? [String: Any] {
            if let textContent = message["content"] as? String {
                content = textContent
            } else if let contentArray = message["content"] as? [[String: Any]] {
                // Extract text blocks from content array
                let textBlocks = contentArray.compactMap { block -> String? in
                    guard block["type"] as? String == "text" else { return nil }
                    return block["text"] as? String
                }
                content = textBlocks.joined(separator: "\n")
            }
        }

        // Extract timestamp
        let timestamp: Date
        if let ts = transcriptEntry["timestamp"] as? String,
           let date = ISO8601DateFormatter().date(from: ts) {
            timestamp = date
        } else {
            timestamp = Date()
        }

        // Extract metadata
        let cwd = transcriptEntry["cwd"] as? String
        let sessionId = transcriptEntry["sessionId"] as? String
        let requestId = transcriptEntry["requestId"] as? String

        // Extract model and token usage for assistant messages
        var model: String? = nil
        var tokenUsage: TokenUsage? = nil
        if role == .assistant, let message = transcriptEntry["message"] as? [String: Any] {
            model = message["model"] as? String
            if let usage = message["usage"] as? [String: Any] {
                tokenUsage = TokenUsage.from(usage: usage)
            }
        }

        return EnhancedClaudeMessage(
            role: role,
            content: content,
            timestamp: timestamp,
            workingDirectory: cwd,
            model: model,
            requestId: requestId,
            tokenUsage: tokenUsage,
            toolCalls: nil,  // Extract from tool_use entries separately
            sessionId: sessionId
        )
    }
}
