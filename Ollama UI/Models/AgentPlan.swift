//
//  AgentPlan.swift
//  Ollama UI
//
//  Manus-style planning model with numbered steps and status tracking
//

import Foundation

// MARK: - Plan Status

/// Overall status of an agent plan
enum AgentPlanStatus: String, Codable, Equatable {
    case pending       // Plan created but not started
    case active        // Plan is currently being executed
    case completed     // All steps completed successfully
    case failed        // Plan failed at some step
    case paused        // Plan execution paused
    case cancelled     // Plan was cancelled by user

    var displayName: String {
        switch self {
        case .pending: return "Pending"
        case .active: return "Active"
        case .completed: return "Completed"
        case .failed: return "Failed"
        case .paused: return "Paused"
        case .cancelled: return "Cancelled"
        }
    }

    var systemImage: String {
        switch self {
        case .pending: return "circle.dotted"
        case .active: return "play.circle.fill"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .paused: return "pause.circle.fill"
        case .cancelled: return "stop.circle.fill"
        }
    }

    var isActive: Bool {
        self == .active
    }

    var isFinished: Bool {
        self == .completed || self == .failed || self == .cancelled
    }
}

// MARK: - Plan Step Status

/// Status of an individual plan step
enum AgentPlanStepStatus: String, Codable, Equatable {
    case pending       // Step not yet started
    case inProgress    // Step currently executing
    case completed     // Step completed successfully
    case failed        // Step failed
    case skipped       // Step was skipped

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

    var isActive: Bool {
        self == .inProgress
    }

    var isFinished: Bool {
        self == .completed || self == .failed || self == .skipped
    }
}

// MARK: - Plan Step

/// A single step in an agent plan
struct AgentPlanStep: Identifiable, Codable, Equatable {
    let id: UUID
    let number: Int                        // 1-indexed step number
    let description: String                // Pseudocode-style description
    var status: AgentPlanStepStatus
    var toolCalls: [UUID]                  // IDs of tool calls executed for this step
    var startedAt: Date?
    var completedAt: Date?
    var error: String?                     // Error message if failed
    var notes: String?                     // Additional notes or observations
    var reflection: String?                // Post-step reflection

    init(
        id: UUID = UUID(),
        number: Int,
        description: String,
        status: AgentPlanStepStatus = .pending,
        toolCalls: [UUID] = [],
        startedAt: Date? = nil,
        completedAt: Date? = nil,
        error: String? = nil,
        notes: String? = nil,
        reflection: String? = nil
    ) {
        self.id = id
        self.number = number
        self.description = description
        self.status = status
        self.toolCalls = toolCalls
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.error = error
        self.notes = notes
        self.reflection = reflection
    }

    /// Duration of step execution
    var duration: TimeInterval? {
        guard let start = startedAt else { return nil }
        let end = completedAt ?? Date()
        return end.timeIntervalSince(start)
    }

    /// Formatted duration string
    var formattedDuration: String? {
        guard let duration = duration else { return nil }
        if duration < 1 {
            return String(format: "%.0fms", duration * 1000)
        } else if duration < 60 {
            return String(format: "%.1fs", duration)
        } else {
            let minutes = Int(duration / 60)
            let seconds = Int(duration.truncatingRemainder(dividingBy: 60))
            return "\(minutes)m \(seconds)s"
        }
    }

    /// Whether this step is active
    var isActive: Bool {
        status.isActive
    }

    /// Whether this step is finished
    var isFinished: Bool {
        status.isFinished
    }
}

// MARK: - Agent Plan

/// A plan consisting of numbered steps for achieving an objective
struct AgentPlan: Identifiable, Codable, Equatable {
    let id: UUID
    let objective: String                  // What this plan aims to achieve
    var steps: [AgentPlanStep]
    var status: AgentPlanStatus
    let createdAt: Date
    var startedAt: Date?
    var completedAt: Date?
    var sessionId: UUID?                   // Link to agent session
    var summary: String?                   // Post-completion summary

    init(
        id: UUID = UUID(),
        objective: String,
        steps: [AgentPlanStep] = [],
        status: AgentPlanStatus = .pending,
        createdAt: Date = Date(),
        startedAt: Date? = nil,
        completedAt: Date? = nil,
        sessionId: UUID? = nil,
        summary: String? = nil
    ) {
        self.id = id
        self.objective = objective
        self.steps = steps
        self.status = status
        self.createdAt = createdAt
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.sessionId = sessionId
        self.summary = summary
    }

    // MARK: - Computed Properties

    /// Total number of steps
    var totalSteps: Int {
        steps.count
    }

    /// Number of completed steps
    var completedSteps: Int {
        steps.filter { $0.status == .completed }.count
    }

    /// Number of failed steps
    var failedSteps: Int {
        steps.filter { $0.status == .failed }.count
    }

    /// Current step being executed (if any)
    var currentStep: AgentPlanStep? {
        steps.first { $0.status == .inProgress }
    }

    /// Current step number (1-indexed)
    var currentStepNumber: Int? {
        currentStep?.number
    }

    /// Progress as a percentage (0.0 - 1.0)
    var progress: Double {
        guard !steps.isEmpty else { return 0 }
        let finishedCount = steps.filter { $0.isFinished }.count
        return Double(finishedCount) / Double(steps.count)
    }

    /// Progress as a formatted string (e.g., "3/5")
    var progressText: String {
        "\(completedSteps)/\(totalSteps)"
    }

