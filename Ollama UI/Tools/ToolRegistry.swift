//
//  ToolRegistry.swift
//  Ollama UI
//
//  Tool discovery and registration system
//

import Foundation

/// Factory function type for creating tool instances
typealias ToolFactory = () -> any AgentTool

/// Registry for managing available tools
@MainActor
class ToolRegistry: ObservableObject {
    /// Singleton instance
    static let shared = ToolRegistry()

    /// Registered tools by name
    @Published private(set) var registeredTools: [String: ToolFactory] = [:]

    /// List of registered tool names
    var toolNames: [String] {
        Array(registeredTools.keys).sorted()
    }

    private init() {
        // Register built-in tools
        registerBuiltInTools()
    }

    /// Register built-in tools
    private func registerBuiltInTools() {
        // Native file tools (fast - ~5-20ms, bypass Docker)
        register(NativeWriteFileTool.self) { NativeWriteFileTool() }
        register(NativeAppendFileTool.self) { NativeAppendFileTool() }
        register(NativeReadFileTool.self) { NativeReadFileTool() }
        register(NativeEditFileTool.self) { NativeEditFileTool() }
        register(NativeApplyPatchTool.self) { NativeApplyPatchTool() }
        register(NativeMkdirTool.self) { NativeMkdirTool() }
        register(NativeDeleteFileTool.self) { NativeDeleteFileTool() }
        register(NativeListFilesTool.self) { NativeListFilesTool() }
        register(NativeTreeTool.self) { NativeTreeTool() }
        register(NativeCopyFileTool.self) { NativeCopyFileTool() }
        register(NativeMoveFileTool.self) { NativeMoveFileTool() }

        // Docker-based tools (for complex operations)
        register(ReadFileTool.self) { ReadFileTool() }  // Legacy Docker-based read
        register(LoadURLTool.self) { LoadURLTool() }
        register(RunPythonTool.self) { RunPythonTool() }
        register(RunNodeTool.self) { RunNodeTool() }

        // Browser tools - essential utilities (interactions handled by Stagehand)
        register(BrowserNavigateTool.self) { BrowserNavigateTool() }
        register(BrowserViewTool.self) { BrowserViewTool() }
        register(BrowserRestartTool.self) { BrowserRestartTool() }
        register(BrowserClickTool.self) { BrowserClickTool() }
        register(BrowserInputTool.self) { BrowserInputTool() }
        register(BrowserMoveMouseTool.self) { BrowserMoveMouseTool() }
        register(BrowserPressKeyTool.self) { BrowserPressKeyTool() }
        register(BrowserSelectOptionTool.self) { BrowserSelectOptionTool() }
        register(BrowserScrollUpTool.self) { BrowserScrollUpTool() }
        register(BrowserScrollDownTool.self) { BrowserScrollDownTool() }
        register(BrowserScrollLeftTool.self) { BrowserScrollLeftTool() }
        register(BrowserScrollRightTool.self) { BrowserScrollRightTool() }
        register(BrowserHoverTool.self) { BrowserHoverTool() }
        register(BrowserDoubleClickTool.self) { BrowserDoubleClickTool() }
        register(BrowserRightClickTool.self) { BrowserRightClickTool() }
        register(BrowserDragDropTool.self) { BrowserDragDropTool() }
        register(BrowserFocusTool.self) { BrowserFocusTool() }
        register(BrowserBlurTool.self) { BrowserBlurTool() }
        register(BrowserBackTool.self) { BrowserBackTool() }
        register(BrowserForwardTool.self) { BrowserForwardTool() }
        register(BrowserRefreshTool.self) { BrowserRefreshTool() }
        register(BrowserConsoleExecTool.self) { BrowserConsoleExecTool() }
        register(BrowserConsoleViewTool.self) { BrowserConsoleViewTool() }

        // Browser wait tools
        register(BrowserWaitForElementTool.self) { BrowserWaitForElementTool() }
        register(BrowserWaitForNavigationTool.self) { BrowserWaitForNavigationTool() }
        register(BrowserWaitTool.self) { BrowserWaitTool() }

        // Browser tab management
        register(BrowserNewTabTool.self) { BrowserNewTabTool() }
        register(BrowserSwitchTabTool.self) { BrowserSwitchTabTool() }
        register(BrowserCloseTabTool.self) { BrowserCloseTabTool() }
        register(BrowserGetTabsTool.self) { BrowserGetTabsTool() }

        // Browser utilities
        register(BrowserGetElementTool.self) { BrowserGetElementTool() }
        register(BrowserSelectTextTool.self) { BrowserSelectTextTool() }
        register(BrowserUploadFileTool.self) { BrowserUploadFileTool() }
        register(BrowserGetCookiesTool.self) { BrowserGetCookiesTool() }
        register(BrowserScreenshotElementTool.self) { BrowserScreenshotElementTool() }
        register(BrowserGetOutlineTool.self) { BrowserGetOutlineTool() }
        register(BrowserScrollToTextTool.self) { BrowserScrollToTextTool() }
        register(BrowserScrollToSelectorTool.self) { BrowserScrollToSelectorTool() }
        register(BrowserScrollToYTool.self) { BrowserScrollToYTool() }
        register(BrowserBlueprintTool.self) { BrowserBlueprintTool() }

        // AI Search Tools (Perplexity, ChatGPT, etc.)
        register(GenericAISearchTool.self) { GenericAISearchTool() }
        register(PerplexitySearchTool.self) { PerplexitySearchTool() }
        register(ChatGPTSearchTool.self) { ChatGPTSearchTool() }
        register(GitHubSearchTool.self) { GitHubSearchTool() }

        // Native web tools (fast - no Docker required)
        register(WebSearchTool.self) { WebSearchTool() }
        register(NativeFetchURLTool.self) { NativeFetchURLTool() }

        // Planning and todo tools
        register(TodoTool.self) { TodoTool() }

        // Session management tools
        register(StartNewSessionTool.self) { StartNewSessionTool() }

        // Stagehand AI-powered browser automation (natural language)
        register(StagehandBrowserTool.self) { StagehandBrowserTool() }
        register(StagehandExtractTool.self) { StagehandExtractTool() }
        register(StagehandObserveTool.self) { StagehandObserveTool() }
        register(TestLLMTool.self) { TestLLMTool() }
    }

