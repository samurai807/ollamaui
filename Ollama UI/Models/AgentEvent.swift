//
//  AgentEvent.swift
//  Ollama UI
//
//  Manus-style event stream model for agent operations
//

import Foundation

// MARK: - Event Types

/// Types of events in the agent event stream (inspired by Manus architecture)
enum AgentEventType: String, Codable, CaseIterable {
    case message      // User/assistant text messages
    case action       // Tool invocation (before execution)
    case observation  // Tool result (after execution)
    case plan         // Planning step update
    case knowledge    // Best practice or lesson learned
    case datasource   // External data reference
    case system       // System-level events (errors, warnings)

    var displayName: String {
        switch self {
        case .message: return "Message"
        case .action: return "Action"
        case .observation: return "Observation"
        case .plan: return "Plan"
        case .knowledge: return "Knowledge"
        case .datasource: return "Datasource"
        case .system: return "System"
        }
    }

    var systemImage: String {
        switch self {
        case .message: return "bubble.left"
        case .action: return "play.circle"
        case .observation: return "eye"
        case .plan: return "list.number"
        case .knowledge: return "lightbulb"
        case .datasource: return "cylinder"
        case .system: return "gear"
        }
    }

    var color: String {
        switch self {
        case .message: return "blue"
        case .action: return "orange"
        case .observation: return "green"
        case .plan: return "purple"
        case .knowledge: return "yellow"
        case .datasource: return "cyan"
        case .system: return "gray"
        }
    }
}

// MARK: - Event Content

/// Typed content for different event types
enum AgentEventContent: Codable {
    case message(MessageEventContent)
    case action(ActionEventContent)
    case observation(ObservationEventContent)
    case plan(PlanEventContent)
    case knowledge(KnowledgeEventContent)
    case datasource(DatasourceEventContent)
    case system(SystemEventContent)

    private enum CodingKeys: String, CodingKey {
        case type, content
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)

        switch type {
        case "message":
            self = .message(try container.decode(MessageEventContent.self, forKey: .content))
        case "action":
            self = .action(try container.decode(ActionEventContent.self, forKey: .content))
        case "observation":
            self = .observation(try container.decode(ObservationEventContent.self, forKey: .content))
        case "plan":
            self = .plan(try container.decode(PlanEventContent.self, forKey: .content))
        case "knowledge":
            self = .knowledge(try container.decode(KnowledgeEventContent.self, forKey: .content))
        case "datasource":
            self = .datasource(try container.decode(DatasourceEventContent.self, forKey: .content))
        case "system":
            self = .system(try container.decode(SystemEventContent.self, forKey: .content))
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Unknown event type: \(type)")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        switch self {
        case .message(let content):
            try container.encode("message", forKey: .type)
            try container.encode(content, forKey: .content)
        case .action(let content):
            try container.encode("action", forKey: .type)
            try container.encode(content, forKey: .content)
        case .observation(let content):
            try container.encode("observation", forKey: .type)
            try container.encode(content, forKey: .content)
        case .plan(let content):
            try container.encode("plan", forKey: .type)
            try container.encode(content, forKey: .content)
        case .knowledge(let content):
            try container.encode("knowledge", forKey: .type)
            try container.encode(content, forKey: .content)
        case .datasource(let content):
            try container.encode("datasource", forKey: .type)
            try container.encode(content, forKey: .content)
        case .system(let content):
            try container.encode("system", forKey: .type)
            try container.encode(content, forKey: .content)
        }
    }
}

// MARK: - Content Types

/// Content for message events
struct MessageEventContent: Codable, Equatable {
    let role: String        // "user", "assistant", "system"
    let text: String
    let messageId: UUID?    // Link to Chat.Message if applicable

    init(role: String, text: String, messageId: UUID? = nil) {
        self.role = role
        self.text = text
        self.messageId = messageId
    }
}

/// Content for action events (tool invocation)
struct ActionEventContent: Codable {
    let toolName: String
    let arguments: [String: AnyCodableValue]
    let toolCallId: UUID    // Link to ToolCallRecord
    let planStepNumber: Int? // Link to plan step if applicable

