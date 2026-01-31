//
//  AgentSession.swift
//  Ollama UI
//
//  Complete session model capturing the four pillars of agent work:
//  1. Interactions - What agents interact with (conversations)
//  2. Perceptions - What they see (screenshots, browser state, files)
//  3. Memory - What they remember (distilled artifacts, insights)
//  4. Experiences - What they experience (tools, errors, successes)
//

import Foundation
import CoreGraphics

// MARK: - Session Status

enum SessionStatus: String, Codable {
    case active
    case paused
    case completed
    case failed
    case interrupted

    var displayName: String {
        switch self {
        case .active: return "Active"
        case .paused: return "Paused"
        case .completed: return "Completed"
        case .failed: return "Failed"
        case .interrupted: return "Interrupted"
        }
    }

    var systemImage: String {
        switch self {
        case .active: return "play.circle.fill"
        case .paused: return "pause.circle.fill"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .interrupted: return "exclamationmark.triangle.fill"
        }
    }
}

// MARK: - Main Session Model

/// The complete record of an agent's work session
struct AgentSession: Identifiable, Codable {
    let id: UUID
    let chatId: UUID                    // Links to Chat
    let projectId: UUID?                // Links to Project

    // Timing
    let startedAt: Date
    var endedAt: Date?
    var status: SessionStatus

    // The Four Pillars
    var interactions: SessionInteractions
    var perceptions: SessionPerceptions
    var memory: SessionMemory
    var experiences: SessionExperiences

    // Metadata
    var workspacePath: String
    var summary: String?                // AI-generated session summary
    var tags: [String]

    init(
        id: UUID = UUID(),
        chatId: UUID,
        projectId: UUID? = nil,
        startedAt: Date = Date(),
        endedAt: Date? = nil,
        status: SessionStatus = .active,
        interactions: SessionInteractions = SessionInteractions(),
        perceptions: SessionPerceptions = SessionPerceptions(),
        memory: SessionMemory = SessionMemory(),
        experiences: SessionExperiences = SessionExperiences(),
        workspacePath: String,
        summary: String? = nil,
        tags: [String] = []
    ) {
        self.id = id
        self.chatId = chatId
        self.projectId = projectId
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.status = status
        self.interactions = interactions
        self.perceptions = perceptions
        self.memory = memory
        self.experiences = experiences
        self.workspacePath = workspacePath
        self.summary = summary
        self.tags = tags
    }

    /// Duration of the session
    var duration: TimeInterval {
        let end = endedAt ?? Date()
        return end.timeIntervalSince(startedAt)
    }

    /// Formatted duration string
    var formattedDuration: String {
        let totalSeconds = Int(duration)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        } else {
            return String(format: "%d:%02d", minutes, seconds)
        }
    }
}

// MARK: - Pillar 1: Interactions (Conversation Threads)

struct SessionInteractions: Codable {
    /// Reference to messages in this session (stored in Chat)
    var messageIds: [UUID]

    /// Conversation statistics
    var userMessageCount: Int
    var assistantMessageCount: Int
    var totalTokensIn: Int
    var totalTokensOut: Int

    /// Thread navigation (for branching conversations)
    var threadRoots: [UUID]
    var activeThreadId: UUID?

    init(
        messageIds: [UUID] = [],
        userMessageCount: Int = 0,
        assistantMessageCount: Int = 0,
        totalTokensIn: Int = 0,
        totalTokensOut: Int = 0,
        threadRoots: [UUID] = [],
        activeThreadId: UUID? = nil
    ) {
        self.messageIds = messageIds
        self.userMessageCount = userMessageCount
        self.assistantMessageCount = assistantMessageCount
        self.totalTokensIn = totalTokensIn
        self.totalTokensOut = totalTokensOut
        self.threadRoots = threadRoots
        self.activeThreadId = activeThreadId
    }

    /// Add a message to the session
    mutating func addMessage(id: UUID, role: MessageRole, tokensIn: Int? = nil, tokensOut: Int? = nil) {
        messageIds.append(id)

        switch role {
        case .user:
            userMessageCount += 1
        case .assistant:
            assistantMessageCount += 1
        case .system:
            break
        }

        if let tokens = tokensIn {
            totalTokensIn += tokens
        }
        if let tokens = tokensOut {
            totalTokensOut += tokens
        }
    }

    /// Total message count
    var totalMessageCount: Int {
        userMessageCount + assistantMessageCount
    }
}

// MARK: - Pillar 2: Perceptions (What They See)

struct SessionPerceptions: Codable {
    /// Screenshots captured during session
    var screenshots: [SessionScreenshot]

