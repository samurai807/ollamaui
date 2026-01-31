//
//  StartNewSessionTool.swift
//  Ollama UI
//
//  Tool for starting a new conversation session while keeping the same model
//

import Foundation

/// Notification posted when a new session should be started
extension Notification.Name {
    static let startNewSession = Notification.Name("startNewSession")
}

/// Tool for starting a new conversation session with the same model
struct StartNewSessionTool: AgentTool {
    // MARK: - Tool Definition

    static var name: String { "start_new_session" }

    static var description: String {
        """
        Start a fresh new conversation session. The new conversation will use the same model that is currently selected. \
        Use this when the user wants to start over, begin a new topic, or explicitly asks to "start a new session" or "new chat". \
        This clears the conversation history and begins fresh while maintaining the current model selection.
        """
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "reason",
                type: .string,
                description: "Optional reason for starting a new session (e.g., 'user requested', 'topic change')",
                required: false
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Start a new session",
                arguments: [
                    "reason": AnyCodableValue("user requested")
                ],
                expectedOutput: "New session started. The conversation will continue in a fresh chat with the same model."
            ),
            ToolExample(
                description: "Start fresh conversation",
                arguments: [:],
                expectedOutput: "New session started. The conversation will continue in a fresh chat with the same model."
            )
        ]
    }

    // MARK: - Execution

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let startTime = Date()

        let reason = arguments["reason"] as? String ?? "user requested"

        // Post notification to create new session
        // The UI layer (ContentView) will listen for this and use the current chat's model
        await MainActor.run {
            NotificationCenter.default.post(
                name: .startNewSession,
                object: nil,
                userInfo: [
                    "reason": reason
                ]
            )
        }

        let executionTime = Date().timeIntervalSince(startTime)

        return ToolResult.success(
            output: "New session started. The conversation will now continue in a fresh chat with the same model.",
            executionTime: executionTime,
            metadata: [
                "reason": AnyCodableValue(reason),
                "action": AnyCodableValue("new_session_created")
            ]
        )
    }
}