    init(toolName: String, arguments: [String: AnyCodableValue], toolCallId: UUID, planStepNumber: Int? = nil) {
        self.toolName = toolName
        self.arguments = arguments
        self.toolCallId = toolCallId
        self.planStepNumber = planStepNumber
    }
}

/// Content for observation events (tool result)
struct ObservationEventContent: Codable, Equatable {
    let toolName: String
    let success: Bool
    let output: String?
    let error: String?
    let executionTime: TimeInterval
    let toolCallId: UUID    // Link to ToolCallRecord

    init(toolName: String, success: Bool, output: String?, error: String?, executionTime: TimeInterval, toolCallId: UUID) {
        self.toolName = toolName
        self.success = success
        self.output = output
        self.error = error
        self.executionTime = executionTime
        self.toolCallId = toolCallId
    }

    /// Create from a ToolResultRecord
    init(toolName: String, result: ToolResultRecord, toolCallId: UUID) {
        self.toolName = toolName
        self.success = result.success
        self.output = result.output
        self.error = result.error
        self.executionTime = result.executionTime
        self.toolCallId = toolCallId
    }
}

/// Content for plan events
struct PlanEventContent: Codable, Equatable {
    let planId: UUID
    let stepNumber: Int
    let stepDescription: String
    let status: PlanStepStatus
    let reflection: String?  // Optional reflection on step completion

    init(planId: UUID, stepNumber: Int, stepDescription: String, status: PlanStepStatus, reflection: String? = nil) {
        self.planId = planId
        self.stepNumber = stepNumber
        self.stepDescription = stepDescription
        self.status = status
        self.reflection = reflection
    }
}

/// Status for plan steps
enum PlanStepStatus: String, Codable, Equatable {
    case pending
    case inProgress
    case completed
    case failed
    case skipped

    var displayName: String {
        switch self {
        case .pending: return "Pending"
        case .inProgress: return "In Progress"
        case .completed: return "Completed"
        case .failed: return "Failed"
        case .skipped: return "Skipped"
        }
    }

    var systemImage: String {
        switch self {
        case .pending: return "circle"
        case .inProgress: return "circle.dotted"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .skipped: return "forward.circle"
        }
    }
}

/// Content for knowledge events
struct KnowledgeEventContent: Codable, Equatable {
    let category: KnowledgeCategory
    let title: String
    let content: String
    let tags: [String]
    let scope: String?      // When this knowledge applies

    init(category: KnowledgeCategory, title: String, content: String, tags: [String] = [], scope: String? = nil) {
        self.category = category
        self.title = title
        self.content = content
        self.tags = tags
        self.scope = scope
    }
}

/// Categories of knowledge
enum KnowledgeCategory: String, Codable, Equatable {
    case bestPractice
    case lessonLearned
    case procedure
    case toolUsage
    case warning

    var displayName: String {
        switch self {
        case .bestPractice: return "Best Practice"
        case .lessonLearned: return "Lesson Learned"
        case .procedure: return "Procedure"
        case .toolUsage: return "Tool Usage"
        case .warning: return "Warning"
        }
    }
}

/// Content for datasource events
struct DatasourceEventContent: Codable, Equatable {
    let source: String      // API name or data source identifier
    let query: String       // What was queried
    let resultSummary: String // Brief summary of result
    let dataPath: String?   // Path to saved data file if applicable

    init(source: String, query: String, resultSummary: String, dataPath: String? = nil) {
        self.source = source
        self.query = query
        self.resultSummary = resultSummary
        self.dataPath = dataPath
    }
}

/// Content for system events
struct SystemEventContent: Codable, Equatable {
    let level: SystemEventLevel
    let message: String
    let details: String?

    init(level: SystemEventLevel, message: String, details: String? = nil) {
        self.level = level
        self.message = message
        self.details = details
    }
}

/// Severity levels for system events
enum SystemEventLevel: String, Codable, Equatable {
    case info
    case warning
    case error
    case debug

    var displayName: String {
        rawValue.capitalized
    }