    /// Browser state snapshots
    var browserStates: [BrowserStateSnapshot]

    /// Files viewed during session
    var filesViewed: [FileViewRecord]

    /// Current working context
    var lastBrowserUrl: String?
    var lastViewedFile: String?

    init(
        screenshots: [SessionScreenshot] = [],
        browserStates: [BrowserStateSnapshot] = [],
        filesViewed: [FileViewRecord] = [],
        lastBrowserUrl: String? = nil,
        lastViewedFile: String? = nil
    ) {
        self.screenshots = screenshots
        self.browserStates = browserStates
        self.filesViewed = filesViewed
        self.lastBrowserUrl = lastBrowserUrl
        self.lastViewedFile = lastViewedFile
    }

    /// Add a screenshot to the session
    mutating func addScreenshot(_ screenshot: SessionScreenshot) {
        screenshots.append(screenshot)
        if let url = screenshot.url {
            lastBrowserUrl = url
        }
    }

    /// Record a browser state
    mutating func recordBrowserState(url: String, title: String? = nil, elementCount: Int? = nil, scrollPosition: CGPoint? = nil) {
        let state = BrowserStateSnapshot(
            timestamp: Date(),
            url: url,
            title: title,
            elementCount: elementCount,
            scrollPosition: scrollPosition
        )
        browserStates.append(state)
        lastBrowserUrl = url
    }

    /// Record a file view
    mutating func recordFileView(path: String, lineRange: ClosedRange<Int>? = nil, purpose: String? = nil) {
        let record = FileViewRecord(
            timestamp: Date(),
            path: path,
            lineRange: lineRange,
            purpose: purpose
        )
        filesViewed.append(record)
        lastViewedFile = path
    }
}

struct SessionScreenshot: Identifiable, Codable {
    let id: UUID
    let timestamp: Date
    let filename: String              // Relative path in session folder
    let url: String?                  // URL when captured
    let toolCallId: UUID?             // Associated tool call
    let width: Int
    let height: Int
    var annotation: String?           // What was observed
    var trigger: ScreenshotTrigger    // Why it was captured

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        filename: String,
        url: String? = nil,
        toolCallId: UUID? = nil,
        width: Int,
        height: Int,
        annotation: String? = nil,
        trigger: ScreenshotTrigger = .toolCall
    ) {
        self.id = id
        self.timestamp = timestamp
        self.filename = filename
        self.url = url
        self.toolCallId = toolCallId
        self.width = width
        self.height = height
        self.annotation = annotation
        self.trigger = trigger
    }

    var dimensions: CGSize {
        CGSize(width: width, height: height)
    }
}

enum ScreenshotTrigger: String, Codable {
    case navigation        // Page navigation completed
    case formSubmission    // Form was submitted
    case toolCall          // Browser tool was invoked
    case periodic          // Regular interval capture
    case userRequest       // User explicitly requested
    case error             // Error occurred

    var displayName: String {
        switch self {
        case .navigation: return "Navigation"
        case .formSubmission: return "Form Submit"
        case .toolCall: return "Tool Call"
        case .periodic: return "Auto"
        case .userRequest: return "Manual"
        case .error: return "Error"
        }
    }
}

struct BrowserStateSnapshot: Codable {
    let timestamp: Date
    let url: String
    let title: String?
    let elementCount: Int?
    let scrollX: Double?
    let scrollY: Double?

    init(
        timestamp: Date = Date(),
        url: String,
        title: String? = nil,
        elementCount: Int? = nil,
        scrollPosition: CGPoint? = nil
    ) {
        self.timestamp = timestamp
        self.url = url
        self.title = title
        self.elementCount = elementCount
        if let pos = scrollPosition {
            self.scrollX = Double(pos.x)
            self.scrollY = Double(pos.y)
        } else {
            self.scrollX = nil
            self.scrollY = nil
        }
    }

    var scrollPosition: CGPoint? {
        guard let x = scrollX, let y = scrollY else { return nil }
        return CGPoint(x: x, y: y)
    }
}

struct FileViewRecord: Codable {
    let timestamp: Date
    let path: String
    let lineStart: Int?
    let lineEnd: Int?
    let purpose: String?

    init(
        timestamp: Date = Date(),
        path: String,
        lineRange: ClosedRange<Int>? = nil,
        purpose: String? = nil
    ) {
        self.timestamp = timestamp
        self.path = path
        self.lineStart = lineRange?.lowerBound
        self.lineEnd = lineRange?.upperBound
        self.purpose = purpose
    }

