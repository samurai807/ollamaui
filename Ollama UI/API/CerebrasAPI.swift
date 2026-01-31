//
//  CerebrasAPI.swift
//  Ollama UI
//
//  Created by Assistant on 12/27/24.
//

import Foundation

class CerebrasAPI: ObservableObject {
    private let baseURL = "https://api.cerebras.ai/v1"
    private let session = URLSession.shared
    private var apiKey: String?

    init(apiKey: String? = nil) {
        self.apiKey = apiKey
    }

    func setAPIKey(_ key: String?) {
        self.apiKey = key
    }

    // MARK: - Response types for streaming

    struct StreamResponse: Codable {
        let id: String?
        let object: String?
        let created: Int?
        let model: String?
        let choices: [StreamChoice]?

        struct StreamChoice: Codable {
            let index: Int?
            let delta: Delta?
            let finish_reason: String?

            struct Delta: Codable {
                let role: String?
                let content: String?
                let tool_calls: [ToolCallDelta]?
            }
        }

        struct ToolCallDelta: Codable {
            let index: Int?
            let id: String?
            let type: String?
            let function: FunctionDelta?

            struct FunctionDelta: Codable {
                let name: String?
                let arguments: String?
            }
        }
    }

    /// Represents a complete tool call after accumulating deltas
    struct ToolCall {
        var id: String
        var type: String
        var functionName: String
        var functionArguments: String

        func toParsedToolCall() -> ParsedToolCall? {
            guard let argsData = functionArguments.data(using: .utf8),
                  let args = try? JSONSerialization.jsonObject(with: argsData) as? [String: Any] else {
                return nil
            }
            return ParsedToolCall(
                tool: functionName,
                arguments: args,
                identifier: id
            )
        }
    }
    
    /// Streaming response that includes both content and tool calls
    struct ChatStreamChunk {
        var content: String
        var thinking: String?
        var toolCalls: [ToolCall]?
    }

