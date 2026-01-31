//
//  ToolProtocol.swift
//  Ollama UI
//
//  Base protocol and types for agent tools
//

import Foundation

/// Parameter types supported by tools
enum ParameterType: String, Codable {
    case string
    case int
    case double
    case bool
    case array
    case object

    var jsonSchemaType: String {
        switch self {
        case .string:
            return "string"
        case .int:
            return "integer"
        case .double:
            return "number"
        case .bool:
            return "boolean"
        case .array:
            return "array"
        case .object:
            return "object"
        }
    }
}

/// Describes a parameter for a tool
struct ToolParameter: Codable {
    let name: String
    let type: ParameterType
    let description: String
    let required: Bool
    let defaultValue: AnyCodableValue?
    let allowedValues: [AnyCodableValue]?
    let minimum: Double?
    let maximum: Double?
    let pattern: String?

    init(
        name: String,
        type: ParameterType,
        description: String,
        required: Bool = true,
        defaultValue: AnyCodableValue? = nil,
        allowedValues: [AnyCodableValue]? = nil,
        minimum: Double? = nil,
        maximum: Double? = nil,
        pattern: String? = nil
    ) {
        self.name = name
        self.type = type
        self.description = description
        self.required = required
        self.defaultValue = defaultValue
        self.allowedValues = allowedValues
        self.minimum = minimum
        self.maximum = maximum
        self.pattern = pattern
    }
}

/// Example usage of a tool for agent learning
struct ToolExample: Codable {
    let description: String
    let arguments: [String: AnyCodableValue]
    let expectedOutput: String

    init(description: String, arguments: [String: AnyCodableValue], expectedOutput: String) {
        self.description = description
        self.arguments = arguments
        self.expectedOutput = expectedOutput
    }
}

/// Protocol that all agent tools must conform to
protocol AgentTool {
    /// Unique name identifier for the tool
    static var name: String { get }

    /// Human-readable description of what the tool does
    static var description: String { get }

    /// Parameters the tool accepts
    static var parameters: [ToolParameter] { get }

    /// Example usages for agent learning
    static var examples: [ToolExample] { get }

    /// Execute the tool with given arguments
    /// - Parameter arguments: Dictionary of argument name to value
    /// - Returns: Result of tool execution
    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult
}

/// Extension to provide default implementations and utility methods
extension AgentTool {
    /// Generate the tool definition as a string for inclusion in system prompts
    static var promptDefinition: String {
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

    /// Validate that required arguments are present
    static func validateArguments(_ arguments: [String: Any]) throws {
        for param in parameters where param.required {
            if arguments[param.name] == nil {
                throw ToolError.missingRequiredArgument(param.name)
            }
        }
    }

    /// Get argument value with type casting and default fallback
    static func getArgument<T>(_ name: String, from arguments: [String: Any], default defaultValue: T? = nil) -> T? {
        if let value = arguments[name] as? T {
            return value
        }

        // Try to find default from parameter definition
        if let param = parameters.first(where: { $0.name == name }),
           let defaultVal = param.defaultValue?.value as? T {
            return defaultVal
        }

        return defaultValue
    }
}

/// Errors that can occur during tool execution
enum ToolError: LocalizedError {
    case missingRequiredArgument(String)
    case missingRequiredArgumentWithHint(argument: String, tool: String, receivedKeys: [String])
    case invalidArgumentType(name: String, expected: String, got: String)
    case executionFailed(String)
    case toolNotFound(String)
    case containerNotRunning
    case workspaceNotConfigured
    case timeout

    var errorDescription: String? {
        switch self {
        case .missingRequiredArgument(let name):
            return "Missing required argument: '\(name)'. Make sure arguments are inside an \"arguments\" object."
        case .missingRequiredArgumentWithHint(let argument, let tool, let receivedKeys):
            let receivedStr = receivedKeys.isEmpty ? "none" : receivedKeys.joined(separator: ", ")
            return """
            Missing required argument '\(argument)' for \(tool).
            Received arguments: [\(receivedStr)]
            Expected format: {"tool": "\(tool)", "arguments": {"\(argument)": "value"}}
            """
        case .invalidArgumentType(let name, let expected, let got):
            return "Invalid type for argument '\(name)': expected \(expected), got \(got)"
        case .executionFailed(let message):
            return "Tool execution failed: \(message)"
        case .toolNotFound(let name):
            return "Tool '\(name)' not found. Available tools: write_file, append_file, edit_file, apply_patch, mkdir, copy_file, move_file, native_read_file, list_files, tree, delete_file, run_python, web_search, fetch_url"
        case .containerNotRunning:
            return "Docker container is not running. Enable Agent Mode first."
        case .workspaceNotConfigured:
            return "Workspace not configured. Enable Agent Mode to set up the workspace."
        case .timeout:
            return "Tool execution timed out"
        }
    }
}

/// Type-erased codable value for storing arbitrary JSON values
struct AnyCodableValue: Codable {
    let value: Any

    init(_ value: Any) {
        self.value = value
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()

        if let intVal = try? container.decode(Int.self) {
            value = intVal
        } else if let doubleVal = try? container.decode(Double.self) {
            value = doubleVal
        } else if let boolVal = try? container.decode(Bool.self) {
            value = boolVal
        } else if let stringVal = try? container.decode(String.self) {
            value = stringVal
        } else if let arrayVal = try? container.decode([AnyCodableValue].self) {
            value = arrayVal.map { $0.value }
        } else if let dictVal = try? container.decode([String: AnyCodableValue].self) {
            value = dictVal.mapValues { $0.value }
        } else {
            value = NSNull()
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()

        switch value {
        case let intVal as Int:
            try container.encode(intVal)
        case let doubleVal as Double:
            try container.encode(doubleVal)
        case let boolVal as Bool:
            try container.encode(boolVal)
        case let stringVal as String:
            try container.encode(stringVal)
        case let arrayVal as [Any]:
            try container.encode(arrayVal.map { AnyCodableValue($0) })
        case let dictVal as [String: Any]:
            try container.encode(dictVal.mapValues { AnyCodableValue($0) })
        default:
            try container.encodeNil()
        }
    }
}

extension AnyCodableValue: CustomStringConvertible {
    var description: String {
        switch value {
        case let intVal as Int:
            return String(intVal)
        case let doubleVal as Double:
            return String(doubleVal)
        case let boolVal as Bool:
            return String(boolVal)
        case let stringVal as String:
            return stringVal
        default:
            return String(describing: value)
        }
    }
}
