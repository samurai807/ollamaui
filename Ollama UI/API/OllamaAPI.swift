//
//  OllamaAPI.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 9/8/25.
//

import Foundation

struct OllamaAPI {
    private let baseURL = "http://127.0.0.1:11434"

    // MARK: - Performance: Custom URLSession with optimized configuration
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30        // 30s for request setup
        config.timeoutIntervalForResource = 300      // 5min for full response
        config.httpMaximumConnectionsPerHost = 4     // Allow parallel connections
        config.requestCachePolicy = .reloadIgnoringLocalCacheData  // Don't cache LLM responses
        config.urlCache = nil                        // Disable cache storage
        return URLSession(configuration: config)
    }()

    /// Pre-warm the connection to Ollama server to eliminate cold-start latency
    /// Call this on app launch or when switching models
    func warmConnection() async {
        guard let url = URL(string: "\(baseURL)/api/tags") else { return }
        _ = try? await session.data(from: url)
        #if DEBUG
        print("[OllamaAPI] Connection pre-warmed")
        #endif
    }
    
    enum APIError: LocalizedError {
        case invalidURL
        case noData
        case decodingError
        case serverOffline
        case modelNotFound
        case ollamaError(String)

        var errorDescription: String? {
            switch self {
            case .invalidURL:
                return "Invalid API URL"
            case .noData:
                return "No data received from server"
            case .decodingError:
                return "Failed to decode response"
            case .serverOffline:
                return "Ollama server is offline. Please start 'ollama serve'"
            case .modelNotFound:
                return "Model not found. Please pull the model first"
            case .ollamaError(let message):
                return "Ollama error: \(message)"
            }
        }
    }

    /// Response structure for Ollama error messages
    private struct OllamaErrorResponse: Codable {
        let error: String
    }
    
    func listModels() async throws -> [OllamaModel] {
        guard let url = URL(string: "\(baseURL)/api/tags") else {
            throw APIError.invalidURL
        }
        
        do {
            let (data, response) = try await session.data(from: url)
            
            guard let httpResponse = response as? HTTPURLResponse else {
                throw APIError.serverOffline
            }
            
            if httpResponse.statusCode != 200 {
                throw APIError.serverOffline
            }
            
            let decoder = JSONDecoder()
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSSSSSSSXXXXX"
            formatter.locale = Locale(identifier: "en_US_POSIX")
            decoder.dateDecodingStrategy = .formatted(formatter)
            let modelResponse = try decoder.decode(OllamaModelResponse.self, from: data)
            return modelResponse.models
        } catch {
            if error is URLError {
                throw APIError.serverOffline
            }
            throw error
        }
    }
    
    func pullModel(name: String) -> AsyncThrowingStream<OllamaPullProgress, Error> {
        AsyncThrowingStream { continuation in
            Task {
                guard let url = URL(string: "\(baseURL)/api/pull") else {
                    continuation.finish(throwing: APIError.invalidURL)
                    return
                }
                
                var request = URLRequest(url: url)
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                
                let body = ["name": name]
                request.httpBody = try? JSONEncoder().encode(body)
                
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    
                    guard let httpResponse = response as? HTTPURLResponse,
                          httpResponse.statusCode == 200 else {
                        continuation.finish(throwing: APIError.serverOffline)
                        return
                    }
                    
                    for try await line in bytes.lines {
                        if let data = line.data(using: .utf8),
                           let progress = try? JSONDecoder().decode(OllamaPullProgress.self, from: data) {
                            continuation.yield(progress)
                        }
                    }
                    
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }
    
    func deleteModel(name: String) async throws {
        guard let url = URL(string: "\(baseURL)/api/delete") else {
            throw APIError.invalidURL
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        let body = ["name": name]
        request.httpBody = try JSONEncoder().encode(body)
        
        let (_, response) = try await session.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw APIError.serverOffline
        }
    }
    
    struct ChatResponse: Codable {
        let model: String
        let createdAt: String
        let message: ChatMessage
        let done: Bool
        
        init(model: String, createdAt: String, message: ChatMessage, done: Bool) {
            self.model = model
            self.createdAt = createdAt
            self.message = message
            self.done = done
        }
        
        enum CodingKeys: String, CodingKey {
            case model
            case createdAt = "created_at"
            case message
            case done
        }
        
        struct ChatMessage: Codable {
            let role: String
            var content: String
            // Optional thinking field separate from content
            var thinking: String?
            var toolCalls: [ToolCallInvocation]?
            
            init(role: String, content: String, thinking: String? = nil) {
                self.role = role
                self.content = content
                self.thinking = thinking
            }
            
            enum CodingKeys: String, CodingKey {
                case role
                case content
                case thinking
                case toolCalls = "tool_calls"
            }
            
            // Custom decoder to ensure we get proper content
            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                role = try container.decode(String.self, forKey: .role)
                thinking = try container.decodeIfPresent(String.self, forKey: .thinking)
                
                // Always keep thinking and content separate
                // Don't move thinking to content - let them be independent
                content = try container.decode(String.self, forKey: .content)
                toolCalls = try container.decodeIfPresent([ToolCallInvocation].self, forKey: .toolCalls)
            }

            struct ToolCallInvocation: Codable {
                let type: String?
                let function: ToolFunction?

                struct ToolFunction: Codable {
                    let name: String
                    let arguments: [String: AnyCodableValue]?
                }

                func toParsedToolCall() -> ParsedToolCall? {
                    guard let name = function?.name else { return nil }
                    let args = function?.arguments?.mapValues { $0.value } ?? [:]
                    return ParsedToolCall(tool: name, arguments: args)
                }
            }
        }
    }
    
    func streamChat(
        model: String,
        messages: [[String: Any]],
        settings: ChatSettings,
        tools: [[String: Any]]? = nil,
        toolChoice: Any? = nil
    ) -> AsyncThrowingStream<ChatResponse, Error> {
        AsyncThrowingStream { continuation in
            Task {
                #if DEBUG
                print("[OllamaAPI] Starting chat with model: \(model)")
                #endif
                guard let url = URL(string: "\(baseURL)/api/chat") else {
                    continuation.finish(throwing: APIError.invalidURL)
                    return
                }

                var request = URLRequest(url: url)
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")

                var body: [String: Any] = [
                    "model": model,
                    "messages": messages,
                    "stream": true,
                    "options": [
                        "temperature": settings.temperature,
                        "top_p": settings.topP,
                        "top_k": settings.topK,
                        "repeat_penalty": settings.repeatPenalty,
                        "seed": settings.seed as Any,
                        "num_predict": settings.maxTokens,
                        "num_ctx": settings.numCtx
                    ]
                ]

                if let tools = tools, !tools.isEmpty {
                    body["tools"] = tools
                    #if DEBUG
                    print("[OllamaAPI] 🔧 Including \(tools.count) tool(s) in request:")
                    for tool in tools {
                        if let function = tool["function"] as? [String: Any],
                           let name = function["name"] as? String {
                            print("[OllamaAPI]   - \(name)")
                        }
                    }
                    #endif
                }
                #if DEBUG
                if tools == nil || (tools?.isEmpty ?? true) {
                    print("[OllamaAPI] No tools included in request")
                }
                #endif

                // Note: Ollama's tool_choice support is limited
                // Only pass it if tools are present and the model likely supports it
                #if DEBUG
                if let toolChoice = toolChoice, tools != nil {
                    // Ollama prefers "auto" or omitting tool_choice entirely
                    // "required" may not work on all models
                    print("[OllamaAPI] ⚠️ tool_choice=\(toolChoice) - Note: Not all Ollama models support this")
                }
                #endif

                guard let httpBody = try? JSONSerialization.data(withJSONObject: body) else {
                    #if DEBUG
                    print("[OllamaAPI] Failed to serialize request body")
                    #endif
                    continuation.finish(throwing: APIError.decodingError)
                    return
                }
                request.httpBody = httpBody
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    
                    guard let httpResponse = response as? HTTPURLResponse else {
                        continuation.finish(throwing: APIError.serverOffline)
                        return
                    }
                    
                    if httpResponse.statusCode == 404 {
                        continuation.finish(throwing: APIError.modelNotFound)
                        return
                    }
                    
                    if httpResponse.statusCode != 200 {
                        continuation.finish(throwing: APIError.serverOffline)
                        return
                    }
                    
                    for try await line in bytes.lines {
                        if let data = line.data(using: .utf8) {
                            // First check if this is an error response from Ollama
                            if let errorResponse = try? JSONDecoder().decode(OllamaErrorResponse.self, from: data) {
                                #if DEBUG
                                print("[OllamaAPI] ❌ Ollama error: \(errorResponse.error)")
                                #endif
                                continuation.finish(throwing: APIError.ollamaError(errorResponse.error))
                                return
                            }

                            do {
                                let response = try JSONDecoder().decode(ChatResponse.self, from: data)
                                continuation.yield(response)

                                if response.done {
                                    break
                                }
                            } catch {
                                #if DEBUG
                                print("[OllamaAPI] Failed to decode response: \(error)")
                                print("[OllamaAPI] Raw line: \(line)")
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
    
    func generateCompletion(
        model: String,
        prompt: String,
        settings: ChatSettings
    ) async throws -> String {
        guard let url = URL(string: "\(baseURL)/api/generate") else {
            throw APIError.invalidURL
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        let body: [String: Any] = [
            "model": model,
            "prompt": prompt,
            "stream": false,
            "options": [
                "temperature": settings.temperature,
                "top_p": settings.topP,
                "top_k": settings.topK,
                "repeat_penalty": settings.repeatPenalty,
                "seed": settings.seed as Any,
                "num_predict": settings.maxTokens,
                "num_ctx": settings.numCtx
            ]
        ]
        
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        
        let (data, response) = try await session.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw APIError.serverOffline
        }
        
        struct GenerateResponse: Codable {
            let response: String
        }
        
        let generateResponse = try JSONDecoder().decode(GenerateResponse.self, from: data)
        return generateResponse.response
    }
}