    var systemImage: String {
        switch self {
        case .info: return "info.circle"
        case .warning: return "exclamationmark.triangle"
        case .error: return "xmark.octagon"
        case .debug: return "ant"
        }
    }
}

// MARK: - Agent Event

/// A single event in the agent event stream
struct AgentEvent: Identifiable, Codable {
    let id: UUID
    let type: AgentEventType
    let timestamp: Date
    let content: AgentEventContent
    let parentId: UUID?     // For threading/nesting events
    let sessionId: UUID?    // Link to agent session
    let metadata: [String: AnyCodableValue]?

    init(
        id: UUID = UUID(),
        type: AgentEventType,
        timestamp: Date = Date(),
        content: AgentEventContent,
        parentId: UUID? = nil,
        sessionId: UUID? = nil,
        metadata: [String: AnyCodableValue]? = nil
    ) {
        self.id = id
        self.type = type
        self.timestamp = timestamp
        self.content = content
        self.parentId = parentId
        self.sessionId = sessionId
        self.metadata = metadata
    }

    // MARK: - Convenience Initializers

    /// Create a message event
    static func message(role: String, text: String, messageId: UUID? = nil, parentId: UUID? = nil, sessionId: UUID? = nil) -> AgentEvent {
        AgentEvent(
            type: .message,
            content: .message(MessageEventContent(role: role, text: text, messageId: messageId)),
            parentId: parentId,
            sessionId: sessionId
        )
    }

    /// Create an action event (tool invocation)
    static func action(toolName: String, arguments: [String: AnyCodableValue], toolCallId: UUID, planStepNumber: Int? = nil, parentId: UUID? = nil, sessionId: UUID? = nil) -> AgentEvent {
        AgentEvent(
            type: .action,
            content: .action(ActionEventContent(toolName: toolName, arguments: arguments, toolCallId: toolCallId, planStepNumber: planStepNumber)),
            parentId: parentId,
            sessionId: sessionId
        )
    }

    /// Create an observation event (tool result)
    static func observation(toolName: String, result: ToolResultRecord, toolCallId: UUID, parentId: UUID? = nil, sessionId: UUID? = nil) -> AgentEvent {
        AgentEvent(
            type: .observation,
            content: .observation(ObservationEventContent(toolName: toolName, result: result, toolCallId: toolCallId)),
            parentId: parentId,
            sessionId: sessionId
        )
    }

    /// Create a plan event
    static func plan(planId: UUID, stepNumber: Int, stepDescription: String, status: PlanStepStatus, reflection: String? = nil, parentId: UUID? = nil, sessionId: UUID? = nil) -> AgentEvent {
        AgentEvent(
            type: .plan,
            content: .plan(PlanEventContent(planId: planId, stepNumber: stepNumber, stepDescription: stepDescription, status: status, reflection: reflection)),
            parentId: parentId,
            sessionId: sessionId
        )
    }

    /// Create a system event
    static func system(level: SystemEventLevel, message: String, details: String? = nil, parentId: UUID? = nil, sessionId: UUID? = nil) -> AgentEvent {
        AgentEvent(
            type: .system,
            content: .system(SystemEventContent(level: level, message: message, details: details)),
            parentId: parentId,
            sessionId: sessionId
        )
    }
}

// MARK: - Display Extensions

extension AgentEvent {
    /// Format timestamp for display
    var formattedTimestamp: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter.string(from: timestamp)
    }

    /// Get a brief summary for display
    var displaySummary: String {
        switch content {
        case .message(let msg):
            return "\(msg.role): \(msg.text.prefix(50))..."
        case .action(let action):
            return "→ \(action.toolName)"
        case .observation(let obs):
            return obs.success ? "✓ \(obs.toolName)" : "✗ \(obs.toolName)"
        case .plan(let plan):
            return "Step \(plan.stepNumber): \(plan.stepDescription.prefix(30))..."
        case .knowledge(let knowledge):
            return "💡 \(knowledge.title)"
        case .datasource(let data):
            return "📊 \(data.source)"
        case .system(let sys):
            return "[\(sys.level.displayName)] \(sys.message.prefix(40))..."
        }
    }
}
