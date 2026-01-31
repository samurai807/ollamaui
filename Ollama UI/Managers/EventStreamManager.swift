//
//  EventStreamManager.swift
//  Ollama UI
//
//  Manus-style event stream manager for agent operations
//

import Foundation
import SwiftUI
import Combine

/// Manages the agent event stream with persistence and subscription support
@MainActor
class EventStreamManager: ObservableObject {
    static let shared = EventStreamManager()

    // MARK: - Session Integration

    private let sessionManager = SessionManager.shared

    // MARK: - Published Properties

    @Published private(set) var events: [AgentEvent] = []
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?

    // MARK: - Filtering

    @Published var typeFilter: Set<AgentEventType> = Set(AgentEventType.allCases)
    @Published var searchQuery: String = ""

    /// Filtered events based on current type filter and search query
    var filteredEvents: [AgentEvent] {
        events.filter { event in
            // Type filter
            guard typeFilter.contains(event.type) else { return false }

            // Search filter
            if !searchQuery.isEmpty {
                let summary = event.displaySummary.lowercased()
                let query = searchQuery.lowercased()
                if !summary.contains(query) { return false }
            }

            return true
        }
    }

    // MARK: - Session State

    private var currentSessionId: UUID?
    private var sessionPath: URL?
    private var subscribers: [UUID: (AgentEvent) -> Void] = [:]

    // MARK: - Initialization

    init() {}

    // MARK: - Session Management

    /// Start a new event stream session
    func startSession(sessionId: UUID, workspacePath: URL) {
        currentSessionId = sessionId
        sessionPath = workspacePath.appendingPathComponent("events.json")
        events = []

        // Emit session start event
        emit(.system(level: .info, message: "Session started", sessionId: sessionId))
    }

    /// End the current session
    func endSession() {
        guard let sessionId = currentSessionId else { return }

        // Emit session end event
        emit(.system(level: .info, message: "Session ended", sessionId: sessionId))

        // Persist final state
        Task {
            await persistEvents()
        }

        currentSessionId = nil
        sessionPath = nil
    }

    /// Load events from a previous session
    func loadSession(workspacePath: URL) async {
        let eventsPath = workspacePath.appendingPathComponent("events.json")

        guard FileManager.default.fileExists(atPath: eventsPath.path) else {
            return
        }

        isLoading = true
        defer { isLoading = false }

        do {
            let data = try Data(contentsOf: eventsPath)
            let loadedEvents = try JSONDecoder().decode([AgentEvent].self, from: data)
            events = loadedEvents
        } catch {
            errorMessage = "Failed to load events: \(error.localizedDescription)"
            print("[EventStream] Error loading events: \(error)")
        }
    }

    // MARK: - Event Emission

    /// Emit a new event to the stream
    func emit(_ event: AgentEvent) {
        events.append(event)

        // Notify subscribers
        for (_, handler) in subscribers {
            handler(event)
        }

        // Persist periodically (every 10 events)
        if events.count % 10 == 0 {
            Task {
                await persistEvents()
            }
        }

        #if DEBUG
        print("[EventStream] \(event.formattedTimestamp) [\(event.type.displayName)] \(event.displaySummary)")
        #endif
    }

    // MARK: - Convenience Emission Methods

    /// Emit a message event
    func emitMessage(role: String, text: String, messageId: UUID? = nil, tokensIn: Int? = nil, tokensOut: Int? = nil) {
        let event = AgentEvent.message(
            role: role,
            text: text,
            messageId: messageId,
            sessionId: currentSessionId
        )
        emit(event)

        // Update session interactions
        if let msgId = messageId {
            let messageRole: MessageRole = role == "user" ? .user : (role == "assistant" ? .assistant : .system)
            Task {
                try? await sessionManager.recordMessage(
                    id: msgId,
                    role: messageRole,
                    tokensIn: tokensIn,
                    tokensOut: tokensOut
                )
            }
        }
    }