    /// Total duration of plan execution
    var duration: TimeInterval? {
        guard let start = startedAt else { return nil }
        let end = completedAt ?? Date()
        return end.timeIntervalSince(start)
    }

    /// Whether all steps are finished
    var allStepsFinished: Bool {
        steps.allSatisfy { $0.isFinished }
    }

    /// Next pending step (if any)
    var nextPendingStep: AgentPlanStep? {
        steps.first { $0.status == .pending }
    }

    // MARK: - Mutations

    /// Start the plan
    mutating func start() {
        status = .active
        startedAt = Date()
    }

    /// Complete the plan
    mutating func complete(summary: String? = nil) {
        status = .completed
        completedAt = Date()
        self.summary = summary
    }

    /// Fail the plan
    mutating func fail() {
        status = .failed
        completedAt = Date()
    }

    /// Pause the plan
    mutating func pause() {
        status = .paused
    }

    /// Resume the plan
    mutating func resume() {
        status = .active
    }

    /// Cancel the plan
    mutating func cancel() {
        status = .cancelled
        completedAt = Date()
    }

    /// Start a specific step
    mutating func startStep(_ stepNumber: Int) {
        if let index = steps.firstIndex(where: { $0.number == stepNumber }) {
            steps[index].status = .inProgress
            steps[index].startedAt = Date()
        }
    }

    /// Complete a specific step
    mutating func completeStep(_ stepNumber: Int, reflection: String? = nil) {
        if let index = steps.firstIndex(where: { $0.number == stepNumber }) {
            steps[index].status = .completed
            steps[index].completedAt = Date()
            steps[index].reflection = reflection
        }
    }

    /// Fail a specific step
    mutating func failStep(_ stepNumber: Int, error: String) {
        if let index = steps.firstIndex(where: { $0.number == stepNumber }) {
            steps[index].status = .failed
            steps[index].completedAt = Date()
            steps[index].error = error
        }
    }

    /// Skip a specific step
    mutating func skipStep(_ stepNumber: Int, reason: String? = nil) {
        if let index = steps.firstIndex(where: { $0.number == stepNumber }) {
            steps[index].status = .skipped
            steps[index].notes = reason
        }
    }

    /// Add a tool call to a step
    mutating func addToolCall(_ toolCallId: UUID, toStep stepNumber: Int) {
        if let index = steps.firstIndex(where: { $0.number == stepNumber }) {
            steps[index].toolCalls.append(toolCallId)
        }
    }

    /// Get step by number
    func step(_ number: Int) -> AgentPlanStep? {
        steps.first { $0.number == number }
    }

    /// Get step by ID
    func step(id: UUID) -> AgentPlanStep? {
        steps.first { $0.id == id }
    }
}

// MARK: - Plan Parsing

extension AgentPlan {
    /// Parse a plan from LLM response in numbered format
    /// Example format:
    /// 1. Research existing implementations
    /// 2. Design the component structure
    /// 3. Implement the main functionality
    static func parse(from response: String, objective: String) -> AgentPlan {
        var steps: [AgentPlanStep] = []

        // Pattern: lines starting with number followed by period
        let lines = response.components(separatedBy: .newlines)
        let pattern = "^\\s*(\\d+)[\\.\\)]\\s*(.+)$"

        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return AgentPlan(objective: objective, steps: [])
        }

        for line in lines {
            let range = NSRange(line.startIndex..., in: line)
            if let match = regex.firstMatch(in: line, options: [], range: range) {
                if let numberRange = Range(match.range(at: 1), in: line),
                   let descRange = Range(match.range(at: 2), in: line) {
                    let number = Int(line[numberRange]) ?? (steps.count + 1)
                    let description = String(line[descRange]).trimmingCharacters(in: .whitespaces)

                    if !description.isEmpty {
                        let step = AgentPlanStep(
                            number: number,
                            description: description
                        )
                        steps.append(step)
                    }
                }
            }
        }

        // Renumber steps sequentially if needed
        for i in 0..<steps.count {
            steps[i] = AgentPlanStep(
                id: steps[i].id,
                number: i + 1,
                description: steps[i].description
            )
        }

        return AgentPlan(objective: objective, steps: steps)
    }
}

// MARK: - Plan JSON Export

extension AgentPlan {
    /// Export plan as JSON for persistence
    func toJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    /// Load plan from JSON
    static func fromJSON(_ data: Data) throws -> AgentPlan {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(AgentPlan.self, from: data)
    }
}

// MARK: - Plan Markdown Export

extension AgentPlan {
    /// Export plan as Markdown
    func toMarkdown() -> String {
        var md = "# Plan: \(objective)\n\n"
        md += "Status: \(status.displayName)\n"
        md += "Progress: \(progressText)\n"
        md += "Created: \(createdAt.ISO8601Format())\n\n"

        md += "## Steps\n\n"

        for step in steps {
            let statusIcon: String
            switch step.status {
            case .pending: statusIcon = "○"
            case .inProgress: statusIcon = "◐"
            case .completed: statusIcon = "●"
            case .failed: statusIcon = "✗"
            case .skipped: statusIcon = "→"
            }

            md += "\(statusIcon) **\(step.number).** \(step.description)\n"

            if let duration = step.formattedDuration {
                md += "   Duration: \(duration)\n"
            }
            if let error = step.error {
                md += "   Error: \(error)\n"
            }
            if let reflection = step.reflection {
                md += "   Reflection: \(reflection)\n"
            }
            md += "\n"
        }

        if let summary = summary {
            md += "## Summary\n\n\(summary)\n"
        }

        return md
    }
}
