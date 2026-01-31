//
//  AnthropicAPI.swift
//  Ollama UI
//
//  Created by Assistant on 12/27/24.
//

import Foundation

class AnthropicAPI: ObservableObject {
    private let baseURL = "https://api.anthropic.com/v1"
    private let session = URLSession.shared
    private var apiKey: String?
    
    init(apiKey: String? = nil) {
        self.apiKey = apiKey
    }
    
    func setAPIKey(_ key: String?) {
        self.apiKey = key
    }
    
    struct MessageRequest: Codable {
        let model: String
        let messages: [Message]
        let max_tokens: Int
        let stream: Bool
        let temperature: Double?
        let top_p: Double?
        let top_k: Int?
        let system: String?
        
        struct Message: Codable {
            let role: String
            let content: [Content]
            
            struct Content: Codable {
                let type: String
                let text: String?
                let source: ImageSource?
                
                struct ImageSource: Codable {
                    let type: String
                    let media_type: String
                    let data: String
                }
            }
        }
    }
    
    struct MessageResponse: Codable {
        let id: String
        let type: String
        let role: String?
        let content: [Content]?
        let model: String?
        let stop_reason: String?
        let stop_sequence: String?
        let usage: Usage?
        
        struct Content: Codable {
            let type: String
            let text: String?
        }
        
        struct Usage: Codable {
            let input_tokens: Int
            let output_tokens: Int
        }
    }
    
    struct StreamResponse: Codable {
        let type: String
        let index: Int?
        let delta: Delta?
        let message: MessageResponse?
        
        struct Delta: Codable {
            let type: String?
            let text: String?
            let stop_reason: String?
            let stop_sequence: String?
        }
    }
    
    func streamChat(
        model: String,
        messages: [[String: Any]],
        systemPrompt: String?,
        settings: ChatSettings
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            Task {
                guard let apiKey = apiKey else {
                    continuation.finish(throwing: APIError.missingAPIKey)
                    return
                }
                
                guard let url = URL(string: "\(baseURL)/messages") else {
                    continuation.finish(throwing: APIError.invalidURL)
                    return
                }
                
                var request = URLRequest(url: url)
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
                request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                
                // Convert messages to Anthropic format
                var anthropicMessages: [MessageRequest.Message] = []
                
                for message in messages {
                    let role = message["role"] as? String ?? ""
                    let content = message["content"] as? String ?? ""
                    let images = message["images"] as? [String] ?? []
                    
                    // Skip system messages as they're handled separately
                    if role == "system" {
                        continue
                    }
                    
                    var contents: [MessageRequest.Message.Content] = []
                    
                    // Add text content
                    if !content.isEmpty {
                        contents.append(MessageRequest.Message.Content(
                            type: "text",
                            text: content,
                            source: nil
                        ))
                    }
                    
                    // Add image content
                    for imageBase64 in images {
                        contents.append(MessageRequest.Message.Content(
                            type: "image",
                            text: nil,
                            source: MessageRequest.Message.Content.ImageSource(
                                type: "base64",
                                media_type: "image/png",
                                data: imageBase64
                            )
                        ))
                    }
                    
                    anthropicMessages.append(MessageRequest.Message(
                        role: role == "assistant" ? "assistant" : "user",
                        content: contents
                    ))
                }
                
                let requestBody = MessageRequest(
                    model: model,
                    messages: anthropicMessages,
                    max_tokens: settings.maxTokens,
                    stream: true,
                    temperature: settings.temperature,
                    top_p: settings.topP,
                    top_k: Int(settings.topK),
                    system: systemPrompt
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
                    
                    if httpResponse.statusCode == 401 {
                        continuation.finish(throwing: APIError.invalidAPIKey)
                        return
                    }
                    
                    if httpResponse.statusCode != 200 {
                        continuation.finish(throwing: APIError.serverError(httpResponse.statusCode))
                        return
                    }
                    
                    var accumulatedText = ""
                    
                    for try await line in bytes.lines {
                        if line.starts(with: "data: ") {
                            let jsonString = String(line.dropFirst(6))
                            
                            if jsonString == "[DONE]" {
                                break
                            }
                            
                            if let data = jsonString.data(using: .utf8) {
                                do {
                                    let streamResponse = try JSONDecoder().decode(StreamResponse.self, from: data)
                                    
                                    if let text = streamResponse.delta?.text {
                                        accumulatedText += text
                                        continuation.yield(text)
                                    } else if streamResponse.type == "message_start" {
                                        // Message started
                                    } else if streamResponse.type == "message_stop" {
                                        // Message completed
                                        break
                                    }
                                } catch {
                                    print("Failed to decode stream response: \(error)")
                                    print("Raw JSON: \(jsonString)")
                                }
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

enum APIError: LocalizedError {
    case missingAPIKey
    case invalidAPIKey
    case invalidURL
    case invalidResponse
    case encodingError
    case decodingError
    case serverError(Int)
    case serverOffline
    case modelNotFound
    
    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "API key is required for this provider"
        case .invalidAPIKey:
            return "Invalid API key. Please check your settings."
        case .invalidURL:
            return "Invalid API URL"
        case .invalidResponse:
            return "Invalid response from server"
        case .encodingError:
            return "Failed to encode request"
        case .decodingError:
            return "Failed to decode response"
        case .serverError(let code):
            return "Server error: \(code)"
        case .serverOffline:
            return "Server is offline or unreachable"
        case .modelNotFound:
            return "Model not found"
        }
    }
}
