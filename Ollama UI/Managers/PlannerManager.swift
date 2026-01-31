//
//  PlannerManager.swift
//  Ollama UI
//
//  Manus-style planning manager for generating and tracking execution plans
//

import Foundation
import SwiftUI

/// Manages plan generation and execution tracking
@MainActor
class PlannerManager: ObservableObject {
    static let shared = PlannerManager()

    // MARK: - Published Properties

    @Published private(set) var currentPlan: AgentPlan?
    @Published private(set) var planHistory: [AgentPlan] = []
    @Published private(set) var isGeneratingPlan = false
    @Published var errorMessage: String?

    // MARK: - Dependencies

    private let ollamaAPI = OllamaAPI()
    private let eventStream = EventStreamManager.shared
    private var sessionPath: URL?

    // MARK: - Initialization

    init() {}

    // MARK: - Session Management

    /// Set the session path for plan persistence
    func setSessionPath(_ path: URL) {
        sessionPath = path
        Task {
            await loadCurrentPlan()
        }
    }

    /// Load current plan from session
    private func loadCurrentPlan() async {
        guard let sessionPath = sessionPath else { return }
        let planPath = sessionPath.appendingPathComponent("plan").appendingPathComponent("plan.json")

        guard FileManager.default.fileExists(atPath: planPath.path) else { return }

        do {
            let data = try Data(contentsOf: planPath)
            currentPlan = try AgentPlan.fromJSON(data)
        } catch {
            print("[PlannerManager] Error loading plan: \(error)")
        }
    }

    /// Save current plan to session
    private func saveCurrentPlan() async {
        guard let plan = currentPlan, let sessionPath = sessionPath else { return }

        let planDir = sessionPath.appendingPathComponent("plan")
        let planPath = planDir.appendingPathComponent("plan.json")

        do {
            try FileManager.default.createDirectory(at: planDir, withIntermediateDirectories: true)
            let data = try plan.toJSON()
            try data.write(to: planPath, options: .atomic)

            // Also save markdown version for human readability
            let mdPath = planDir.appendingPathComponent("plan.md")
            try plan.toMarkdown().write(to: mdPath, atomically: true, encoding: .utf8)
        } catch {
            print("[PlannerManager] Error saving plan: \(error)")
        }
    }

    // MARK: - Plan Generation

    /// Generate a plan for the given objective
    func generatePlan(objective: String, model: String, context: String? = nil) async throws -> AgentPlan {
        isGeneratingPlan = true
        errorMessage = nil

        defer { isGeneratingPlan = false }

        let prompt = buildPlanningPrompt(objective: objective, context: context)
        let messages: [[String: Any]] = [
            ["role": "system", "content": planningSystemPrompt],
            ["role": "user", "content": prompt]
        ]

        var responseContent = ""

        // Stream the response
        for try await chunk in ollamaAPI.streamChat(
            model: model,
            messages: messages,
            settings: ChatSettings(),
            tools: nil,
            toolChoice: nil
        ) {
            // Accumulate content from each streamed chunk
            responseContent += chunk.message.content
        }

        // Parse the plan from the response
        let plan = AgentPlan.parse(from: responseContent, objective: objective)

        if plan.steps.isEmpty {
            throw PlannerError.noStepsGenerated
        }

        // Set as current plan
        currentPlan = plan
        await saveCurrentPlan()

        // Emit plan events for each step
        for step in plan.steps {
            eventStream.emitPlanStep(
                planId: plan.id,
                stepNumber: step.number,
                stepDescription: step.description,
                status: .pending
            )
        }

        return plan
    }

    /// Generate a plan with improved context from tool definitions
    func generatePlanWithToolContext(
        objective: String,
        model: String,
        availableTools: [String],
        workspaceInfo: String?
    ) async throws -> AgentPlan {
        var context = ""

        if !availableTools.isEmpty {
            context += "Available tools: \(availableTools.joined(separator: ", "))\n"
        }

        if let workspace = workspaceInfo {
            context += "Workspace: \(workspace)\n"
        }

        return try await generatePlan(objective: objective, model: model, context: context)
    }

    // MARK: - Plan Execution Tracking

    /// Start executing the current plan
    func startPlan() {
        guard var plan = currentPlan else { return }
        plan.start()
        currentPlan = plan

        eventStream.emitInfo("Plan execution started: \(plan.objective)")

        Task {
            await saveCurrentPlan()
        }
    }

    /// Mark a step as started
    func startStep(_ stepNumber: Int) {
        guard var plan = currentPlan else { return }
        plan.startStep(stepNumber)
        currentPlan = plan

        if let step = plan.step(stepNumber) {
            eventStream.emitPlanStep(
                planId: plan.id,
                stepNumber: stepNumber,
                stepDescription: step.description,
                status: .inProgress
            )
        }

        Task {
            await saveCurrentPlan()
        }
    }

    /// Mark a step as completed
    func completeStep(_ stepNumber: Int, reflection: String? = nil) {
        guard var plan = currentPlan else { return }
        plan.completeStep(stepNumber, reflection: reflection)
        currentPlan = plan

        if let step = plan.step(stepNumber) {
            eventStream.emitPlanStep(
                planId: plan.id,
                stepNumber: stepNumber,
                stepDescription: step.description,
                status: .completed,
                reflection: reflection
            )
        }

        // Check if all steps are complete
        if plan.allStepsFinished && plan.failedSteps == 0 {
            completePlan()
        }

        Task {
            await saveCurrentPlan()
        }
    }

