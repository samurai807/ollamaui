//
//  OllamaLLMProvider.swift
//  Ollama UI
//
//  Implements Stagehand's LLMProvider protocol using the Ollama API.
//

import Foundation
import Stagehand

// MARK: - Ollama LLM Provider

/// LLM provider implementation for Ollama local models
struct OllamaLLMProvider: LLMProvider {
    let providerID: String = "ollama"
    let defaultModel: String
    let baseURL: URL

    // Explicit Sendable conformance - struct is naturally Sendable since all properties are Sendable

    init(baseURL: URL = URL(string: "http://127.0.0.1:11434")!, model: String = "llama3.2") {
        self.baseURL = baseURL
        self.defaultModel = model
    }

    func supports(model: String) -> Bool {
        // Ollama can serve any model that's been pulled
        return true
    }

    func generateText(
        prompt: String,
        systemPrompt: String?,
        temperature: Double?,
        maxTokens: Int?
    ) async throws -> LLMResponse {
        var request = OllamaChatRequest(
            model: defaultModel,
            messages: [],
            stream: false,
            options: OllamaOptions(
                temperature: temperature,
                numPredict: maxTokens
            )
        )

        if let systemPrompt = systemPrompt {
            request.messages.append(OllamaChatMessage(role: "system", content: systemPrompt))
        }
        request.messages.append(OllamaChatMessage(role: "user", content: prompt))

        let response = try await performRequest(request)

        return LLMResponse(
            id: response.id ?? UUID().uuidString,
            content: response.message?.content ?? "",
            model: response.model ?? defaultModel,
            usage: response.tokenUsage,
            finishReason: response.done ? "stop" : nil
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
        var request = OllamaChatRequest(
            model: defaultModel,
            messages: [],
            stream: true,
            options: nil
        )

        if let systemPrompt = systemPrompt {
            request.messages.append(OllamaChatMessage(role: "system", content: systemPrompt))
        }
        request.messages.append(OllamaChatMessage(role: "user", content: prompt))

        let url = baseURL.appendingPathComponent("api/chat")
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONEncoder().encode(request)

        var fullContent = ""
        var finalResponse: OllamaChatResponse?

        let (bytes, _) = try await URLSession.shared.bytes(for: urlRequest)

        for try await line in bytes.lines {
            guard !line.isEmpty,
                  let data = line.data(using: .utf8),
                  let chunk = try? JSONDecoder().decode(OllamaChatResponse.self, from: data) else {
                continue
            }

            if let content = chunk.message?.content {
                fullContent += content
                onUpdate(content)
            }

            if chunk.done {
                finalResponse = chunk
            }
        }

        return LLMResponse(
            id: finalResponse?.id ?? UUID().uuidString,
            content: fullContent,
            model: finalResponse?.model ?? defaultModel,
            usage: finalResponse?.tokenUsage,
            finishReason: "stop"
        )
    }

    // MARK: - Private Methods

    private func performRequest(_ request: OllamaChatRequest) async throws -> OllamaChatResponse {
        let url = baseURL.appendingPathComponent("api/chat")
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONEncoder().encode(request)

        let (data, response) = try await URLSession.shared.data(for: urlRequest)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw LLMError.requestFailed("Invalid response type")
        }

        guard httpResponse.statusCode == 200 else {
            let errorMessage = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw LLMError.requestFailed("HTTP \(httpResponse.statusCode): \(errorMessage)")
        }

        return try JSONDecoder().decode(OllamaChatResponse.self, from: data)
    }
}

// MARK: - Ollama API Models

private struct OllamaChatRequest: Codable {
    let model: String
    var messages: [OllamaChatMessage]
    let stream: Bool
    let options: OllamaOptions?
}

private struct OllamaChatMessage: Codable {
    let role: String
    let content: String
}

private struct OllamaOptions: Codable {
    let temperature: Double?
    let numPredict: Int?

    enum CodingKeys: String, CodingKey {
        case temperature
        case numPredict = "num_predict"
    }
}

private struct OllamaChatResponse: Codable {
    let id: String?
    let model: String?
    let createdAt: String?
    let message: OllamaChatMessage?
    let done: Bool
    let doneReason: String?
    let totalDuration: Int64?
    let loadDuration: Int64?
    let promptEvalCount: Int?
    let promptEvalDuration: Int64?
    let evalCount: Int?
    let evalDuration: Int64?

    enum CodingKeys: String, CodingKey {
        case id
        case model
        case createdAt = "created_at"
        case message
        case done
        case doneReason = "done_reason"
        case totalDuration = "total_duration"
        case loadDuration = "load_duration"
        case promptEvalCount = "prompt_eval_count"
        case promptEvalDuration = "prompt_eval_duration"
        case evalCount = "eval_count"
        case evalDuration = "eval_duration"
    }

    var tokenUsage: TokenUsage? {
        guard let promptCount = promptEvalCount,
              let evalCount = evalCount else { return nil }
        return TokenUsage(
            promptTokens: promptCount,
            completionTokens: evalCount,
            totalTokens: promptCount + evalCount
        )
    }
}