    /// Register a tool with the registry
    /// - Parameters:
    ///   - toolType: The type of tool to register
    ///   - factory: Factory function to create tool instances
    func register<T: AgentTool>(_ toolType: T.Type, factory: @escaping () -> T) {
        registeredTools[T.name] = factory
    }

    /// Unregister a tool
    /// - Parameter name: Name of the tool to unregister
    func unregister(name: String) {
        registeredTools.removeValue(forKey: name)
    }

    /// Get a tool instance by name
    /// - Parameter name: Name of the tool
    /// - Returns: Tool instance or nil if not found
    func getTool(name: String) -> (any AgentTool)? {
        guard let factory = registeredTools[name] else {
            return nil
        }
        return factory()
    }

    /// Check if a tool is registered
    /// - Parameter name: Name of the tool
    /// - Returns: True if tool is registered
    func isRegistered(name: String) -> Bool {
        registeredTools[name] != nil
    }

    /// Get tool definitions for all registered tools
    /// - Returns: Array of tool definition metadata
    func getAllToolDefinitions() -> [ToolDefinition] {
        var definitions: [ToolDefinition] = []

        // We need to get the static properties from the tool types
        // Since we store factories, we'll create instances to get their type info
        for (name, factory) in registeredTools {
            let tool = factory()
            let toolType = type(of: tool)

            definitions.append(ToolDefinition(
                name: name,
                description: toolType.description,
                parameters: toolType.parameters,
                examples: toolType.examples
            ))
        }

        return definitions.sorted { $0.name < $1.name }
    }