    var lineRange: ClosedRange<Int>? {
        guard let start = lineStart, let end = lineEnd else { return nil }
        return start...end
    }
}

// MARK: - Pillar 3: Memory (Distilled Artifacts)

struct SessionMemory: Codable {
    /// Key insights learned during session
    var insights: [SessionInsight]

    /// Context that was useful
    var contextItems: [ContextItem]

    /// Decisions made and their rationale
    var decisions: [SessionDecision]

    /// Errors encountered and lessons learned
    var lessons: [SessionLesson]

    /// User preferences observed
    var observedPreferences: [String: String]

    /// AI-generated summary (populated at end of session)
    var sessionSummary: String?

    init(
        insights: [SessionInsight] = [],
        contextItems: [ContextItem] = [],
        decisions: [SessionDecision] = [],
        lessons: [SessionLesson] = [],
        observedPreferences: [String: String] = [:],
        sessionSummary: String? = nil
    ) {
        self.insights = insights
        self.contextItems = contextItems
        self.decisions = decisions
        self.lessons = lessons
        self.observedPreferences = observedPreferences
        self.sessionSummary = sessionSummary
    }

    /// Add an insight
    mutating func addInsight(_ insight: SessionInsight) {
        insights.append(insight)
    }

    /// Record a decision
    mutating func recordDecision(decision: String, rationale: String, alternatives: [String]? = nil) {
        let d = SessionDecision(
            timestamp: Date(),
            decision: decision,
            rationale: rationale,
            alternatives: alternatives,
            outcome: nil
        )
        decisions.append(d)
    }

    /// Record a lesson learned from an error
    mutating func recordLesson(error: String, resolution: String? = nil, prevention: String? = nil) {
        let lesson = SessionLesson(
            timestamp: Date(),
            error: error,
            resolution: resolution,
            preventionStrategy: prevention
        )
        lessons.append(lesson)
    }

    /// Total number of memory items
    var totalItems: Int {
        insights.count + contextItems.count + decisions.count + lessons.count
    }
}

struct SessionInsight: Identifiable, Codable {
    let id: UUID
    let timestamp: Date
    let category: InsightCategory
    let title: String
    let content: String
    let source: InsightSource
    let confidence: Double             // 0.0-1.0
    var isPromoted: Bool               // Promoted to global Memory

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        category: InsightCategory,
        title: String,
        content: String,
        source: InsightSource,
        confidence: Double = 0.8,
        isPromoted: Bool = false
    ) {
        self.id = id
        self.timestamp = timestamp
        self.category = category
        self.title = title
        self.content = content
        self.source = source
        self.confidence = confidence
        self.isPromoted = isPromoted
    }
}

enum InsightCategory: String, Codable, CaseIterable {
    case codePattern
    case userPreference
    case projectStructure
    case apiUsage
    case errorPattern
    case bestPractice

    var displayName: String {
        switch self {
        case .codePattern: return "Code Pattern"
        case .userPreference: return "User Preference"
        case .projectStructure: return "Project Structure"
        case .apiUsage: return "API Usage"
        case .errorPattern: return "Error Pattern"
        case .bestPractice: return "Best Practice"
        }
    }

    var systemImage: String {
        switch self {
        case .codePattern: return "curlybraces"
        case .userPreference: return "person.fill"
        case .projectStructure: return "folder.fill"
        case .apiUsage: return "network"
        case .errorPattern: return "exclamationmark.triangle"
        case .bestPractice: return "star.fill"
        }
    }
}

enum InsightSource: Codable, Equatable {
    case conversation(messageId: UUID)
    case toolResult(toolCallId: UUID)
    case fileContent(path: String)
    case browserContent(url: String)
    case userFeedback
    case inference

    private enum CodingKeys: String, CodingKey {
        case type, messageId, toolCallId, path, url
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)

        switch type {
        case "conversation":
            let id = try container.decode(UUID.self, forKey: .messageId)
            self = .conversation(messageId: id)
        case "toolResult":
            let id = try container.decode(UUID.self, forKey: .toolCallId)
            self = .toolResult(toolCallId: id)
        case "fileContent":
            let path = try container.decode(String.self, forKey: .path)
            self = .fileContent(path: path)
        case "browserContent":
            let url = try container.decode(String.self, forKey: .url)
            self = .browserContent(url: url)
        case "userFeedback":
            self = .userFeedback
        case "inference":
            self = .inference
        default:
            self = .inference
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        switch self {
        case .conversation(let messageId):
            try container.encode("conversation", forKey: .type)
            try container.encode(messageId, forKey: .messageId)
        case .toolResult(let toolCallId):
            try container.encode("toolResult", forKey: .type)
            try container.encode(toolCallId, forKey: .toolCallId)
        case .fileContent(let path):
            try container.encode("fileContent", forKey: .type)
            try container.encode(path, forKey: .path)
        case .browserContent(let url):
            try container.encode("browserContent", forKey: .type)
            try container.encode(url, forKey: .url)
        case .userFeedback:
            try container.encode("userFeedback", forKey: .type)
        case .inference:
            try container.encode("inference", forKey: .type)
        }
    }
}

