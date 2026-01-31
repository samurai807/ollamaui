//
//  MessageGroup.swift
//  Ollama UI
//
//  Groups consecutive messages for unified rendering
//

import Foundation

/// Groups consecutive messages for unified rendering
struct MessageGroup: Identifiable {
    /// Use first message's ID for stable identity
    var id: UUID {
        messages.first?.id ?? UUID()
    }
    let role: MessageRole
    let messages: [Message]

    var firstTimestamp: Date {
        messages.first?.timestamp ?? Date()
    }

    var lastTimestamp: Date {
        messages.last?.timestamp ?? Date()
    }

    /// All tool calls across all messages in this group
    var allToolCalls: [ToolCallRecord] {
        messages.flatMap { $0.toolCalls ?? [] }
    }

    /// All thinking content combined
    var combinedThinking: String? {
        let thoughts = messages.compactMap { $0.thinking }.filter { !$0.isEmpty }
        return thoughts.isEmpty ? nil : thoughts.joined(separator: "\n\n")
    }

    /// Check if this group has any displayable content
    var hasDisplayableContent: Bool {
        messages.contains { message in
            !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !(message.toolCalls ?? []).isEmpty ||
            (message.thinking != nil && !message.thinking!.isEmpty)
        }
    }
}

/// Helper to group consecutive messages by role
@MainActor
extension Array where Element == Message {
    func groupedByRole() -> [MessageGroup] {
        var groups: [MessageGroup] = []
        var currentGroup: [Message] = []
        var currentRole: MessageRole?

        for message in self {
            // Skip hidden messages
            if message.shouldHideFromTranscript { continue }

            if message.role == currentRole {
                currentGroup.append(message)
            } else {
                if !currentGroup.isEmpty, let role = currentRole {
                    groups.append(MessageGroup(role: role, messages: currentGroup))
                }
                currentGroup = [message]
                currentRole = message.role
            }
        }

        // Add final group
        if !currentGroup.isEmpty, let role = currentRole {
            groups.append(MessageGroup(role: role, messages: currentGroup))
        }

        return groups
    }
}