    /// Generate system prompt section for all tools
    var systemPromptSection: String {
        let definitions = getAllToolDefinitions()

        var prompt = """
        ## Available Tools

        You have access to the following tools. USE THEM when the user's request matches their purpose:

        """

        for definition in definitions {
            prompt += definition.promptDefinition + "\n\n"
        }

        prompt += """
        ## How to Call a Tool

        To use a tool, include a JSON block in your response using this EXACT format:

        ```tool_call
        {
          "tool": "tool_name",
          "arguments": {
            "arg1": "value1",
            "arg2": "value2"
          }
        }
        ```

        IMPORTANT: Arguments MUST be inside the "arguments" object. Common tools:

        Example - Create a file (write_file):
        ```tool_call
        {
          "tool": "write_file",
          "arguments": {
            "path": "src/index.html",
            "content": "<!DOCTYPE html>\\n<html>\\n<body>Hello</body>\\n</html>"
          }
        }
        ```

        Example - Create a directory (mkdir):
        ```tool_call
        {
          "tool": "mkdir",
          "arguments": {
            "path": "src/components"
          }
        }
        ```

        Example - Run Python code (run_python):
        ```tool_call
        {
          "tool": "run_python",
          "arguments": {
            "intent": "external_api",
            "code": "print('Hello, World!')"
          }
        }
        ```

        Example - Read a file (native_read_file):
        ```tool_call
        {
          "tool": "native_read_file",
          "arguments": {
            "path": "README.md"
          }
        }
        ```

        After you output a tool_call block, the tool will execute and the result will be provided to you.
        """

        prompt += "\n\n" + ToolExamples.learningPrompt

        return prompt
    }

    /// Convert registered tools into JSON schema payload for Ollama/OpenAI
    var apiToolDefinitions: [[String: Any]] {
        getAllToolDefinitions().map { $0.jsonSchema }
    }
}

/// Metadata about a tool definition
struct ToolDefinition {
    let name: String
    let description: String
    let parameters: [ToolParameter]
    let examples: [ToolExample]

    /// Generate prompt definition for this tool
    var promptDefinition: String {
        var definition = """
        ### \(name)
        \(description)
        Arguments:
        """

        for param in parameters {
            let requiredStr = param.required ? "required" : "optional"
            var defaultStr = ""
            if let defaultVal = param.defaultValue {
                defaultStr = " (default: \(defaultVal))"
            }
            definition += "\n- \(param.name) (\(requiredStr)): \(param.description)\(defaultStr)"
            if let allowed = param.allowedValues, !allowed.isEmpty {
                let values = allowed.map(\.description).joined(separator: ", ")
                definition += "\n  Allowed values: [\(values)]"
            }
            if param.minimum != nil || param.maximum != nil {
                let minText = param.minimum.map { "min \(String($0))" }
                let maxText = param.maximum.map { "max \(String($0))" }
                let bounds = [minText, maxText].compactMap { $0 }.joined(separator: ", ")
                definition += "\n  Constraints: \(bounds)"
            }
            if let pattern = param.pattern {
                definition += "\n  Pattern: \(pattern)"
            }
        }

        if !examples.isEmpty {
            definition += "\n\nExamples:"
            for example in examples {
                if let jsonData = try? JSONEncoder().encode(example.arguments),
                   let jsonString = String(data: jsonData, encoding: .utf8) {
                    definition += "\n- \(example.description): \(jsonString)"
                }
            }
        }

        return definition
    }
}

extension ToolDefinition {
    /// Convert the tool definition into Ollama/OpenAI-compatible JSON schema
    var jsonSchema: [String: Any] {
        var properties: [String: Any] = [:]
        var requiredParams: [String] = []

        for parameter in parameters {
            var schema: [String: Any] = [
                "type": parameter.type.jsonSchemaType,
                "description": parameter.description
            ]

            if let defaultValue = parameter.defaultValue?.value {
                schema["default"] = defaultValue
            }

            if let allowed = parameter.allowedValues, !allowed.isEmpty {
                schema["enum"] = allowed.map { $0.value }
            }

            if let minimum = parameter.minimum {
                if parameter.type == .int {
                    schema["minimum"] = Int(minimum)
                } else {
                    schema["minimum"] = minimum
                }
            }

            if let maximum = parameter.maximum {
                if parameter.type == .int {
                    schema["maximum"] = Int(maximum)
                } else {
                    schema["maximum"] = maximum
                }
            }

            if let pattern = parameter.pattern {
                schema["pattern"] = pattern
            }

            properties[parameter.name] = schema

            if parameter.required {
                requiredParams.append(parameter.name)
            }
        }

        var parametersSchema: [String: Any] = [
            "type": "object",
            "properties": properties
        ]

        if !requiredParams.isEmpty {
            parametersSchema["required"] = requiredParams
        }

        return [
            "type": "function",
            "function": [
                "name": name,
                "description": description,
                "parameters": parametersSchema
            ]
        ]
    }
}