    func streamChat(
        model: String,
        messages: [[String: Any]],
        settings: ChatSettings,
        tools: [[String: Any]]? = nil,
        toolChoice: String? = nil
    ) -> AsyncThrowingStream<ChatStreamChunk, Error> {
        AsyncThrowingStream { continuation in
            Task {
                guard let apiKey else {
                    continuation.finish(throwing: APIError.missingAPIKey)
                    return
                }

                guard let url = URL(string: "\(baseURL)/chat/completions") else {
                    continuation.finish(throwing: APIError.invalidURL)
                    return
                }

                var request = URLRequest(url: url)
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

                // Build request body as dictionary for flexibility with tools
                var requestBody: [String: Any] = [
                    "model": model,
                    "stream": true
                ]

                // Convert messages to Cerebras format
                let cerebrasMessages: [[String: String]] = messages.compactMap { message in
                    guard let role = message["role"] as? String else { return nil }
                    let content = message["content"] as? String ?? ""
                    return ["role": role, "content": content]
                }
                requestBody["messages"] = cerebrasMessages

                // Add parameters
                requestBody["max_tokens"] = settings.maxTokens
                requestBody["temperature"] = settings.temperature
                requestBody["top_p"] = settings.topP

                // Add tools with strict: true for Cerebras
                if let tools = tools, !tools.isEmpty {
                    let cerebrasTools = tools.map { tool -> [String: Any] in
                        var cerebrasTool = tool
                        // Ensure strict: true is set for Cerebras
                        if var function = cerebrasTool["function"] as? [String: Any] {
                            function["strict"] = true
                            cerebrasTool["function"] = function
                        }
                        return cerebrasTool
                    }
                    requestBody["tools"] = cerebrasTools

                    // Set tool_choice if specified
                    if let toolChoice = toolChoice {
                        if toolChoice == "required" {
                            requestBody["tool_choice"] = "required"
                        } else if toolChoice == "auto" {
                            requestBody["tool_choice"] = "auto"
                        } else if toolChoice == "none" {
                            requestBody["tool_choice"] = "none"
                        }
                    }
                }

                guard let httpBody = try? JSONSerialization.data(withJSONObject: requestBody) else {
                    continuation.finish(throwing: APIError.encodingError)
                    return
                }
                request.httpBody = httpBody

                #if DEBUG
                if let bodyString = String(data: httpBody, encoding: .utf8) {
                    print("[CerebrasAPI] Request body length: \(bodyString.count) chars")
                    print("[CerebrasAPI] Has tools: \(requestBody["tools"] != nil)")
                    print("[CerebrasAPI] tool_choice: \(requestBody["tool_choice"] ?? "not set")")
                    if let toolsArray = requestBody["tools"] as? [[String: Any]] {
                        print("[CerebrasAPI] Tool count: \(toolsArray.count)")
                        for (i, tool) in toolsArray.prefix(3).enumerated() {
                            if let fn = tool["function"] as? [String: Any], let name = fn["name"] {
                                print("[CerebrasAPI]   [\(i)] \(name)")
                            }
                        }
                        if toolsArray.count > 3 {
                            print("[CerebrasAPI]   ... and \(toolsArray.count - 3) more tools")
                        }
                    }
                }
                #endif

                do {
                    let (bytes, response) = try await session.bytes(for: request)

                    guard let httpResponse = response as? HTTPURLResponse else {
                        continuation.finish(throwing: APIError.invalidResponse)
                        return
                    }

                    if httpResponse.statusCode == 401 {
                        continuation.finish(throwing: APIError.invalidAPIKey)
                        return
                    }

                    if httpResponse.statusCode != 200 {
                        continuation.finish(throwing: APIError.serverError(httpResponse.statusCode))
                        return
                    }

                    // Accumulate tool calls as they stream in
                    var toolCallAccumulators: [Int: ToolCall] = [:]
                    #if DEBUG
                    var chunkIndex = 0
                    #endif

                    for try await line in bytes.lines {
                        guard line.starts(with: "data: ") else { continue }
                        let jsonString = String(line.dropFirst(6))

                        if jsonString == "[DONE]" {
                            #if DEBUG
                            print("[CerebrasAPI] Received [DONE] marker")
                            #endif
                            break
                        }

                        if let data = jsonString.data(using: .utf8) {
                            do {
                                let response = try JSONDecoder().decode(StreamResponse.self, from: data)

                                if let choice = response.choices?.first, let delta = choice.delta {
                                    #if DEBUG
                                    chunkIndex += 1
                                    let hasContent = delta.content != nil && !delta.content!.isEmpty
                                    let hasToolCalls = delta.tool_calls != nil && !delta.tool_calls!.isEmpty
                                    if chunkIndex <= 3 || hasToolCalls {
                                        print("[CerebrasAPI] Chunk \(chunkIndex): content=\(hasContent), tool_calls=\(hasToolCalls), finish_reason=\(choice.finish_reason ?? "nil")")
                                        if hasToolCalls, let tcs = delta.tool_calls {
                                            for tc in tcs {
                                                print("[CerebrasAPI]   tool_call delta: id=\(tc.id ?? "nil"), name=\(tc.function?.name ?? "nil"), args=\(tc.function?.arguments?.prefix(50) ?? "nil")")
                                            }
                                        }
                                    }
                                    #endif

                                    // Handle content
                                    if let content = delta.content, !content.isEmpty {
                                        let chunk = ChatStreamChunk(
                                            content: content,
                                            thinking: nil,
                                            toolCalls: nil
                                        )
                                        continuation.yield(chunk)
                                    }

                                    // Handle tool call deltas
                                    if let toolCallDeltas = delta.tool_calls {
                                        for toolDelta in toolCallDeltas {
                                            let index = toolDelta.index ?? 0

                                            if toolCallAccumulators[index] == nil {
                                                // Start new tool call
                                                toolCallAccumulators[index] = ToolCall(
                                                    id: toolDelta.id ?? "call_\(index)",
                                                    type: toolDelta.type ?? "function",
                                                    functionName: toolDelta.function?.name ?? "",
                                                    functionArguments: toolDelta.function?.arguments ?? ""
                                                )
                                            } else {
                                                // Append to existing tool call
                                                if let name = toolDelta.function?.name {
                                                    toolCallAccumulators[index]?.functionName += name
                                                }
                                                if let args = toolDelta.function?.arguments {
                                                    toolCallAccumulators[index]?.functionArguments += args
                                                }
                                            }
                                        }
                                    }
                                }
                            } catch {
                                print("[CerebrasAPI] Stream decode failed: \(error)")
                                print("[CerebrasAPI] Payload: \(jsonString)")
                            }
                        }
                    }

                    // Stream ended - emit accumulated tool calls (whether we got [DONE] or not)
                    #if DEBUG
                    print("[CerebrasAPI] Stream ended. Tool calls accumulated: \(toolCallAccumulators.count)")
                    for (idx, tc) in toolCallAccumulators {
                        print("[CerebrasAPI]   [\(idx)] \(tc.functionName)(\(String(tc.functionArguments.prefix(100)))...)")
                    }
                    #endif

                    if !toolCallAccumulators.isEmpty {
                        let completedCalls = toolCallAccumulators.values.sorted { $0.id < $1.id }
                        let chunk = ChatStreamChunk(
                            content: "",
                            thinking: nil,
                            toolCalls: Array(completedCalls)
                        )
                        continuation.yield(chunk)
                        #if DEBUG
                        print("[CerebrasAPI] Emitted \(completedCalls.count) tool call(s)")
                        #endif
                    }

                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }
}
