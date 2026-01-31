//
//  AgentTask.swift
//  Ollama UI
//
//  Created for Agent Mode feature
//

import Foundation

/// Represents a task being executed by the agent in agent mode
struct AgentTask: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var status: AgentTaskStatus
    var progress: Double  // 0.0 - 1.0
    var subtasks: [AgentSubtask]
    var isExpanded: Bool
    var startedAt: Date?
    var completedAt: Date?
    var details: String?  // Additional details or logs

    init(
        id: UUID = UUID(),
        title: String,
        status: AgentTaskStatus = .pending,
        progress: Double = 0.0,
        subtasks: [AgentSubtask] = [],
        isExpanded: Bool = true,
        startedAt: Date? = nil,
        completedAt: Date? = nil,
        details: String? = nil
    ) {
        self.id = id
        self.title = title
        self.status = status
        self.progress = progress
        self.subtasks = subtasks
        self.isExpanded = isExpanded
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.details = details
    }

    /// Calculate progress based on subtasks if available
    var calculatedProgress: Double {
        guard !subtasks.isEmpty else { return progress }
        let completedCount = subtasks.filter { $0.status == .completed }.count
        return Double(completedCount) / Double(subtasks.count)
    }

    /// Check if task is active (pending or in progress)
    var isActive: Bool {
        status == .pending || status == .inProgress
    }
}

/// Status of an agent task
enum AgentTaskStatus: String, Codable, Equatable {
    case pending
    case inProgress
    case completed
    case failed

    var displayName: String {
        switch self {
        case .pending: return "Pending"
        case .inProgress: return "In Progress"
        case .completed: return "Completed"
        case .failed: return "Failed"
        }
    }

    var systemImage: String {
        switch self {
        case .pending: return "circle"
        case .inProgress: return "circle.dotted"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        }
    }
}

/// A subtask within an agent task
struct AgentSubtask: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var status: AgentTaskStatus
    var details: String?

    init(
        id: UUID = UUID(),
        title: String,
        status: AgentTaskStatus = .pending,
        details: String? = nil
    ) {
        self.id = id
        self.title = title
        self.status = status
        self.details = details
    }
}

/// Container state for Docker browser sandbox
enum ContainerState: String, Codable, Equatable {
    case none
    case creating
    case starting
    case running
    case stopping
    case stopped
    case error

    var displayName: String {
        switch self {
        case .none: return "Not Created"
        case .creating: return "Creating..."
        case .starting: return "Starting..."
        case .running: return "Running"
        case .stopping: return "Stopping..."
        case .stopped: return "Stopped"
        case .error: return "Error"
        }
    }

    var isActive: Bool {
        self == .running
    }
}

/// Agent mode configuration
struct AgentModeConfig: Codable, Equatable {
    var browserlessPort: Int
    var screenshotInterval: TimeInterval  // in seconds
    var autoStartContainer: Bool
    var defaultUrl: String

    static let `default` = AgentModeConfig(
        browserlessPort: 3000,
        screenshotInterval: 3.0,  // 3 seconds - prevents container overload
        autoStartContainer: true,
        defaultUrl: "https://www.google.com"
    )
}
