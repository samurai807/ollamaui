//
//  EnhancedMessageIntegration.swift
//  Ollama UI
//
//  Integration helpers for enhanced message display
//

import Foundation

// MARK: - Backward Compatibility

extension EnhancedClaudeMessage {
    /// Convert to simple ClaudeMessage for backward compatibility
    func toSimpleMessage() -> ClaudeMessage {
        return ClaudeMessage(
            id: self.id,
            role: self.role == .user ? .user : .assistant,
            content: self.content,
            timestamp: self.timestamp
        )
    }
}

// MARK: - Message Parsing from Webhook Context

extension EnhancedClaudeMessage {
    /// Parse enhanced messages from webhook context
    static func parseFromContext(_ context: ClaudeCodeContext) -> [EnhancedClaudeMessage] {
        var enhancedMessages: [EnhancedClaudeMessage] = []

        // Parse tool calls for later association
        let globalToolCalls = context.toolCalls.map { tc in
            ToolCallSummary(
                toolName: tc.tool,
                input: String(describing: tc.input),
                output: nil,
                success: true
            )
        }

        // Parse each message in the context
        for entry in context.messages {
            guard let type = entry["type"] as? String else { continue }

            // Determine role
            let role: EnhancedClaudeMessage.Role
            switch type {
            case "user":
                role = .user
            case "assistant":
                role = .assistant
            case "system":
                role = .system
            default:
                continue  // Skip other types
            }

            // Extract message content
            var content = ""
            if let message = entry["message"] as? [String: Any] {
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

            // Skip empty messages
            guard !content.isEmpty else { continue }

            // Extract timestamp
            let timestamp: Date
            if let ts = entry["timestamp"] as? String,
               let date = ISO8601DateFormatter().date(from: ts) {
                timestamp = date
            } else {
                timestamp = Date()
            }

            // Extract metadata
            let cwd = entry["cwd"] as? String
            let sessionId = entry["sessionId"] as? String
            let requestId = entry["requestId"] as? String

            // Extract model and token usage for assistant messages
            var model: String? = nil
            var tokenUsage: TokenUsage? = nil
            if role == .assistant, let message = entry["message"] as? [String: Any] {
                model = message["model"] as? String
                if let usage = message["usage"] as? [String: Any] {
                    tokenUsage = TokenUsage.from(usage: usage)
                }
            }

            // Create enhanced message
            let enhancedMsg = EnhancedClaudeMessage(
                role: role,
                content: content,
                timestamp: timestamp,
                workingDirectory: cwd,
                model: model,
                requestId: requestId,
                tokenUsage: tokenUsage,
                toolCalls: role == .assistant ? globalToolCalls : nil,  // Associate tools with assistant messages
                sessionId: sessionId
            )

            enhancedMessages.append(enhancedMsg)
        }

        return enhancedMessages
    }
}

// MARK: - Storage Extension

extension SessionConversationStore {
    /// Add enhanced message to conversation
    func addEnhancedMessage(_ message: EnhancedClaudeMessage, to sessionId: String) {
        // Convert to simple message for storage (for now - can be enhanced later)
        let simpleMessage = StoredClaudeMessage(
            id: message.id,
            role: message.role == .user ? .user : .assistant,
            content: message.content,
            timestamp: message.timestamp
        )

        // Use existing addMessage method
        addMessage(simpleMessage, to: sessionId)
    }

    /// Get enhanced messages (with metadata when available)
    func getEnhancedConversation(for sessionId: String) -> [EnhancedClaudeMessage] {
        let storedMessages = getConversation(for: sessionId)

        // Convert to enhanced messages (without metadata for now)
        return storedMessages.map { stored in
            EnhancedClaudeMessage(
                id: stored.id,
                role: stored.role == .user ? .user : .assistant,
                content: stored.content,
                timestamp: stored.timestamp,
                workingDirectory: nil,
                model: nil,
                requestId: nil,
                tokenUsage: nil,
                toolCalls: nil,
                sessionId: sessionId
            )
        }
    }
}

// MARK: - ClaudeMessage Compatibility

/// Simple message type for backward compatibility
struct ClaudeMessage: Identifiable, Codable {
    let id: UUID
    let role: Role
    let content: String
    let timestamp: Date

    enum Role: String, Codable {
        case user
        case assistant
    }

    init(id: UUID = UUID(), role: Role, content: String, timestamp: Date) {
        self.id = id
        self.role = role
        self.content = content
        self.timestamp = timestamp
    }
}