    /// Emit an action event (before tool execution)
    func emitAction(toolName: String, arguments: [String: AnyCodableValue], toolCallId: UUID, planStepNumber: Int? = nil) {
        let event = AgentEvent.action(
            toolName: toolName,
            arguments: arguments,
            toolCallId: toolCallId,
            planStepNumber: planStepNumber,
            sessionId: currentSessionId
        )
        emit(event)
    }

    /// Emit an action event from a ToolCallRecord
    func emitAction(from record: ToolCallRecord, planStepNumber: Int? = nil) {
        emitAction(
            toolName: record.tool,
            arguments: record.arguments,
            toolCallId: record.id,
            planStepNumber: planStepNumber
        )
    }

    /// Emit an observation event (after tool execution)
    func emitObservation(toolName: String, result: ToolResultRecord, toolCallId: UUID) {
        let event = AgentEvent.observation(
            toolName: toolName,
            result: result,
            toolCallId: toolCallId,
            sessionId: currentSessionId
        )
        emit(event)

        // Update session experiences
        Task {
            try? await sessionManager.recordToolCall(
                id: toolCallId,
                tool: toolName,
                success: result.success,
                executionTime: result.executionTime
            )

            // Record error if failed
            if !result.success, let errorMsg = result.error {
                try? await sessionManager.recordError(
                    toolName: toolName,
                    toolCallId: toolCallId,
                    message: errorMsg
                )
            }
        }
    }

    /// Emit an observation event from a ToolCallRecord with result
    func emitObservation(from record: ToolCallRecord) {
        guard let result = record.result else { return }
        emitObservation(toolName: record.tool, result: result, toolCallId: record.id)
    }

    /// Emit a plan event
    func emitPlanStep(planId: UUID, stepNumber: Int, stepDescription: String, status: PlanStepStatus, reflection: String? = nil) {
        let event = AgentEvent.plan(
            planId: planId,
            stepNumber: stepNumber,
            stepDescription: stepDescription,
            status: status,
            reflection: reflection,
            sessionId: currentSessionId
        )
        emit(event)
    }

    /// Emit a system event
    func emitSystem(level: SystemEventLevel, message: String, details: String? = nil) {
        let event = AgentEvent.system(
            level: level,
            message: message,
            details: details,
            sessionId: currentSessionId
        )
        emit(event)
    }

    /// Emit an error event
    func emitError(_ message: String, details: String? = nil) {
        emitSystem(level: .error, message: message, details: details)
    }

    /// Emit a warning event
    func emitWarning(_ message: String, details: String? = nil) {
        emitSystem(level: .warning, message: message, details: details)
    }

    /// Emit an info event
    func emitInfo(_ message: String, details: String? = nil) {
        emitSystem(level: .info, message: message, details: details)
    }

    // MARK: - Subscription

    /// Subscribe to new events
    /// - Returns: A subscription ID that can be used to unsubscribe
    @discardableResult
    func subscribe(_ handler: @escaping (AgentEvent) -> Void) -> UUID {
        let id = UUID()
        subscribers[id] = handler
        return id
    }

    /// Unsubscribe from events
    func unsubscribe(_ id: UUID) {
        subscribers.removeValue(forKey: id)
    }

    // MARK: - Query Methods

    /// Get events of a specific type
    func getEvents(ofType type: AgentEventType) -> [AgentEvent] {
        events.filter { $0.type == type }
    }

    /// Get events within a time range
    func getEvents(from startDate: Date, to endDate: Date) -> [AgentEvent] {
        events.filter { $0.timestamp >= startDate && $0.timestamp <= endDate }
    }

    /// Get events related to a specific tool call
    func getEvents(forToolCallId toolCallId: UUID) -> [AgentEvent] {
        events.filter { event in
            switch event.content {
            case .action(let action):
                return action.toolCallId == toolCallId
            case .observation(let observation):
                return observation.toolCallId == toolCallId
            default:
                return false
            }
        }
    }

    /// Get events for a specific plan step
    func getEvents(forPlanStep stepNumber: Int) -> [AgentEvent] {
        events.filter { event in
            switch event.content {
            case .plan(let plan):
                return plan.stepNumber == stepNumber
            case .action(let action):
                return action.planStepNumber == stepNumber
            default:
                return false
            }
        }
    }

