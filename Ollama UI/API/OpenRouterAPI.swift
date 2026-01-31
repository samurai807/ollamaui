//
//  OpenRouterAPI.swift
//  Ollama UI
//
//  Created by Assistant on 1/4/26.
//

import Foundation

class OpenRouterAPI: ObservableObject {
    private let baseURL = "https://openrouter.ai/api/v1"
    private let session = URLSession.shared
    private var apiKey: String?

    init(apiKey: String? = nil) {
        self.apiKey = apiKey
    }

    func setAPIKey(_ key: String?) {
        self.apiKey = key
    }

    struct ChatRequest: Codable {
        let model: String
        let messages: [Message]
        let stream: Bool
        let temperature: Double?
        let top_p: Double?
        let max_tokens: Int?
        let presence_penalty: Double?
        let frequency_penalty: Double?
        let reasoning: Reasoning?
        let tools: [AnyCodableValue]?
        let tool_choice: AnyCodableValue?

        struct Message: Codable {
            let role: String
            let content: MessageContent

            enum MessageContent: Codable {
                case text(String)
                case parts([ContentPart])

                func encode(to encoder: Encoder) throws {
                    var container = encoder.singleValueContainer()
                    switch self {
                    case .text(let string):
                        try container.encode(string)
                    case .parts(let parts):
                        try container.encode(parts)
                    }
                }

                init(from decoder: Decoder) throws {
                    let container = try decoder.singleValueContainer()
                    if let string = try? container.decode(String.self) {
                        self = .text(string)
                    } else if let parts = try? container.decode([ContentPart].self) {
                        self = .parts(parts)
                    } else {
                        throw DecodingError.typeMismatch(MessageContent.self, DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Expected String or [ContentPart]"))
                    }
                }
            }

            struct ContentPart: Codable {
                let type: String
                let text: String?
                let image_url: ImageURL?

                struct ImageURL: Codable {
                    let url: String
                }
            }
        }

        struct Reasoning: Codable {
            let effort: Effort

            enum Effort: String, Codable {
                case low
                case medium
                case high
            }
        }
    }

    struct ChatResponse: Codable {
        let id: String?
        let object: String?
        let created: Int?
        let model: String?
        let choices: [Choice]?
        let usage: Usage?

        struct Choice: Codable {
            let index: Int?
            let delta: Delta?
            let message: Message?
            let finish_reason: String?

            struct Delta: Codable {
                let role: String?
                let content: String?
                let reasoning: String?
                let tool_calls: [ToolCallDelta]?
            }

            struct ToolCallDelta: Codable {
                let index: Int?
                let id: String?
                let type: String?
                let function: ToolFunctionDelta?

                struct ToolFunctionDelta: Codable {
                    let name: String?
                    let arguments: String?
                }
            }

            struct Message: Codable {
                let role: String
                let content: String?
            }
        }

        struct Usage: Codable {
            let prompt_tokens: Int?
            let completion_tokens: Int?
            let total_tokens: Int?
        }
    }

    struct ToolCall {
        var id: String
        var type: String
        var functionName: String
        var functionArguments: String
    }

    struct ChatStreamChunk {
        var content: String
        var reasoning: String?
        var toolCalls: [ToolCall]?
    }

    private func reasoningPayload(for model: String) -> ChatRequest.Reasoning? {
        let normalized = model.lowercased()
        if normalized.contains("reason") || normalized.contains("r1") || normalized.contains("o1") {
            return ChatRequest.Reasoning(effort: .medium)
        }
        return nil
    }

    private func toolsPayload(from tools: [[String: Any]]?) -> [AnyCodableValue]? {
        guard let tools, !tools.isEmpty else { return nil }
        return tools.map { AnyCodableValue($0) }
    }

    private func toolChoicePayload(from toolChoice: Any?) -> AnyCodableValue? {
        guard let toolChoice else { return nil }
        if let stringChoice = toolChoice as? String {
            return AnyCodableValue(stringChoice)
        }
        if let dictChoice = toolChoice as? [String: Any] {
            return AnyCodableValue(dictChoice)
        }
        return nil
    }

