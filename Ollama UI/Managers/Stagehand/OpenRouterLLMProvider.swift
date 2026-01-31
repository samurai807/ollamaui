//
//  OpenRouterLLMProvider.swift
//  Ollama UI
//
//  Implements Stagehand's LLMProvider protocol using OpenRouter API.
//  Supports models like mistralai/devstral-2512:free
//

import Foundation
import Stagehand

// MARK: - OpenRouter LLM Provider

/// LLM provider implementation for OpenRouter (https://openrouter.ai)
struct OpenRouterLLMProvider: LLMProvider {
    let providerID: String = "openrouter"
    let defaultModel: String
    let baseURL: URL
    private let apiKey: String

    init(baseURL: URL = URL(string: "https://openrouter.ai/api/v1")!,
          model: String = "mistralai/devstral-2512:free",
          apiKey: String) {
        self.baseURL = baseURL
        self.defaultModel = model
        self.apiKey = apiKey
    }

    func supports(model: String) -> Bool {
        // OpenRouter can serve any model available on their platform
        return true
    }

    func generateText(
        prompt: String,
        systemPrompt: String?,
        temperature: Double?,
        maxTokens: Int?
    ) async throws -> LLMResponse {
        var messages: [OpenRouterMessage] = []

        if let systemPrompt = systemPrompt {
            messages.append(OpenRouterMessage(role: "system", content: systemPrompt))
        }
        messages.append(OpenRouterMessage(role: "user", content: prompt))

        let request = OpenRouterChatRequest(
            model: defaultModel,
            messages: messages,
            temperature: temperature,
            maxTokens: maxTokens,
            stream: false,
            responseFormat: nil
        )

        let response = try await performRequest(request)

        return LLMResponse(
            id: response.id,
            content: response.choices.first?.message.content ?? "",
            model: response.model,
            usage: response.usage.map {
                TokenUsage(
                    promptTokens: $0.promptTokens,
                    completionTokens: $0.completionTokens,
                    totalTokens: $0.totalTokens
                )
            },
            finishReason: response.choices.first?.finishReason
        )
    }

    func generateObject<T: Codable>(
        prompt: String,
        systemPrompt: String?,
        schema: T.Type,
        temperature: Double?
    ) async throws -> T {
        let jsonSystemPrompt = """
        \(systemPrompt ?? "")

        IMPORTANT: Your response MUST be valid JSON only. Do not include any explanations, markdown code blocks, or other text.
        Output only the JSON object/array that matches the requested schema.
        """

        let response = try await generateText(
            prompt: prompt,
            systemPrompt: jsonSystemPrompt,
            temperature: temperature,
            maxTokens: nil
        )

        // Clean up response - remove markdown code blocks if present
        var content = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
        if content.hasPrefix("```json") {
            content = String(content.dropFirst(7))
        } else if content.hasPrefix("```") {
            content = String(content.dropFirst(3))
        }
        if content.hasSuffix("```") {
            content = String(content.dropLast(3))
        }
        content = content.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let data = content.data(using: .utf8) else {
            throw LLMError.responseParsingFailed("Could not encode response as UTF-8")
        }

        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw LLMError.responseParsingFailed("Failed to decode JSON: \(error.localizedDescription)")
        }
    }

    func streamText(
        prompt: String,
        systemPrompt: String?,
        onUpdate: @escaping @Sendable (String) -> Void
    ) async throws -> LLMResponse {
        var messages: [OpenRouterMessage] = []

        if let systemPrompt = systemPrompt {
            messages.append(OpenRouterMessage(role: "system", content: systemPrompt))
        }
        messages.append(OpenRouterMessage(role: "user", content: prompt))

        let request = OpenRouterChatRequest(
            model: defaultModel,
            messages: messages,
            temperature: nil,
            maxTokens: nil,
            stream: true,
            responseFormat: nil
        )

        let url = baseURL.appendingPathComponent("chat/completions")
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("Ollama UI", forHTTPHeaderField: "X-Title")
        urlRequest.httpBody = try JSONEncoder().encode(request)

        var fullContent = ""
        var responseId: String?
        var responseModel: String?
        var finalUsage: OpenRouterUsage?

        let (bytes, _) = try await URLSession.shared.bytes(for: urlRequest)

        for try await line in bytes.lines {
            guard line.hasPrefix("data: ") else { continue }

            let jsonString = String(line.dropFirst(6))
            guard jsonString != "[DONE]" else { break }

            guard let data = jsonString.data(using: .utf8),
                  let chunk = try? JSONDecoder().decode(OpenRouterChatResponse.self, from: data) else {
                continue
            }

            if let content = chunk.choices.first?.delta?.content {
                fullContent += content
                onUpdate(content)
            }

            if responseId == nil { responseId = chunk.id }
            if responseModel == nil { responseModel = chunk.model }
            if chunk.usage != nil { finalUsage = chunk.usage }
        }

        return LLMResponse(
            id: responseId ?? UUID().uuidString,
            content: fullContent,
            model: responseModel ?? defaultModel,
            usage: finalUsage.map {
                TokenUsage(
                    promptTokens: $0.promptTokens,
                    completionTokens: $0.completionTokens,
                    totalTokens: $0.totalTokens
                )
            },
            finishReason: "stop"
        )
    }

    // MARK: - Private Methods

    private func performRequest(_ request: OpenRouterChatRequest) async throws -> OpenRouterChatResponse {
        let url = baseURL.appendingPathComponent("chat/completions")
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("Ollama UI", forHTTPHeaderField: "X-Title")
        urlRequest.httpBody = try JSONEncoder().encode(request)

        let (data, response) = try await URLSession.shared.data(for: urlRequest)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw LLMError.requestFailed("Invalid response type")
        }

        guard httpResponse.statusCode == 200 else {
            let errorMessage = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw LLMError.requestFailed("HTTP \(httpResponse.statusCode): \(errorMessage)")
        }

        do {
            return try JSONDecoder().decode(OpenRouterChatResponse.self, from: data)
        } catch {
            throw LLMError.responseParsingFailed("Failed to decode response: \(error.localizedDescription)")
        }
    }
}

