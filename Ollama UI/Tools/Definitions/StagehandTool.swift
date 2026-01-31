//
//  StagehandTool.swift
//  Ollama UI
//
//  High-level browser automation tool using Stagehand's natural language approach.
//  Now uses the real Stagehand library via StagehandIntegration.
//

import Foundation
import Stagehand

// MARK: - Shared Description Strings

private enum StagehandToolStrings {
    static let browserActDescription = """
    Execute browser actions using natural language.

    Examples:
    - "click the submit button"
    - "type 'hello world' in the search box and press enter"
    - "scroll down to see more content"
    - "hover over the menu item"
    - "double click the file"

    This tool automatically:
    - Understands your intent using AI
    - Finds the right element on the page
    - Executes the action with retry logic
    - Caches successful actions for speed
    """

    static let browserExtractDescription = """
    ⚡ PREFERRED over scrolling - Extract structured data from the current page instantly without scrolling.

    Use this INSTEAD of scroll tools when you need information from the page.

    Examples:
    - "get all product names and prices"
    - "extract the article title and author"
    - "list all links on the page"
    - "get the main heading text"
    - "summarize the page content"
    - "get top 10 items on this page"

    Returns structured JSON data matching your request. Much faster than scrolling!
    """

    static let browserObserveDescription = """
    Plan browser actions without executing them.

    Use this to:
    - Preview what actions would be taken
    - Understand how an instruction would be interpreted
    - Debug complex automation scenarios

    Returns a list of planned actions that would be executed.
    """

    static let browserGetOutlineDescription = """
    ⚡ INSTANT page structure - Get page outline (headings, sections) WITHOUT scrolling.

    Use this to:
    - Quickly understand page structure
    - Find all headings and their levels
    - Navigate to specific sections
    - See what content is available BEFORE scrolling

    Much faster than scroll_down for understanding page layout!
    """
}

// MARK: - Stagehand Browser Act Tool

/// High-level browser automation tool that understands natural language instructions
struct StagehandBrowserTool: BrowserAutomationTool {
    static var name: String { "browser_act" }

    static var description: String {
        StagehandToolStrings.browserActDescription
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "instruction",
                type: .string,
                description: "Natural language instruction describing what to do",
                required: true
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Click a button",
                arguments: ["instruction": AnyCodableValue("click the submit button")],
                expectedOutput: "Successfully clicked the submit button"
            ),
            ToolExample(
                description: "Type text",
                arguments: ["instruction": AnyCodableValue("type 'hello' in the search box and press enter")],
                expectedOutput: "Typed 'hello' and pressed Enter"
            ),
            ToolExample(
                description: "Scroll page",
                arguments: ["instruction": AnyCodableValue("scroll down to see more content")],
                expectedOutput: "Scrolled down the page"
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        guard let instruction = arguments["instruction"] as? String else {
            throw ToolError.missingRequiredArgument("instruction")
        }

        // Get browser automation and ensure connected
        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()

        // Get or create StagehandIntegration
        let integration = try await dockerManager.getStagehandIntegration()

        // Execute the natural language instruction using real Stagehand
        let result = try await integration.act(instruction)

        // Build success message
        var output = result.message
        if result.fromCache {
            output += " (from cache)"
        }
        if result.retryCount > 0 {
            output += " (retries: \(result.retryCount))"
        }

        // Capture screenshot for metadata
        let snapshot = try? await automation.captureSnapshot()

        return ToolResult.success(
            output: output,
            metadata: metadata(from: snapshot ?? BrowserSnapshot.dummy)
        )
    }
}

// MARK: - Stagehand Extract Tool

/// Extract structured data from the current page using natural language
struct StagehandExtractTool: BrowserAutomationTool {
    static var name: String { "browser_extract" }