struct ContextItem: Codable, Identifiable {
    let id: UUID
    let key: String
    let value: String
    let source: String
    let timestamp: Date

    init(
        id: UUID = UUID(),
        key: String,
        value: String,
        source: String,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.key = key
        self.value = value
        self.source = source
        self.timestamp = timestamp
    }
}

struct SessionDecision: Codable, Identifiable {
    let id: UUID
    let timestamp: Date
    let decision: String
    let rationale: String
    let alternatives: [String]?
    var outcome: DecisionOutcome?

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        decision: String,
        rationale: String,
        alternatives: [String]? = nil,
        outcome: DecisionOutcome? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.decision = decision
        self.rationale = rationale
        self.alternatives = alternatives
        self.outcome = outcome
    }
}

enum DecisionOutcome: String, Codable {
    case successful
    case partialSuccess
    case failed
    case pending
    case revised
}

struct SessionLesson: Codable, Identifiable {
    let id: UUID
    let timestamp: Date
    let error: String
    let resolution: String?
    let preventionStrategy: String?

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        error: String,
        resolution: String? = nil,
        preventionStrategy: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.error = error
        self.resolution = resolution
        self.preventionStrategy = preventionStrategy
    }
}

// MARK: - Pillar 4: Experiences (Tool Invocations)

struct SessionExperiences: Codable {
    /// All tool calls in order (references to ToolCallRecord)
    var toolCallIds: [UUID]

    /// Grouped by plan step
    var stepExecutions: [StepExecution]

    /// Summary statistics
    var stats: ExperienceStats

    /// Errors encountered
    var errors: [ExperienceError]

    init(
        toolCallIds: [UUID] = [],
        stepExecutions: [StepExecution] = [],
        stats: ExperienceStats = ExperienceStats(),
        errors: [ExperienceError] = []
    ) {
        self.toolCallIds = toolCallIds
        self.stepExecutions = stepExecutions
        self.stats = stats
        self.errors = errors
    }

    /// Record a tool call
    mutating func recordToolCall(id: UUID, tool: String, success: Bool, executionTime: TimeInterval) {
        toolCallIds.append(id)
        stats.totalToolCalls += 1

        if success {
            stats.successfulCalls += 1
        } else {
            stats.failedCalls += 1
        }

        stats.totalExecutionTime += executionTime
        stats.toolUsageCounts[tool, default: 0] += 1
    }

    /// Record an error
    mutating func recordError(toolName: String, toolCallId: UUID, message: String, recovery: String? = nil) {
        let error = ExperienceError(
            timestamp: Date(),
            toolName: toolName,
            toolCallId: toolCallId,
            errorMessage: message,
            recoveryAction: recovery,
            resolved: false
        )
        errors.append(error)
    }

    /// Mark an error as resolved
    mutating func resolveError(toolCallId: UUID) {
        if let index = errors.firstIndex(where: { $0.toolCallId == toolCallId }) {
            errors[index].resolved = true
        }
    }
}

struct StepExecution: Codable, Identifiable {
    let id: UUID
    let planStepNumber: Int
    let description: String
    var toolCallIds: [UUID]
    let startedAt: Date
    var completedAt: Date?
    var status: PlanStepStatus
    var reflection: String?

    init(
        id: UUID = UUID(),
        planStepNumber: Int,
        description: String,
        toolCallIds: [UUID] = [],
        startedAt: Date = Date(),
        completedAt: Date? = nil,
        status: PlanStepStatus = .pending,
        reflection: String? = nil
    ) {
        self.id = id
        self.planStepNumber = planStepNumber
        self.description = description
        self.toolCallIds = toolCallIds
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.status = status
        self.reflection = reflection
    }

    var duration: TimeInterval? {
        guard let end = completedAt else { return nil }
        return end.timeIntervalSince(startedAt)
    }
}

struct ExperienceStats: Codable {
    var totalToolCalls: Int
    var successfulCalls: Int
    var failedCalls: Int
    var totalExecutionTime: TimeInterval
    var toolUsageCounts: [String: Int]