    /// Mark a step as failed
    func failStep(_ stepNumber: Int, error: String) {
        guard var plan = currentPlan else { return }
        plan.failStep(stepNumber, error: error)
        currentPlan = plan

        if let step = plan.step(stepNumber) {
            eventStream.emitPlanStep(
                planId: plan.id,
                stepNumber: stepNumber,
                stepDescription: step.description,
                status: .failed,
                reflection: "Error: \(error)"
            )
        }

        // Optionally fail the entire plan
        // failPlan() - uncomment if step failure should fail plan

        Task {
            await saveCurrentPlan()
        }
    }

    /// Skip a step
    func skipStep(_ stepNumber: Int, reason: String? = nil) {
        guard var plan = currentPlan else { return }
        plan.skipStep(stepNumber, reason: reason)
        currentPlan = plan

        if let step = plan.step(stepNumber) {
            eventStream.emitPlanStep(
                planId: plan.id,
                stepNumber: stepNumber,
                stepDescription: step.description,
                status: .skipped,
                reflection: reason
            )
        }

        Task {
            await saveCurrentPlan()
        }
    }

    /// Add a tool call to a step
    func addToolCallToStep(_ toolCallId: UUID, stepNumber: Int) {
        guard var plan = currentPlan else { return }
        plan.addToolCall(toolCallId, toStep: stepNumber)
        currentPlan = plan

        Task {
            await saveCurrentPlan()
        }
    }

    /// Complete the plan
    func completePlan(summary: String? = nil) {
        guard var plan = currentPlan else { return }
        plan.complete(summary: summary)
        currentPlan = plan

        // Add to history
        planHistory.append(plan)

        eventStream.emitInfo("Plan completed: \(plan.objective)")

        Task {
            await saveCurrentPlan()
        }
    }

    /// Fail the plan
    func failPlan() {
        guard var plan = currentPlan else { return }
        plan.fail()
        currentPlan = plan

        planHistory.append(plan)

        eventStream.emitError("Plan failed: \(plan.objective)")

        Task {
            await saveCurrentPlan()
        }
    }

    /// Cancel the plan
    func cancelPlan() {
        guard var plan = currentPlan else { return }
        plan.cancel()
        currentPlan = plan

        planHistory.append(plan)

        eventStream.emitWarning("Plan cancelled: \(plan.objective)")

        Task {
            await saveCurrentPlan()
        }
    }

    /// Clear the current plan
    func clearPlan() {
        if let plan = currentPlan {
            planHistory.append(plan)
        }
        currentPlan = nil

        // Remove plan files
        if let sessionPath = sessionPath {
            let planDir = sessionPath.appendingPathComponent("plan")
            try? FileManager.default.removeItem(at: planDir.appendingPathComponent("plan.json"))
            try? FileManager.default.removeItem(at: planDir.appendingPathComponent("plan.md"))
        }
    }

    // MARK: - Auto-Advance

    /// Get the next pending step
    var nextPendingStep: AgentPlanStep? {
        currentPlan?.nextPendingStep
    }

    /// Check if there are more steps to execute
    var hasMoreSteps: Bool {
        currentPlan?.nextPendingStep != nil
    }

    /// Auto-start the next pending step
    func autoAdvance() {
        guard let nextStep = nextPendingStep else { return }
        startStep(nextStep.number)
    }

    // MARK: - Planning Prompts

    private var planningSystemPrompt: String {
        """
        You are a planning assistant. Your task is to break down objectives into clear, numbered steps.

        RULES:
        1. Output ONLY numbered steps (1. Step one, 2. Step two, etc.)
        2. Each step should be a single, actionable task
        3. Steps should be in logical execution order
        4. Keep steps concise but clear
        5. Include 3-10 steps typically
        6. Consider dependencies between steps
        7. Do not include explanatory text outside the numbered list

        EXAMPLE OUTPUT:
        1. Research existing implementations in the codebase
        2. Design the component structure and interfaces
        3. Implement the core functionality
        4. Add error handling and edge cases
        5. Write tests for the new code
        6. Update documentation
        """
    }

    private func buildPlanningPrompt(objective: String, context: String?) -> String {
        var prompt = "Create a step-by-step plan to accomplish the following objective:\n\n"
        prompt += "OBJECTIVE: \(objective)\n"

        if let context = context, !context.isEmpty {
            prompt += "\nCONTEXT:\n\(context)\n"
        }

        prompt += "\nProvide your plan as a numbered list of steps."

        return prompt
    }
}

// MARK: - Errors

enum PlannerError: LocalizedError {
    case noStepsGenerated
    case planNotActive
    case stepNotFound(Int)

    var errorDescription: String? {
        switch self {
        case .noStepsGenerated:
            return "Failed to generate plan steps from LLM response"
        case .planNotActive:
            return "No active plan to modify"
        case .stepNotFound(let step):
            return "Step \(step) not found in plan"
        }
    }
}

// MARK: - Plan Step Extensions for UI

extension AgentPlanStep {
    /// Icon for the step status
    var statusIcon: String {
        status.systemImage
    }

    /// Color for the step status
    var statusColor: Color {
        switch status {
        case .pending: return .gray
        case .inProgress: return .blue
        case .completed: return .green
        case .failed: return .red
        case .skipped: return .orange
        }
    }
}

extension AgentPlan {
    /// Color for the plan status
    var statusColor: Color {
        switch status {
        case .pending: return .gray
        case .active: return .blue
        case .completed: return .green
        case .failed: return .red
        case .paused: return .orange
        case .cancelled: return .gray
        }
    }
}