    static var description: String {
        StagehandToolStrings.browserExtractDescription
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "instruction",
                type: .string,
                description: "Natural language instruction describing what to extract",
                required: true
            ),
            ToolParameter(
                name: "schema_hint",
                type: .string,
                description: "Optional hint about the expected data structure (e.g., 'array of products')",
                required: false
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Extract product information",
                arguments: [
                    "instruction": AnyCodableValue("get all product names and prices"),
                    "schema_hint": AnyCodableValue("array of objects with name and price")
                ],
                expectedOutput: "Extracted 5 products with names and prices"
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        guard let instruction = arguments["instruction"] as? String else {
            throw ToolError.missingRequiredArgument("instruction")
        }
        let schemaHint = arguments["schema_hint"] as? String

        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()

        // Get or create StagehandIntegration
        let integration = try await dockerManager.getStagehandIntegration()

        // Extract data as AnyCodableValue to support both arrays and dictionaries
        let result: StagehandExtractResult<AnyCodableValue> = try await integration.extract(
            instruction,
            schema: AnyCodableValue.self,
            schemaHint: schemaHint
        )

        // Build output
        var output = "Extracted data:\n"
        if let summary = result.summary {
            output += "\(summary)\n\n"
        }
        let extractedCodable = result.data
        let extractedValue = extractedCodable.value

        // Add high-level description by type
        switch extractedValue {
        case let dict as [String: Any]:
            // Include actual values in the output, not just keys
            output += "```json\n"
            if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .fragmentsAllowed]),
               let json = String(data: data, encoding: .utf8) {
                output += json
            } else {
                // Fallback to key-value pairs
                output += dict.keys.sorted().map { key in
                    if let value = dict[key] {
                        return "\"\(key)\": \(value)"
                    }
                    return "\"\(key)\": null"
                }.joined(separator: "\n")
            }
            output += "\n```"
        case let array as [Any]:
            output += "Items: \(array.count)"
            if let data = try? JSONSerialization.data(withJSONObject: array, options: [.prettyPrinted, .fragmentsAllowed]),
               let json = String(data: data, encoding: .utf8) {
                output += "\n```json\n\(json)\n```"
            }
        case let string as String:
            output += string
        default:
            output += "\(extractedValue)"
        }

        return ToolResult.success(
            output: output,
            metadata: [
                "extracted_data": extractedCodable,
                "confidence": AnyCodableValue(result.metadata.confidence)
            ]
        )
    }
}

// MARK: - Stagehand Observe Tool

/// Plan actions without executing them
struct StagehandObserveTool: BrowserAutomationTool {
    static var name: String { "browser_observe" }

    static var description: String {
        StagehandToolStrings.browserObserveDescription
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "instruction",
                type: .string,
                description: "Natural language instruction to plan",
                required: true
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Plan a form submission",
                arguments: ["instruction": AnyCodableValue("fill out the login form and submit")],
                expectedOutput: "Planned 3 actions: type email, type password, click submit"
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        guard let instruction = arguments["instruction"] as? String else {
            throw ToolError.missingRequiredArgument("instruction")
        }

        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()

        let integration = try await dockerManager.getStagehandIntegration()

        let result = try await integration.observe(instruction)

        var output = "Planned actions:\n"
        for (index, action) in result.actions.enumerated() {
            output += "\(index + 1). \(action.description)"
            if let tool = action.tool {
                output += " (\(tool))"
            }
            output += "\n"
        }

        if let reasoning = result.reasoning {
            output += "\nReasoning: \(reasoning)"
        }

        return ToolResult.success(
            output: output,
            metadata: [
                "action_count": AnyCodableValue(result.actions.count),
                "reasoning": AnyCodableValue(result.reasoning ?? "")
            ]
        )
    }
}

// MARK: - BrowserSnapshot Extension

extension BrowserSnapshot {
    static var dummy: BrowserSnapshot {
        BrowserSnapshot(
            url: "about:blank",
            title: "Dummy",
            textPreview: "",
            structuredContent: "",
            sanitizedDOM: "",
            domHash: "",
            elements: [],
            landmarks: [],
            screenshotData: nil
        )
    }
}

// MARK: - Stagehand Get Outline Tool

