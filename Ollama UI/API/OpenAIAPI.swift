//
//  OpenAIAPI.swift
//  Ollama UI
//
//  Created by Assistant on 12/27/24.
//

import Foundation

class OpenAIAPI: ObservableObject {
    private let baseURL = "https://api.openai.com/v1"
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
        
        struct Message: Codable {
            let role: String
            let content: [Content]
            
            struct Content: Codable {
                let type: String
                let text: String?
                let image_url: ImageURL?
                
                struct ImageURL: Codable {
                    let url: String
                }
            }
        }
    }
    
    struct ChatResponse: Codable {
        let id: String
        let object: String
        let created: Int
        let model: String
        let choices: [Choice]
        let usage: Usage?
        
        struct Choice: Codable {
            let index: Int
            let delta: Delta?
            let message: Message?
            let finish_reason: String?
            
            struct Delta: Codable {
                let role: String?
                let content: String?
            }
            
            struct Message: Codable {
                let role: String
                let content: String
            }
        }
        
        struct Usage: Codable {
            let prompt_tokens: Int
            let completion_tokens: Int
            let total_tokens: Int
        }
    }
    
    func streamChat(
        model: String,
        messages: [[String: Any]],
        settings: ChatSettings
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            Task {
                guard let apiKey = apiKey else {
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
                
                // Convert messages to OpenAI format
                var openaiMessages: [ChatRequest.Message] = []
                
                for message in messages {
                    let role = message["role"] as? String ?? ""
                    let content = message["content"] as? String ?? ""
                    let images = message["images"] as? [String] ?? []
                    
                    var contents: [ChatRequest.Message.Content] = []
                    
                    // Add text content
                    if !content.isEmpty {
                        contents.append(ChatRequest.Message.Content(
                            type: "text",
                            text: content,
                            image_url: nil
                        ))
                    }
                    
                    // Add image content (for vision models like GPT-4V)
                    for imageBase64 in images {
                        let dataURL = "data:image/png;base64,\(imageBase64)"
                        contents.append(ChatRequest.Message.Content(
                            type: "image_url",
                            text: nil,
                            image_url: ChatRequest.Message.Content.ImageURL(url: dataURL)
                        ))
                    }
                    
                    // If no content array needed (no images), use simple format
                    if contents.isEmpty {
                        contents.append(ChatRequest.Message.Content(
                            type: "text",
                            text: content,
                            image_url: nil
                        ))
                    }
                    
                    openaiMessages.append(ChatRequest.Message(
                        role: role,
                        content: contents
                    ))
                }
                
                let requestBody = ChatRequest(
                    model: model,
                    messages: openaiMessages,
                    stream: true,
                    temperature: settings.temperature,
                    top_p: settings.topP,
                    max_tokens: settings.maxTokens,
                    presence_penalty: Double(settings.repeatPenalty - 1.0),
                    frequency_penalty: 0.0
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
                    
                    for try await line in bytes.lines {
                        if line.starts(with: "data: ") {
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
                                    print("Failed to decode response: \(error)")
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