// MARK: - OpenRouter API Models

private struct OpenRouterChatRequest: Codable {
    let model: String
    let messages: [OpenRouterMessage]
    let temperature: Double?
    let maxTokens: Int?
    let stream: Bool
    let responseFormat: ResponseFormat?

    struct ResponseFormat: Codable {
        let type: String
        let jsonSchema: JSONSchema

        enum CodingKeys: String, CodingKey {
            case type
            case jsonSchema = "json_schema"
        }

        struct JSONSchema: Codable {
            let name: String
            let schema: AnyCodableValue
        }
    }

    enum CodingKeys: String, CodingKey {
        case model, messages, temperature, stream
        case maxTokens = "max_tokens"
        case responseFormat = "response_format"
    }
}

private struct OpenRouterMessage: Codable {
    let role: String
    let content: String
}

private struct OpenRouterChatResponse: Codable {
    let id: String
    let model: String
    let choices: [OpenRouterChoice]
    let usage: OpenRouterUsage?
}

private struct OpenRouterChoice: Codable {
    let index: Int
    let message: OpenRouterMessage
    let delta: OpenRouterDelta?
    let finishReason: String?

    enum CodingKeys: String, CodingKey {
        case index, message, delta
        case finishReason = "finish_reason"
    }
}

private struct OpenRouterDelta: Codable {
    let role: String?
    let content: String?
}

private struct OpenRouterUsage: Codable {
    let promptTokens: Int
    let completionTokens: Int
    let totalTokens: Int

    enum CodingKeys: String, CodingKey {
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case totalTokens = "total_tokens"
    }
}

extension OpenRouterLLMProvider: StructuredLLMProvider {
    func generateStructuredJSON(
        prompt: String,
        systemPrompt: String?,
        schema: [String: Any],
        temperature: Double?
    ) async throws -> String {
        var messages: [OpenRouterMessage] = []

        if let systemPrompt = systemPrompt {
            messages.append(OpenRouterMessage(role: "system", content: systemPrompt))
        }
        messages.append(OpenRouterMessage(role: "user", content: prompt))

        let responseFormat = OpenRouterChatRequest.ResponseFormat(
            type: "json_schema",
            jsonSchema: .init(
                name: "stagehand_schema",
                schema: AnyCodableValue(schema)
            )
        )

        let request = OpenRouterChatRequest(
            model: defaultModel,
            messages: messages,
            temperature: temperature,
            maxTokens: nil,
            stream: false,
            responseFormat: responseFormat
        )

        let response = try await performRequest(request)

        if let content = response.choices.first?.message.content,
           !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return content
        }

        if let content = response.choices.first?.delta?.content,
           !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return content
        }

        throw LLMError.responseParsingFailed("Structured output missing content")
    }
}
