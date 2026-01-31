//
//  ActionGroup.swift
//  Ollama UI
//
//  Manus-style action group model for collapsible tool call grouping
//

import Foundation

/// Status of an action group or individual action
enum ActionGroupStatus: String, Codable {
    case pending     // Not started
    case inProgress  // Currently executing
    case completed   // All actions succeeded
    case failed      // At least one action failed

    var icon: String {
        switch self {
        case .pending:    return "circle"
        case .inProgress: return "circle.dotted"
        case .completed:  return "checkmark.circle.fill"
        case .failed:     return "xmark.circle.fill"
        }
    }

    var colorName: String {
        switch self {
        case .pending:    return "secondary"
        case .inProgress: return "blue"
        case .completed:  return "green"
        case .failed:     return "red"
        }
    }
}

/// Represents a semantic action group (Manus-style)
/// Groups related tool calls under a human-readable header
struct ActionGroup: Identifiable, Codable {
    let id: UUID
    var header: String              // Semantic title (e.g., "Visit YC official website")
    var description: String?        // Optional progress description
    var actions: [ActionItem]       // Tool calls within this group
    var status: ActionGroupStatus
    var timestamp: Date

    // UI state (not persisted)
    var isExpanded: Bool = true

    enum CodingKeys: String, CodingKey {
        case id, header, description, actions, status, timestamp
    }

    init(
        id: UUID = UUID(),
        header: String,
        description: String? = nil,
        actions: [ActionItem] = [],
        status: ActionGroupStatus = .pending,
        timestamp: Date = Date(),
        isExpanded: Bool = true
    ) {
        self.id = id
        self.header = header
        self.description = description
        self.actions = actions
        self.status = status
        self.timestamp = timestamp
        self.isExpanded = isExpanded
    }

    /// Compute status from action results
    var computedStatus: ActionGroupStatus {
        guard !actions.isEmpty else { return .pending }

        let hasFailure = actions.contains { $0.computedStatus == .failed }
        if hasFailure { return .failed }

        let allComplete = actions.allSatisfy { $0.computedStatus == .completed }
        if allComplete { return .completed }

        let hasInProgress = actions.contains { $0.computedStatus == .inProgress }
        if hasInProgress { return .inProgress }

        return .pending
    }

    /// Progress fraction (0.0 - 1.0)
    var progress: Double {
        guard !actions.isEmpty else { return 0.0 }
        let completed = actions.filter { $0.computedStatus == .completed }.count
        return Double(completed) / Double(actions.count)
    }

    /// Number of completed actions
    var completedCount: Int {
        actions.filter { $0.computedStatus == .completed }.count
    }
}

/// Individual action within a group
struct ActionItem: Identifiable, Codable {
    let id: UUID
    var toolCall: ToolCallRecord
    var description: String?        // "Planning to visit the YC website..."

    init(
        id: UUID = UUID(),
        toolCall: ToolCallRecord,
        description: String? = nil
    ) {
        self.id = id
        self.toolCall = toolCall
        self.description = description
    }

    /// Compute status from tool call result
    var computedStatus: ActionGroupStatus {
        guard let result = toolCall.result else { return .inProgress }
        return result.success ? .completed : .failed
    }
}
