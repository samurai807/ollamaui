//
//  ToolResult.swift
//  Ollama UI
//
//  Unified result type for tool execution
//

import Foundation

/// Represents the result of a tool execution
struct ToolResult: Codable {
    /// Whether the tool executed successfully
    let success: Bool

    /// The output content from the tool (on success)
    let output: String?

    /// Error message (on failure)
    let error: String?

    /// Time taken to execute the tool in seconds
    let executionTime: TimeInterval

    /// Additional metadata about the execution
    let metadata: [String: AnyCodableValue]?

    /// Create a successful result
    static func success(output: String, executionTime: TimeInterval = 0, metadata: [String: AnyCodableValue]? = nil) -> ToolResult {
        ToolResult(
            success: true,
            output: output,
            error: nil,
            executionTime: executionTime,
            metadata: metadata
        )
    }

    /// Create a failure result
    static func failure(error: String, executionTime: TimeInterval = 0, metadata: [String: AnyCodableValue]? = nil) -> ToolResult {
        ToolResult(
            success: false,
            output: nil,
            error: error,
            executionTime: executionTime,
            metadata: metadata
        )
    }

    /// Create a failure result from an Error
    static func failure(from error: Error, executionTime: TimeInterval = 0, metadata: [String: AnyCodableValue]? = nil) -> ToolResult {
        ToolResult(
            success: false,
            output: nil,
            error: error.localizedDescription,
            executionTime: executionTime,
            metadata: metadata
        )
    }
}

extension ToolResult {
    /// Format the result for inclusion in LLM conversation
    var formattedForLLM: String {
        if success {
            return """
            Tool execution successful.
            Output:
            \(output ?? "(empty)")
            """
        } else {
            return """
            Tool execution failed.
            Error: \(error ?? "Unknown error")
            """
        }
    }

    /// Format as a compact single-line status
    var statusLine: String {
        if success {
            let outputPreview = output.map { String($0.prefix(100)) } ?? "(empty)"
            return "OK: \(outputPreview)\(output?.count ?? 0 > 100 ? "..." : "")"
        } else {
            return "ERROR: \(error ?? "Unknown error")"
        }
    }
}

/// Result with additional context for tool call tracking
struct TrackedToolResult {
    let toolName: String
    let arguments: [String: Any]
    let result: ToolResult
    let timestamp: Date

    init(toolName: String, arguments: [String: Any], result: ToolResult, timestamp: Date = Date()) {
        self.toolName = toolName
        self.arguments = arguments
        self.result = result
        self.timestamp = timestamp
    }
}