    func streamChat(
        model: String,
        messages: [[String: Any]],
        settings: ChatSettings,
        tools: [[String: Any]]? = nil,
        toolChoice: Any? = nil
    ) -> AsyncThrowingStream<ChatStreamChunk, Error> {
        AsyncThrowingStream { continuation in
            Task {
                guard let apiKey = apiKey, !apiKey.isEmpty else {
                    #if DEBUG
                    print("[OpenRouterAPI] ❌ No API key provided - OpenRouter requires an API key")
                    #endif
                    continuation.finish(throwing: APIError.missingAPIKey)
                    return
                }

                guard let url = URL(string: "\(baseURL)/chat/completions") else {
                    continuation.finish(throwing: APIError.invalidURL)
                    return
                }

                #if DEBUG
                print("[OpenRouterAPI] 📤 Sending request to \(baseURL)/chat/completions")
                print("[OpenRouterAPI] 📝 Model: \(model)")
                print("[OpenRouterAPI] 🔑 API Key: \(apiKey.prefix(10))...")
                #endif

                var request = URLRequest(url: url)
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                request.setValue("Ollama UI", forHTTPHeaderField: "X-Title")

                // Convert messages to OpenRouter format
                var openRouterMessages: [ChatRequest.Message] = []

                for message in messages {
                    let role = message["role"] as? String ?? ""
                    let content = message["content"] as? String ?? ""
                    let images = message["images"] as? [String] ?? []

                    if images.isEmpty {
                        // Simple text message
                        openRouterMessages.append(ChatRequest.Message(
                            role: role,
                            content: .text(content)
                        ))
                    } else {
                        // Message with images
                        var parts: [ChatRequest.Message.ContentPart] = []

                        if !content.isEmpty {
                            parts.append(ChatRequest.Message.ContentPart(
                                type: "text",
                                text: content,
                                image_url: nil
                            ))
                        }

                        for imageBase64 in images {
                            let dataURL = "data:image/png;base64,\(imageBase64)"
                            parts.append(ChatRequest.Message.ContentPart(
                                type: "image_url",
                                text: nil,
                                image_url: ChatRequest.Message.ContentPart.ImageURL(url: dataURL)
                            ))
                        }

                        openRouterMessages.append(ChatRequest.Message(
                            role: role,
                            content: .parts(parts)
                        ))
                    }
                }

                let requestBody = ChatRequest(
                    model: model,
                    messages: openRouterMessages,
                    stream: true,
                    temperature: settings.temperature,
                    top_p: settings.topP,
                    max_tokens: settings.maxTokens,
                    presence_penalty: Double(settings.repeatPenalty - 1.0),
                    frequency_penalty: 0.0,
                    reasoning: reasoningPayload(for: model),
                    tools: toolsPayload(from: tools),
                    tool_choice: toolChoicePayload(from: toolChoice)
                )

                guard let httpBody = try? JSONEncoder().encode(requestBody) else {
                    continuation.finish(throwing: APIError.encodingError)
                    return
                }
                request.httpBody = httpBody

                do {
                    let (bytes, response) = try await session.bytes(for: request)

                    guard let httpResponse = response as? HTTPURLResponse else {
                        continuation.finish(throwing: APIError.invalidResponse)
                        return
                    }

                    #if DEBUG
                    print("[OpenRouterAPI] 📥 Response status: \(httpResponse.statusCode)")
                    #endif

                    if httpResponse.statusCode == 401 {
                        continuation.finish(throwing: APIError.invalidAPIKey)
                        return
                    }

                    if httpResponse.statusCode != 200 {
                        #if DEBUG
                        print("[OpenRouterAPI] ❌ HTTP \(httpResponse.statusCode) - Headers: \(httpResponse.allHeaderFields)")
                        #endif
                        // Provide specific error message for 404 (model not found)
                        if httpResponse.statusCode == 404 {
                            continuation.finish(throwing: APIError.modelNotFound)
                        } else {
                            continuation.finish(throwing: APIError.serverError(httpResponse.statusCode))
                        }
                        return
                    }

                    var toolCallAccumulators: [Int: ToolCall] = [:]

                    for try await line in bytes.lines {
                        guard line.starts(with: "data: ") else { continue }
                        let jsonString = String(line.dropFirst(6))

                        if jsonString == "[DONE]" {
                            break
                        }

                        guard let data = jsonString.data(using: .utf8) else { continue }

                        do {
                            let response = try JSONDecoder().decode(ChatResponse.self, from: data)
                            guard let choice = response.choices?.first,
                                  let delta = choice.delta else {
                                continue
                            }

                            var chunk = ChatStreamChunk(
                                content: delta.content ?? "",
                                reasoning: delta.reasoning,
                                toolCalls: nil
                            )

                            if let toolCallDeltas = delta.tool_calls {
                                for callDelta in toolCallDeltas {
                                    guard let index = callDelta.index else { continue }
                                    var toolCall = toolCallAccumulators[index] ?? ToolCall(
                                        id: callDelta.id ?? "openrouter_tool_\(index)",
                                        type: callDelta.type ?? "function",
                                        functionName: callDelta.function?.name ?? "",
                                        functionArguments: ""
                                    )

                                    if let id = callDelta.id, !id.isEmpty {
                                        toolCall.id = id
                                    }

                                    if let type = callDelta.type, !type.isEmpty {
                                        toolCall.type = type
                                    }

                                    if let name = callDelta.function?.name, !name.isEmpty {
                                        toolCall.functionName = name
                                    }

                                    if let arguments = callDelta.function?.arguments, !arguments.isEmpty {
                                        toolCall.functionArguments += arguments
                                    }

                                    toolCallAccumulators[index] = toolCall
                                }

                                if choice.finish_reason == "tool_calls" {
                                    let sortedKeys = toolCallAccumulators.keys.sorted()
                                    let completedCalls = sortedKeys.compactMap { toolCallAccumulators[$0] }
                                    if !completedCalls.isEmpty {
                                        chunk.toolCalls = completedCalls
                                    }
                                    toolCallAccumulators.removeAll()
                                }
                            }

                            if let reasoning = chunk.reasoning, reasoning.isEmpty {
                                chunk.reasoning = nil
                            }

                            if !chunk.content.isEmpty || chunk.reasoning != nil || chunk.toolCalls != nil {
                                continuation.yield(chunk)
                            }
                        } catch {
                            print("Failed to decode OpenRouter response: \(error)")
                            print("Raw JSON: \(jsonString)")
                        }
                    }

                    if !toolCallAccumulators.isEmpty {
                        let sortedKeys = toolCallAccumulators.keys.sorted()
                        let completedCalls = sortedKeys.compactMap { toolCallAccumulators[$0] }
                        if !completedCalls.isEmpty {
                            continuation.yield(ChatStreamChunk(content: "", reasoning: nil, toolCalls: completedCalls))
                        }
                        toolCallAccumulators.removeAll()
                    }

                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }
}