    /// Get the most recent events
    func getRecentEvents(count: Int = 50) -> [AgentEvent] {
        Array(events.suffix(count))
    }

    /// Get action/observation pairs for a tool call
    func getToolCallEvents(toolCallId: UUID) -> (action: AgentEvent?, observation: AgentEvent?) {
        var action: AgentEvent?
        var observation: AgentEvent?

        for event in events {
            switch event.content {
            case .action(let a) where a.toolCallId == toolCallId:
                action = event
            case .observation(let o) where o.toolCallId == toolCallId:
                observation = event
            default:
                continue
            }
        }

        return (action, observation)
    }

    // MARK: - Statistics

    /// Get event counts by type
    var eventCountsByType: [AgentEventType: Int] {
        var counts: [AgentEventType: Int] = [:]
        for type in AgentEventType.allCases {
            counts[type] = events.filter { $0.type == type }.count
        }
        return counts
    }

    /// Get total number of events
    var totalEventCount: Int {
        events.count
    }

    /// Get success rate for tool executions
    var toolSuccessRate: Double {
        let observations = getEvents(ofType: .observation)
        guard !observations.isEmpty else { return 1.0 }

        let successCount = observations.filter { event in
            if case .observation(let obs) = event.content {
                return obs.success
            }
            return false
        }.count

        return Double(successCount) / Double(observations.count)
    }

    /// Get average tool execution time
    var averageToolExecutionTime: TimeInterval {
        let observations = getEvents(ofType: .observation)
        guard !observations.isEmpty else { return 0 }

        let totalTime = observations.reduce(0.0) { total, event in
            if case .observation(let obs) = event.content {
                return total + obs.executionTime
            }
            return total
        }

        return totalTime / Double(observations.count)
    }

    // MARK: - Persistence

    /// Persist events to file
    private func persistEvents() async {
        guard let path = sessionPath else { return }

        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601

            let data = try encoder.encode(events)
            try data.write(to: path, options: .atomic)
        } catch {
            print("[EventStream] Error persisting events: \(error)")
        }
    }

    /// Clear all events
    func clearEvents() {
        events = []

        if let path = sessionPath {
            try? FileManager.default.removeItem(at: path)
        }
    }

    // MARK: - Export

    /// Export events as JSON string
    func exportAsJSON() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        let data = try encoder.encode(events)
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    /// Export events as Markdown timeline
    func exportAsMarkdown() -> String {
        var markdown = "# Agent Event Timeline\n\n"
        markdown += "Generated: \(Date().ISO8601Format())\n\n"
        markdown += "---\n\n"

        for event in events {
            let time = event.formattedTimestamp
            let summary = event.displaySummary

            markdown += "### \(time) - \(event.type.displayName)\n\n"
            markdown += "\(summary)\n\n"

            // Add details based on type
            switch event.content {
            case .action(let action):
                markdown += "**Tool:** `\(action.toolName)`\n\n"
                if !action.arguments.isEmpty {
                    markdown += "**Arguments:**\n```json\n"
                    if let jsonData = try? JSONEncoder().encode(action.arguments),
                       let jsonString = String(data: jsonData, encoding: .utf8) {
                        markdown += jsonString
                    }
                    markdown += "\n```\n\n"
                }
            case .observation(let obs):
                markdown += "**Status:** \(obs.success ? "✓ Success" : "✗ Failed")\n\n"
                markdown += "**Execution Time:** \(String(format: "%.2fms", obs.executionTime * 1000))\n\n"
                if let output = obs.output, !output.isEmpty {
                    markdown += "**Output:**\n```\n\(output.prefix(500))\n```\n\n"
                }
                if let error = obs.error {
                    markdown += "**Error:**\n```\n\(error)\n```\n\n"
                }
            case .plan(let plan):
                markdown += "**Step \(plan.stepNumber):** \(plan.stepDescription)\n\n"
                markdown += "**Status:** \(plan.status.displayName)\n\n"
                if let reflection = plan.reflection {
                    markdown += "**Reflection:** \(reflection)\n\n"
                }
            default:
                break
            }

            markdown += "---\n\n"
        }

        return markdown
    }
}