    init(
        totalToolCalls: Int = 0,
        successfulCalls: Int = 0,
        failedCalls: Int = 0,
        totalExecutionTime: TimeInterval = 0,
        toolUsageCounts: [String: Int] = [:]
    ) {
        self.totalToolCalls = totalToolCalls
        self.successfulCalls = successfulCalls
        self.failedCalls = failedCalls
        self.totalExecutionTime = totalExecutionTime
        self.toolUsageCounts = toolUsageCounts
    }

    var successRate: Double {
        guard totalToolCalls > 0 else { return 1.0 }
        return Double(successfulCalls) / Double(totalToolCalls)
    }

    var averageExecutionTime: TimeInterval {
        guard totalToolCalls > 0 else { return 0 }
        return totalExecutionTime / Double(totalToolCalls)
    }

    var mostUsedTool: String? {
        toolUsageCounts.max(by: { $0.value < $1.value })?.key
    }
}

struct ExperienceError: Codable, Identifiable {
    let id: UUID
    let timestamp: Date
    let toolName: String
    let toolCallId: UUID
    let errorMessage: String
    let recoveryAction: String?
    var resolved: Bool

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        toolName: String,
        toolCallId: UUID,
        errorMessage: String,
        recoveryAction: String? = nil,
        resolved: Bool = false
    ) {
        self.id = id
        self.timestamp = timestamp
        self.toolName = toolName
        self.toolCallId = toolCallId
        self.errorMessage = errorMessage
        self.recoveryAction = recoveryAction
        self.resolved = resolved
    }
}

// MARK: - Timeline Entry (Unified view of session activity)

/// A unified entry for displaying session activity in a timeline
enum SessionTimelineEntry: Identifiable {
    case message(id: UUID, role: MessageRole, preview: String, timestamp: Date)
    case screenshot(SessionScreenshot)
    case toolCall(id: UUID, tool: String, success: Bool?, timestamp: Date, duration: TimeInterval?)
    case planStep(stepNumber: Int, description: String, status: PlanStepStatus, timestamp: Date)
    case insight(SessionInsight)
    case error(ExperienceError)
    case browserNavigation(url: String, title: String?, timestamp: Date)
    case fileView(FileViewRecord)

    var id: UUID {
        switch self {
        case .message(let id, _, _, _): return id
        case .screenshot(let s): return s.id
        case .toolCall(let id, _, _, _, _): return id
        case .planStep(let step, _, _, _): return UUID(uuidString: "00000000-0000-0000-0000-\(String(format: "%012d", step))") ?? UUID()
        case .insight(let i): return i.id
        case .error(let e): return e.id
        case .browserNavigation(let url, _, _): return UUID(uuidString: url.hashValue.description) ?? UUID()
        case .fileView(let f): return UUID(uuidString: f.path.hashValue.description) ?? UUID()
        }
    }

    var timestamp: Date {
        switch self {
        case .message(_, _, _, let t): return t
        case .screenshot(let s): return s.timestamp
        case .toolCall(_, _, _, let t, _): return t
        case .planStep(_, _, _, let t): return t
        case .insight(let i): return i.timestamp
        case .error(let e): return e.timestamp
        case .browserNavigation(_, _, let t): return t
        case .fileView(let f): return f.timestamp
        }
    }

    var entryType: SessionTimelineEntryType {
        switch self {
        case .message: return .message
        case .screenshot: return .screenshot
        case .toolCall: return .toolCall
        case .planStep: return .planStep
        case .insight: return .insight
        case .error: return .error
        case .browserNavigation: return .navigation
        case .fileView: return .fileView
        }
    }
}

enum SessionTimelineEntryType: String, CaseIterable {
    case message
    case screenshot
    case toolCall
    case planStep
    case insight
    case error
    case navigation
    case fileView

    var displayName: String {
        switch self {
        case .message: return "Messages"
        case .screenshot: return "Screenshots"
        case .toolCall: return "Tools"
        case .planStep: return "Plan Steps"
        case .insight: return "Insights"
        case .error: return "Errors"
        case .navigation: return "Navigation"
        case .fileView: return "Files"
        }
    }

    var systemImage: String {
        switch self {
        case .message: return "bubble.left"
        case .screenshot: return "camera"
        case .toolCall: return "wrench"
        case .planStep: return "list.number"
        case .insight: return "lightbulb"
        case .error: return "exclamationmark.triangle"
        case .navigation: return "globe"
        case .fileView: return "doc"
        }
    }
}
