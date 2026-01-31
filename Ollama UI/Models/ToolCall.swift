//
//  ToolCall.swift
//  Ollama UI
//
//  Models for persisting tool calls and results in chat history
//

import Foundation

/// Record of a tool call for persistence in chat history
struct ToolCallRecord: Identifiable, Codable {
    let id: UUID
    let tool: String
    let arguments: [String: AnyCodableValue]
    var result: ToolResultRecord?
    let timestamp: Date
    let identifier: String?
    let dependsOn: [String]

    init(
        id: UUID = UUID(),
        tool: String,
        arguments: [String: AnyCodableValue],
        result: ToolResultRecord? = nil,
        timestamp: Date = Date(),
        identifier: String? = nil,
        dependsOn: [String] = []
    ) {
        self.id = id
        self.tool = tool
        self.arguments = arguments
        self.result = result
        self.timestamp = timestamp
        self.identifier = identifier
        self.dependsOn = dependsOn
    }

    /// Create from a parsed tool call
    init(from parsed: ParsedToolCall) {
        self.id = UUID()
        self.tool = parsed.tool
        self.arguments = parsed.arguments.mapValues { AnyCodableValue($0) }
        self.result = nil
        self.timestamp = Date()
        self.identifier = parsed.identifier
        self.dependsOn = parsed.dependsOn
    }
}

/// Record of a tool result for persistence
struct ToolResultRecord: Codable {
    let success: Bool
    let output: String?
    let error: String?
    let executionTime: TimeInterval
    let metadata: [String: AnyCodableValue]?

    init(success: Bool, output: String?, error: String?, executionTime: TimeInterval, metadata: [String: AnyCodableValue]? = nil) {
        self.success = success
        self.output = output
        self.error = error
        self.executionTime = executionTime
        self.metadata = metadata
    }

    /// Create from a ToolResult
    init(from result: ToolResult) {
        self.success = result.success
        self.output = result.output
        self.error = result.error
        self.executionTime = result.executionTime
        self.metadata = result.metadata
    }
}

/// Represents a parsed tool call from LLM response
struct ParsedToolCall {
    let tool: String
    let arguments: [String: Any]
    let identifier: String?
    let dependsOn: [String]

    init(tool: String, arguments: [String: Any], identifier: String? = nil, dependsOn: [String] = []) {
        self.tool = tool
        self.arguments = arguments
        self.identifier = identifier
        self.dependsOn = dependsOn
    }

    /// Parse tool calls from LLM response content
    /// Supports multiple formats:
    /// - ```tool_call { JSON } ```
    /// - ```json { JSON with "tool" key } ```
    /// - Inline JSON objects with "tool" key
    static func parseFromResponse(_ content: String) -> [ParsedToolCall] {
        var calls: [ParsedToolCall] = []
        var consumedRanges: [NSRange] = []
        let fullRange = NSRange(content.startIndex..., in: content)

        func overlapsConsumed(_ range: NSRange) -> Bool {
            for consumed in consumedRanges where consumed.overlaps(with: range) {
                return true
            }
            return false
        }

        func process(pattern: String, captureGroup: Int = 1) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
                return
            }

