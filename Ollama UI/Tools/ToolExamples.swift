//
//  ToolExamples.swift
//  Ollama UI
//
//  Example tool usages for agent learning
//

import Foundation

/// Collection of example tool usages for agent learning
struct ToolExamples {

    // MARK: - Read File Examples

    /// Examples of read_file tool usage
    static let readFileExamples: [AgentToolExample] = [
        AgentToolExample(
            userQuery: "Show me the contents of main.swift",
            toolCall: """
            ```tool_call
            {
              "tool": "read_file",
              "arguments": {
                "file_path": "/workspace/main.swift"
              }
            }
            ```
            """,
            explanation: "Read the entire file to show its contents"
        ),
        AgentToolExample(
            userQuery: "What's on line 50 of the config file?",
            toolCall: """
            ```tool_call
            {
              "tool": "read_file",
              "arguments": {
                "file_path": "/workspace/config.json",
                "start_line": 45,
                "max_lines": 10
              }
            }
            ```
            """,
            explanation: "Read a range around line 50 to show context"
        ),
        AgentToolExample(
            userQuery: "Show me the first 20 lines of the README",
            toolCall: """
            ```tool_call
            {
              "tool": "read_file",
              "arguments": {
                "file_path": "/workspace/README.md",
                "max_lines": 20
              }
            }
            ```
            """,
            explanation: "Read only the first 20 lines"
        )
    ]

    // MARK: - Load URL Examples

    /// Examples of load_url tool usage
    static let loadURLExamples: [AgentToolExample] = [
        AgentToolExample(
            userQuery: "Summarize the content of example.com",
            toolCall: """
            ```tool_call
            {
              "tool": "load_url",
              "arguments": {
                "url": "https://example.com"
              }
            }
            ```
            """,
            explanation: "Fetch the page content as plain text for summarization"
        ),
        AgentToolExample(
            userQuery: "Get the documentation from docs.swift.org",
            toolCall: """
            ```tool_call
            {
              "tool": "load_url",
              "arguments": {
                "url": "https://docs.swift.org",
                "format": "markdown"
              }
            }
            ```
            """,
            explanation: "Fetch as markdown for better readability"
        ),
        AgentToolExample(
            userQuery: "Fetch the API response from api.example.com/status",
            toolCall: """
            ```tool_call
            {
              "tool": "load_url",
              "arguments": {
                "url": "https://api.example.com/status",
                "timeout": 10
              }
            }
            ```
            """,
            explanation: "Fetch API data with a shorter timeout"
        )
    ]

    // MARK: - Combined Examples

    /// Examples showing multiple tool calls
    static let combinedExamples: [AgentToolExample] = [
        AgentToolExample(
            userQuery: "Read the config and then check the documentation URL listed in it",
            toolCall: """
            First, let me read the config file:

            ```tool_call
            {
              "tool": "read_file",
              "arguments": {
                "file_path": "/workspace/config.json"
              }
            }
            ```

            [After receiving the config, I found the documentation URL. Now fetching it:]

            ```tool_call
            {
              "tool": "load_url",
              "arguments": {
                "url": "https://docs.example.com/api"
              }
            }
            ```
            """,
            explanation: "Sequential tool calls - first read config, then fetch URL found in it"
        ),
        AgentToolExample(
            userQuery: "Compare the local README with the online version",
            toolCall: """
            I'll read both the local and online versions:

            ```tool_call
            {
              "tool": "read_file",
              "arguments": {
                "file_path": "/workspace/README.md"
              }
            }
            ```

            ```tool_call
            {
              "tool": "load_url",
              "arguments": {
                "url": "https://raw.githubusercontent.com/user/repo/main/README.md"
              }
            }
            ```
            """,
            explanation: "Using both tools to compare local and remote content"
        )
    ]

    // MARK: - All Examples

    /// All examples for comprehensive learning
    static var allExamples: [AgentToolExample] {
        readFileExamples + loadURLExamples + combinedExamples
    }

    /// Generate a learning prompt section with examples
    static var learningPrompt: String {
        """
        ## Tool Usage Examples

        Here are examples of how to use the available tools:

        ### Reading Files

        \(readFileExamples.map { $0.formatted }.joined(separator: "\n\n"))

        ### Fetching URLs

        \(loadURLExamples.map { $0.formatted }.joined(separator: "\n\n"))

        ### Combined Operations

        \(combinedExamples.map { $0.formatted }.joined(separator: "\n\n"))
        """
    }
}

/// Represents a complete tool usage example for agent learning
struct AgentToolExample {
    /// What the user asked
    let userQuery: String

    /// The tool call(s) to make
    let toolCall: String

    /// Explanation of why this approach was chosen
    let explanation: String

    /// Formatted version for inclusion in prompts
    var formatted: String {
        """
        **User:** \(userQuery)

        **Response:**
        \(toolCall)

        *\(explanation)*
        """
    }
}