/// Get page outline instantly without scrolling
struct StagehandGetOutlineTool: BrowserAutomationTool {
    static var name: String { "browser_get_outline" }

    static var description: String {
        StagehandToolStrings.browserGetOutlineDescription
    }

    static var parameters: [ToolParameter] {
        []  // No parameters needed
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Get page structure",
                arguments: [:],
                expectedOutput: "Page outline with headings and sections"
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()

        let integration = try await dockerManager.getStagehandIntegration()

        // Get page outline instantly
        let outline = try await integration.getOutline()

        // Build formatted output
        var output = "Page Outline (\(outline.count) headings):\n"
        for heading in outline.headings {
            let indent = String(repeating: "  ", count: heading.level - 1)
            let position = heading.y > 0 ? " (y: \(Int(heading.y)))" : ""
            output += "\(indent)H\(heading.level): \(heading.text)\(position)\n"
        }

        if outline.stale {
            output += "\n⚠️ Outline may be stale - consider refreshing"
        }

        // Convert headings to array for metadata
        let headingsArray = outline.headings.map { heading in
            [
                "level": AnyCodableValue(heading.level),
                "text": AnyCodableValue(heading.text),
                "y": AnyCodableValue(heading.y),
                "anchorId": AnyCodableValue(heading.anchorId ?? "")
            ]
        }

        return ToolResult.success(
            output: output,
            metadata: [
                "heading_count": AnyCodableValue(outline.count),
                "headings": AnyCodableValue(headingsArray),
                "stale": AnyCodableValue(outline.stale)
            ]
        )
    }
}

// MARK: - Test LLM Tool

/// Simple tool to test the LLM connection for Stagehand
struct TestLLMTool: AgentTool {
    static var name: String { "test_llm" }

    static var description: String {
        """
        Test the LLM connection used by Stagehand browser automation.

        This verifies:
        - Ollama is running and accessible
        - The selected model is available
        - The LLM can respond to requests

        No arguments needed - uses the currently selected Ollama model.
        """
    }

    static var parameters: [ToolParameter] { [] }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Test LLM connection",
                arguments: [:],
                expectedOutput: "LLM test successful with response time and token count"
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        // Get the selected model name (it's async now)
        let modelName = await dockerManager.selectedModelName ?? "gemma3:27b"
        let baseURL = URL(string: "http://127.0.0.1:11434")!

        print("🧪 [test_llm] Testing LLM connection...")
        print("🧪 [test_llm] Model: \(modelName)")
        print("🧪 [test_llm] Base URL: \(baseURL)")

        // Create LLM provider
        let provider = OllamaLLMProvider(baseURL: baseURL, model: modelName)

        do {
            let startTime = Date()
            let response = try await provider.generateText(
                prompt: "Respond with just the word 'SUCCESS' if you receive this message.",
                systemPrompt: "You are a helpful assistant. Keep responses brief.",
                temperature: 0.1,
                maxTokens: 10
            )
            let duration = Date().timeIntervalSince(startTime)

            print("🧪 [test_llm] Response: \(response.content)")
            print("🧪 [test_llm] Duration: \(String(format: "%.2f", duration))s")
            print("🧪 [test_llm] Tokens: \(response.usage?.totalTokens ?? 0)")

            let output = """
            ✅ LLM Test Successful!

            Model: \(modelName)
            Response: \(response.content)
            Duration: \(String(format: "%.2f", duration))s
            Tokens used: \(response.usage?.totalTokens ?? 0)

            The Stagehand LLM integration is working correctly.
            """

            return ToolResult.success(output: output)
        } catch {
            print("🧪 [test_llm] ❌ Error: \(error.localizedDescription)")

            let output = """
            ❌ LLM Test Failed

            Model: \(modelName)
            Error: \(error.localizedDescription)

            Troubleshooting:
            1. Make sure Ollama is running: ollama serve
            2. Check the model exists: ollama list
            3. Pull the model if needed: ollama pull \(modelName)
            """

            return ToolResult.failure(error: output)
        }
    }
}