            let matches = regex.matches(in: content, options: [], range: fullRange)
            for match in matches {
                let matchRange = match.range
                if overlapsConsumed(matchRange) {
                    continue
                }
                guard captureGroup < match.numberOfRanges else { continue }
                let groupRange = match.range(at: captureGroup)
                if groupRange.location == NSNotFound { continue }
                guard let jsonRange = Range(groupRange, in: content) else { continue }
                let jsonString = String(content[jsonRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !jsonString.isEmpty else { continue }

                if let call = parseToolCallJSON(jsonString) {
                    calls.append(call)
                    consumedRanges.append(matchRange)
                }
            }
        }

        // Pattern 1: ```tool_call ... ``` blocks
        process(pattern: "```tool_call\\s*\\n?([\\s\\S]*?)\\n?```")

        // Pattern 2: XML-style <tool_call> ... </tool_call> blocks
        process(pattern: "<tool_call\\b[^>]*>\\s*([\\s\\S]*?)</tool_call>")

        // Pattern 3: Unclosed <tool_call> ... blocks (no closing tag)
        process(pattern: "<tool_call\\b[^>]*>\\s*([^<]+)")

        // Pattern 4: ```json ... ``` blocks that contain tool calls
        process(pattern: "```json\\s*\\n?([\\s\\S]*?)\\n?```")

        // Pattern 5: Inline JSON objects with "tool" key (unfenced)
        func processInlineJSONObjects() {
            var searchIndex = content.startIndex
            while searchIndex < content.endIndex {
                guard let startBrace = content[searchIndex...].firstIndex(of: "{") else {
                    break
                }

                var cursor = startBrace
                var depth = 0
                var jsonEnd: String.Index?

                while cursor < content.endIndex {
                    let char = content[cursor]
                    if char == "{" {
                        depth += 1
                    } else if char == "}" {
                        depth -= 1
                        if depth == 0 {
                            jsonEnd = content.index(after: cursor)
                            break
                        }
                    }
                    cursor = content.index(after: cursor)
                }

                guard let end = jsonEnd else {
                    break
                }

                let range = startBrace..<end
                let nsRange = NSRange(range, in: content)
                searchIndex = end

                if overlapsConsumed(nsRange) {
                    continue
                }

                let jsonString = String(content[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !jsonString.isEmpty else { continue }

                if let call = parseToolCallJSON(jsonString) {
                    calls.append(call)
                    consumedRanges.append(nsRange)
                }
            }
        }

        processInlineJSONObjects()

        return calls
    }

    /// Parse a single JSON string into a ParsedToolCall
    private static func parseToolCallJSON(_ jsonString: String) -> ParsedToolCall? {
        // Try to fix common JSON issues
        var cleaned = jsonString.trimmingCharacters(in: .whitespacesAndNewlines)

        // Remove trailing commas before } or ]
        cleaned = cleaned.replacingOccurrences(of: ",\\s*}", with: "}", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: ",\\s*]", with: "]", options: .regularExpression)

        guard let json = parseJSONObjectWithSanitization(from: cleaned) else {
            #if DEBUG
            print("[ToolCall] Failed to parse JSON: \(jsonString.prefix(200))")
            #endif
            return nil
        }

        // Accept both "tool" and "name" keys for the tool name
        guard var toolName = (json["tool"] ?? json["name"] ?? json["function"]) as? String else {
            #if DEBUG
            print("[ToolCall] No tool/name/function key found in JSON")
            #endif
            return nil
        }

        // Smart detection: If model put a DIFFERENT tool name inside arguments, use that instead
        // This handles confused models that output: {"tool": "write_file", "arguments": {"tool": "mkdir", ...}}
        if let args = json["arguments"] as? [String: Any],
           let innerTool = args["tool"] as? String,
           innerTool != toolName {
            #if DEBUG
            print("[ToolCall] ⚠️ Detected mismatched tool names: outer='\(toolName)', inner='\(innerTool)' - using inner")
            #endif
            toolName = innerTool
        }

        // Extract arguments - handle multiple formats:
        // For Ollama/local models, flat arguments are common, and sometimes mixed with nested
        // Strategy: Merge flat args with nested args, flat args take precedence
        let reservedKeys: Set<String> = ["tool", "name", "function", "id", "call_id", "depends_on", "type", "arguments", "params", "parameters"]

        // Extract flat arguments (excluding reserved keys)
        var flatArgs: [String: Any] = [:]
        for (key, value) in json where !reservedKeys.contains(key) {
            flatArgs[key] = value
        }

        // Extract nested arguments from various possible keys (also filter reserved keys)
        var nestedArgs: [String: Any] = [:]
        if let args = json["arguments"] as? [String: Any] {
            for (key, value) in args where !reservedKeys.contains(key) {
                nestedArgs[key] = value
            }
        }
        if let params = json["params"] as? [String: Any] {
            for (key, value) in params where !reservedKeys.contains(key) {
                nestedArgs[key] = value
            }
        }
        if let params = json["parameters"] as? [String: Any] {
            for (key, value) in params where !reservedKeys.contains(key) {
                nestedArgs[key] = value
            }
        }

        // Merge: start with nested, then overlay flat args (flat takes precedence)
        var arguments = nestedArgs
        arguments.merge(flatArgs) { (_, flat) in flat }

        let argSource: String
        if !flatArgs.isEmpty && !nestedArgs.isEmpty {
            argSource = "merged (flat + nested)"
        } else if !flatArgs.isEmpty {
            argSource = "flat"
        } else if !nestedArgs.isEmpty {
            argSource = "nested"
        } else {
            argSource = "empty"
            #if DEBUG
            print("[ToolCall] ⚠️ No arguments found for tool '\(toolName)' - tool may fail validation")
            print("[ToolCall]   JSON keys: \(json.keys.joined(separator: ", "))")
            #endif
        }

        let identifier = (json["id"] ?? json["call_id"]) as? String
        let depends = json["depends_on"] as? [String] ?? []

        #if DEBUG
        print("[ToolCall] ✅ Parsed tool call: '\(toolName)' (args: \(argSource))")
        print("[ToolCall]   - Arguments [\(arguments.count)]: \(arguments.keys.joined(separator: ", "))")
        for (key, value) in arguments {
            let valueStr = String(describing: value)
            let truncated = valueStr.count > 80 ? "\(valueStr.prefix(80))..." : valueStr
            print("[ToolCall]   - \(key): \(truncated)")
        }
        #endif

        return ParsedToolCall(tool: toolName, arguments: arguments, identifier: identifier, dependsOn: depends)
    }

    /// Attempt to parse JSON and fall back to sanitizing multiline strings if needed
    private static func parseJSONObjectWithSanitization(from jsonString: String) -> [String: Any]? {
        if let json = parseJSONObject(from: jsonString) {
            return json
        }

        // Try sanitizing multiline strings
        let sanitized = sanitizeMultilineStrings(in: jsonString)
        if let json = parseJSONObject(from: sanitized) {
            #if DEBUG
            if sanitized != jsonString {
                print("[ToolCall] ✅ Parsed tool call after sanitizing multiline strings")
            }
            #endif
            return json
        }

        // Try fixing incomplete JSON by adding missing closing braces
        let repaired = repairIncompleteJSON(sanitized)
        if let json = parseJSONObject(from: repaired) {
            #if DEBUG
            if repaired != jsonString {
                print("[ToolCall] ✅ Parsed tool call after repairing incomplete JSON")
            }
            #endif
            return json
        }

        return nil
    }

    /// Attempt to fix incomplete JSON by adding missing closing braces/brackets/quotes
    private static func repairIncompleteJSON(_ jsonString: String) -> String {
        var repaired = jsonString

        // First pass: close any unclosed strings
        // This needs to be done before counting braces
        var insideString = false
        var escaped = false

        for (_, char) in repaired.enumerated() {
            if escaped {
                escaped = false
                continue
            }
            if char == "\\" {
                escaped = true
                continue
            }
            if char == "\"" {
                insideString.toggle()
            }
        }

        // If we're inside a string at the end, close it
        if insideString {
            repaired += "\""
        }

        // Reset tracking for brace/bracket counting
        insideString = false
        escaped = false
        var openBraces = 0
        var openBrackets = 0

        // Count opening vs closing braces and brackets (ignoring content inside strings)
        for char in repaired {
            if escaped {
                escaped = false
                continue
            }
            if char == "\\" {
                escaped = true
                continue
            }
            if char == "\"" {
                insideString.toggle()
                continue
            }
            if !insideString {
                if char == "{" { openBraces += 1 }
                else if char == "}" { openBraces -= 1 }
                else if char == "[" { openBrackets += 1 }
                else if char == "]" { openBrackets -= 1 }
            }
        }

        // Add missing closing brackets first (innermost structures)
        while openBrackets > 0 {
            repaired += "]"
            openBrackets -= 1
        }

        // Add missing closing braces (outermost structures)
        while openBraces > 0 {
            repaired += "}"
            openBraces -= 1
        }

        return repaired
    }

    /// Parse raw JSON string data into a dictionary
    private static func parseJSONObject(from jsonString: String) -> [String: Any]? {
        guard let jsonData = jsonString.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            return nil
        }
        return json
    }

    /// Escape literal newline/tab characters that appear inside quoted strings
    private static func sanitizeMultilineStrings(in jsonString: String) -> String {
        var sanitized = ""
        var isInsideString = false
        var isEscaped = false

        for scalar in jsonString.unicodeScalars {
            let character = Character(scalar)

            if isEscaped {
                sanitized.append(character)
                isEscaped = false
                continue
            }

            if character == "\\" {
                isEscaped = true
                sanitized.append(character)
                continue
            }

            if character == "\"" {
                isInsideString.toggle()
                sanitized.append(character)
                continue
            }

            if isInsideString {
                switch character {
                case "\n":
                    sanitized.append("\\n")
                case "\r":
                    sanitized.append("\\r")
                case "\t":
                    sanitized.append("\\t")
                default:
                    sanitized.append(character)
                }
            } else {
                sanitized.append(character)
            }
        }

        return sanitized
    }
}

private extension NSRange {
    func overlaps(with other: NSRange) -> Bool {
        return NSIntersectionRange(self, other).length > 0
    }
}

/// Status of a tool call execution
enum ToolCallStatus: String, Codable {
    case pending
    case executing
    case completed
    case failed
}

/// Extension for formatting tool calls for display
extension ToolCallRecord {
    /// Format as a compact summary for UI display
    var displaySummary: String {
        var summary = "\(tool)"
        if let firstArg = arguments.values.first {
            summary += "(\(firstArg))"
        }
        if let result = result {
            summary += result.success ? " OK" : " ERROR"
        }
        return summary
    }

    /// Format arguments as a readable string
    var formattedArguments: String {
        arguments.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
    }

    /// Filter out internal/meta tools that shouldn't appear in transcript
    var shouldDisplayInTranscript: Bool {
        let toolLower = tool.lowercased()
        // Hide channel markers and corrupted tool names
        if tool.contains("<|") || tool.contains("|>") {
            return false
        }
        // Hide internal commentary without useful content
        if toolLower.contains("comment") {
            let hasContent = arguments.values.contains { value in
                if let str = value.value as? String, !str.isEmpty {
                    return true
                }
                return false
            }
            return hasContent
        }
        return true
    }

    var graphIdentifier: String {
        identifier ?? id.uuidString
    }
}
