//
//  ZAIAPI.swift
//  Ollama UI
//
//  Created by Assistant on 1/8/25.
//

import Foundation

/// Lightweight client for the Zhipu AI (z.ai) GLM chat completions API
class ZAIAPI: ObservableObject {
    private let baseURL = "https://api.z.ai/api/paas/v4"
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

        struct Message: Codable {
            let role: String
            let content: String
        }
    }

    struct ChatResponse: Codable {
        let choices: [Choice]

        struct Choice: Codable {
            let delta: Delta?
            let finish_reason: String?

            struct Delta: Codable {
                let role: String?
                let content: String?
            }
        }
    }

    func streamChat(
        model: String,
        messages: [[String: Any]],
        settings: ChatSettings
    ) -> AsyncThrowingStream<String, Error> {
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
                let languageHeader = Locale.preferredLanguages.first ?? "en-US,en"
                request.setValue(languageHeader, forHTTPHeaderField: "Accept-Language")

                var zaiMessages: [ChatRequest.Message] = []

                for message in messages {
                    let role = message["role"] as? String ?? ""
                    let content = (message["content"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !content.isEmpty else { continue }
                    let messagePayload = ChatRequest.Message(role: role, content: content)
                    zaiMessages.append(messagePayload)
                }

                let clampedMaxTokens = min(max(64, settings.maxTokens), 1024)
                let clampedTemperature = min(max(settings.temperature, 0), 1)
                let clampedTopP = min(max(settings.topP, 0), 1)

                guard !zaiMessages.isEmpty else {
                    continuation.finish(throwing: APIError.encodingError)
                    return
                }

                let requestBody = ChatRequest(
                    model: model,
                    messages: zaiMessages,
                    stream: true,
                    temperature: clampedTemperature,
                    top_p: clampedTopP,
                    max_tokens: clampedMaxTokens
                )

                guard let httpBody = try? JSONEncoder().encode(requestBody) else {
                    continuation.finish(throwing: APIError.encodingError)
                    return
                }

                request.httpBody = httpBody

                #if DEBUG
                if let bodyString = String(data: httpBody, encoding: .utf8) {
                    print("[ZAIAPI] Request body: \(bodyString)")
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
                        var errorBytes: [UInt8] = []
                        for try await byte in bytes {
                            errorBytes.append(byte)
                        }
                        let errorData = Data(errorBytes)
                        if let errorString = String(data: errorData, encoding: .utf8) {
                            #if DEBUG
                            print("[ZAIAPI] Server error body: \(errorString)")
                            #endif
                        }
                        continuation.finish(throwing: APIError.serverError(httpResponse.statusCode))
                        return
                    }

                    for try await line in bytes.lines {
                        guard line.starts(with: "data: ") else { continue }
                        let jsonString = String(line.dropFirst(6))

                        if jsonString == "[DONE]" {
                            break
                        }

                        if let data = jsonString.data(using: .utf8) {
                            do {
                                let response = try JSONDecoder().decode(ChatResponse.self, from: data)
                                if let content = response.choices.first?.delta?.content {
                                    continuation.yield(content)
                                }
                            } catch {
                                #if DEBUG
                                print("[ZAIAPI] Failed to decode chunk: \(error)")
                                #endif
                            }
                        }
                    }

                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }
}
