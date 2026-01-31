//
//  APIManager.swift
//  Ollama UI
//
//  Created by Assistant on 12/27/24.
//

import Foundation
import Combine

@MainActor
class APIManager: ObservableObject {
    @Published var configuration: APIConfiguration
    @Published var isValidatingKey = false
    @Published var keyValidationError: String?
    
    private let ollamaAPI = OllamaAPI()
    private let anthropicAPI = AnthropicAPI()
    private let openAIAPI = OpenAIAPI()
    private let cerebrasAPI = CerebrasAPI()
    private let zaiAPI = ZAIAPI()
    private let openRouterAPI = OpenRouterAPI()
    
    private let userDefaults = UserDefaults.standard
    private let apiKeyKey = "com.ollamaui.apikey" // Legacy key
    private let apiKeysKey = "com.ollamaui.apikeys"
    private let providerKey = "com.ollamaui.provider"
    private let modelKey = "com.ollamaui.selectedmodel"
    
    init() {
        // Load saved configuration
        let savedProvider = APIProvider(rawValue: userDefaults.string(forKey: providerKey) ?? "") ?? .ollama
        let savedAPIKeys = userDefaults.dictionary(forKey: apiKeysKey) as? [String: String] ?? [:]
        let legacyAPIKey = userDefaults.string(forKey: apiKeyKey)
        let savedModel = userDefaults.string(forKey: modelKey)

        var initialAPIKeys = savedAPIKeys
        if initialAPIKeys.isEmpty, let legacyAPIKey {
            initialAPIKeys[savedProvider.rawValue] = legacyAPIKey
        }

        // Set default model for OpenRouter if none saved
        let defaultModel: String?
        if savedModel != nil {
            defaultModel = savedModel
        } else if savedProvider == .openRouter {
            defaultModel = "xiaomi/mimo-v2-flash:free"
        } else {
            defaultModel = savedProvider.models.first
        }

        self.configuration = APIConfiguration(
            provider: savedProvider,
            apiKeys: initialAPIKeys,
            selectedModel: defaultModel
        )

        applyAPIKeysToClients()
    }
    
    func saveConfiguration() {
        userDefaults.set(configuration.provider.rawValue, forKey: providerKey)
        
        if configuration.apiKeys.isEmpty {
            userDefaults.removeObject(forKey: apiKeysKey)
        } else {
            userDefaults.set(configuration.apiKeys, forKey: apiKeysKey)
        }
        userDefaults.removeObject(forKey: apiKeyKey)
        
        if let model = configuration.selectedModel {
            userDefaults.set(model, forKey: modelKey)
        } else {
            userDefaults.removeObject(forKey: modelKey)
        }
        applyAPIKeysToClients()
    }
    
    func validateAPIKey() {
        guard let apiKey = configuration.apiKey, !apiKey.isEmpty else {
            keyValidationError = "Please enter an API key"
            return
        }
        
        isValidatingKey = true
        keyValidationError = nil
        
        // Simple validation - try to make a basic API call
        switch configuration.provider {
        case .anthropic:
            // Try a simple API call to validate the key
            anthropicAPI.setAPIKey(apiKey)
            // For now, we'll just check the format
            if apiKey.starts(with: "sk-ant-") {
                keyValidationError = nil
            } else {
                keyValidationError = "Invalid Anthropic API key format"
            }
            
        case .openai:
            // Try a simple API call to validate the key
            openAIAPI.setAPIKey(apiKey)
            // For now, we'll just check the format
            if apiKey.starts(with: "sk-") {
                keyValidationError = nil
            } else {
                keyValidationError = "Invalid OpenAI API key format"
            }
            
        case .ollama:
            // Ollama doesn't need API key
            keyValidationError = nil
            
        case .cerebras:
            cerebrasAPI.setAPIKey(apiKey)
            keyValidationError = nil
        case .zai:
            zaiAPI.setAPIKey(apiKey)
            keyValidationError = nil
        case .openRouter:
            openRouterAPI.setAPIKey(apiKey)
            if apiKey.starts(with: "sk-or-") {
                keyValidationError = nil
            } else {
                keyValidationError = "Invalid OpenRouter API key format"
            }
        }

        isValidatingKey = false
        
        if keyValidationError == nil {
            saveConfiguration()
        }
    }
    
    func streamChat(
        model: String,
        messages: [[String: Any]],
        settings: ChatSettings,
        tools: [[String: Any]]? = nil,
        toolChoice: Any? = nil
    ) -> AsyncThrowingStream<OllamaAPI.ChatResponse, Error> {
        switch configuration.provider {
        case .ollama:
            return ollamaAPI.streamChat(
                model: model,
                messages: messages,
                settings: settings,
                tools: tools,
                toolChoice: toolChoice
            )
            
        case .anthropic:
            // Convert Anthropic stream to OllamaAPI.ChatResponse format
            let anthropicStream = anthropicAPI.streamChat(
                model: model,
                messages: messages,
                systemPrompt: messages.first?["role"] as? String == "system" ? messages.first?["content"] as? String : nil,
                settings: settings
            )
            
            return AsyncThrowingStream { continuation in
                Task {
                    do {
                        for try await text in anthropicStream {
                            let response = OllamaAPI.ChatResponse(
                                model: model,
                                createdAt: ISO8601DateFormatter().string(from: Date()),
                                message: OllamaAPI.ChatResponse.ChatMessage(
                                    role: "assistant",
                                    content: text,
                                    thinking: nil
                                ),
                                done: false
                            )
                            continuation.yield(response)
                        }
                        
                        // Send final done message
                        let finalResponse = OllamaAPI.ChatResponse(
                            model: model,
                            createdAt: ISO8601DateFormatter().string(from: Date()),
                            message: OllamaAPI.ChatResponse.ChatMessage(
                                role: "assistant",
                                content: "",
                                thinking: nil
                            ),
                            done: true
                        )
                        continuation.yield(finalResponse)
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
            }
            
        case .openai:
            // Convert OpenAI stream to OllamaAPI.ChatResponse format
            let openaiStream = openAIAPI.streamChat(
                model: model,
                messages: messages,
                settings: settings
            )
            
            return AsyncThrowingStream { continuation in
                Task {
                    do {
                        for try await text in openaiStream {
                            let response = OllamaAPI.ChatResponse(
                                model: model,
                                createdAt: ISO8601DateFormatter().string(from: Date()),
                                message: OllamaAPI.ChatResponse.ChatMessage(
                                    role: "assistant",
                                    content: text,
                                    thinking: nil
                                ),
                                done: false
                            )
                            continuation.yield(response)
                        }
                        
                        // Send final done message
                        let finalResponse = OllamaAPI.ChatResponse(
                            model: model,
                            createdAt: ISO8601DateFormatter().string(from: Date()),
                            message: OllamaAPI.ChatResponse.ChatMessage(
                                role: "assistant",
                                content: "",
                                thinking: nil
                            ),
                            done: true
                        )
                        continuation.yield(finalResponse)
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
            }
            
        case .cerebras:
            let cerebrasStream = cerebrasAPI.streamChat(
                model: model,
                messages: messages,
                settings: settings,
                tools: tools,
                toolChoice: toolChoice as? String
            )

            return AsyncThrowingStream { continuation in
                Task {
                    do {
                        // Buffer for parsing <think> tags that may span chunks
                        var buffer = ""
                        var insideThinking = false

                        for try await chunk in cerebrasStream {
                            // Handle tool calls first
                            if let toolCalls = chunk.toolCalls, !toolCalls.isEmpty {
                                // Convert Cerebras tool calls to OllamaAPI format
                                let ollamaToolCalls: [OllamaAPI.ChatResponse.ChatMessage.ToolCallInvocation] = toolCalls.compactMap { tc in
                                    guard let argsData = tc.functionArguments.data(using: .utf8),
                                          let args = try? JSONDecoder().decode([String: AnyCodableValue].self, from: argsData) else {
                                        return nil
                                    }
                                    return OllamaAPI.ChatResponse.ChatMessage.ToolCallInvocation(
                                        type: "function",
                                        function: OllamaAPI.ChatResponse.ChatMessage.ToolCallInvocation.ToolFunction(
                                            name: tc.functionName,
                                            arguments: args
                                        )
                                    )
                                }

                                if !ollamaToolCalls.isEmpty {
                                    var message = OllamaAPI.ChatResponse.ChatMessage(
                                        role: "assistant",
                                        content: "",
                                        thinking: nil
                                    )
                                    message.toolCalls = ollamaToolCalls

                                    let response = OllamaAPI.ChatResponse(
                                        model: model,
                                        createdAt: ISO8601DateFormatter().string(from: Date()),
                                        message: message,
                                        done: false
                                    )
                                    continuation.yield(response)
                                }
                                continue
                            }

                            // Handle content with <think> tag parsing
                            buffer += chunk.content

                            // Process buffer to extract thinking and content
                            while true {
                                if insideThinking {
                                    // Look for closing </think> tag
                                    if let endRange = buffer.range(of: "</think>") {
                                        // Extract thinking content up to the tag
                                        let thinkContent = String(buffer[..<endRange.lowerBound])

                                        // Emit the thinking chunk
                                        let response = OllamaAPI.ChatResponse(
                                            model: model,
                                            createdAt: ISO8601DateFormatter().string(from: Date()),
                                            message: OllamaAPI.ChatResponse.ChatMessage(
                                                role: "assistant",
                                                content: "",
                                                thinking: thinkContent
                                            ),
                                            done: false
                                        )
                                        continuation.yield(response)

                                        // Remove processed content including </think>
                                        buffer = String(buffer[endRange.upperBound...])
                                        insideThinking = false
                                    } else {
                                        // Still inside thinking, emit what we have as thinking
                                        if !buffer.isEmpty {
                                            let response = OllamaAPI.ChatResponse(
                                                model: model,
                                                createdAt: ISO8601DateFormatter().string(from: Date()),
                                                message: OllamaAPI.ChatResponse.ChatMessage(
                                                    role: "assistant",
                                                    content: "",
                                                    thinking: buffer
                                                ),
                                                done: false
                                            )
                                            continuation.yield(response)
                                            buffer = ""
                                        }
                                        break
                                    }
                                } else {
                                    // Look for opening <think> tag
                                    if let startRange = buffer.range(of: "<think>") {
                                        // Emit content before the tag
                                        let contentBefore = String(buffer[..<startRange.lowerBound])
                                        if !contentBefore.isEmpty {
                                            let response = OllamaAPI.ChatResponse(
                                                model: model,
                                                createdAt: ISO8601DateFormatter().string(from: Date()),
                                                message: OllamaAPI.ChatResponse.ChatMessage(
                                                    role: "assistant",
                                                    content: contentBefore,
                                                    thinking: nil
                                                ),
                                                done: false
                                            )
                                            continuation.yield(response)
                                        }

                                        // Remove processed content including <think>
                                        buffer = String(buffer[startRange.upperBound...])
                                        insideThinking = true
                                    } else {
                                        // No <think> tag found, but might be partial tag at end
                                        // Keep last few chars in case "<think>" spans chunks
                                        let safeLength = max(0, buffer.count - 7)
                                        if safeLength > 0 {
                                            let safeContent = String(buffer.prefix(safeLength))
                                            let response = OllamaAPI.ChatResponse(
                                                model: model,
                                                createdAt: ISO8601DateFormatter().string(from: Date()),
                                                message: OllamaAPI.ChatResponse.ChatMessage(
                                                    role: "assistant",
                                                    content: safeContent,
                                                    thinking: nil
                                                ),
                                                done: false
                                            )
                                            continuation.yield(response)
                                            buffer = String(buffer.suffix(7))
                                        }
                                        break
                                    }
                                }
                            }
                        }

                        // Flush any remaining buffer content
                        if !buffer.isEmpty {
                            let response = OllamaAPI.ChatResponse(
                                model: model,
                                createdAt: ISO8601DateFormatter().string(from: Date()),
                                message: OllamaAPI.ChatResponse.ChatMessage(
                                    role: "assistant",
                                    content: insideThinking ? "" : buffer,
                                    thinking: insideThinking ? buffer : nil
                                ),
                                done: false
                            )
                            continuation.yield(response)
                        }

                        let finalResponse = OllamaAPI.ChatResponse(
                            model: model,
                            createdAt: ISO8601DateFormatter().string(from: Date()),
                            message: OllamaAPI.ChatResponse.ChatMessage(
                                role: "assistant",
                                content: "",
                                thinking: nil
                            ),
                            done: true
                        )
                        continuation.yield(finalResponse)
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
            }
        case .zai:
            let zaiStream = zaiAPI.streamChat(
                model: model,
                messages: messages,
                settings: settings
            )

            return AsyncThrowingStream { continuation in
                Task {
                    do {
                        for try await text in zaiStream {
                            let response = OllamaAPI.ChatResponse(
                                model: model,
                                createdAt: ISO8601DateFormatter().string(from: Date()),
                                message: OllamaAPI.ChatResponse.ChatMessage(
                                    role: "assistant",
                                    content: text,
                                    thinking: nil
                                ),
                                done: false
                            )
                            continuation.yield(response)
                        }

                        let finalResponse = OllamaAPI.ChatResponse(
                            model: model,
                            createdAt: ISO8601DateFormatter().string(from: Date()),
                            message: OllamaAPI.ChatResponse.ChatMessage(
                                role: "assistant",
                                content: "",
                                thinking: nil
                            ),
                            done: true
                        )
                        continuation.yield(finalResponse)
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
            }

        case .openRouter:
            let openRouterStream = openRouterAPI.streamChat(
                model: model,
                messages: messages,
                settings: settings,
                tools: tools,
                toolChoice: toolChoice
            )

            return AsyncThrowingStream { continuation in
                Task {
                    do {
                        for try await chunk in openRouterStream {
                            var emitted = false

                            if let toolCalls = chunk.toolCalls, !toolCalls.isEmpty {
                                let ollamaToolCalls: [OllamaAPI.ChatResponse.ChatMessage.ToolCallInvocation] = toolCalls.compactMap { call in
                                    guard let data = call.functionArguments.data(using: .utf8),
                                          let args = try? JSONDecoder().decode([String: AnyCodableValue].self, from: data) else {
                                        return nil
                                    }
                                    return OllamaAPI.ChatResponse.ChatMessage.ToolCallInvocation(
                                        type: call.type,
                                        function: OllamaAPI.ChatResponse.ChatMessage.ToolCallInvocation.ToolFunction(
                                            name: call.functionName,
                                            arguments: args
                                        )
                                    )
                                }

                                if !ollamaToolCalls.isEmpty {
                                    var message = OllamaAPI.ChatResponse.ChatMessage(
                                        role: "assistant",
                                        content: "",
                                        thinking: nil
                                    )
                                    message.toolCalls = ollamaToolCalls

                                    let response = OllamaAPI.ChatResponse(
                                        model: model,
                                        createdAt: ISO8601DateFormatter().string(from: Date()),
                                        message: message,
                                        done: false
                                    )
                                    continuation.yield(response)
                                    emitted = true
                                }
                            }

                            if let reasoning = chunk.reasoning, !reasoning.isEmpty {
                                let response = OllamaAPI.ChatResponse(
                                    model: model,
                                    createdAt: ISO8601DateFormatter().string(from: Date()),
                                    message: OllamaAPI.ChatResponse.ChatMessage(
                                        role: "assistant",
                                        content: "",
                                        thinking: reasoning
                                    ),
                                    done: false
                                )
                                continuation.yield(response)
                                emitted = true
                            }

                            if !chunk.content.isEmpty {
                                let response = OllamaAPI.ChatResponse(
                                    model: model,
                                    createdAt: ISO8601DateFormatter().string(from: Date()),
                                    message: OllamaAPI.ChatResponse.ChatMessage(
                                        role: "assistant",
                                        content: chunk.content,
                                        thinking: nil
                                    ),
                                    done: false
                                )
                                continuation.yield(response)
                                emitted = true
                            }

                            if !emitted {
                                continue
                            }
                        }

                        let finalResponse = OllamaAPI.ChatResponse(
                            model: model,
                            createdAt: ISO8601DateFormatter().string(from: Date()),
                            message: OllamaAPI.ChatResponse.ChatMessage(
                                role: "assistant",
                                content: "",
                                thinking: nil
                            ),
                            done: true
                        )
                        continuation.yield(finalResponse)
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
            }
        }
    }

    func getAvailableModels() -> [String] {
        switch configuration.provider {
        case .ollama:
            // These will be loaded dynamically from the Ollama server
            return []
        case .openai:
            return APIProvider.openai.models
        case .anthropic:
            return APIProvider.anthropic.models
        case .cerebras:
            return APIProvider.cerebras.models
        case .zai:
            return APIProvider.zai.models
        case .openRouter:
            return APIProvider.openRouter.models
        }
    }

    private func applyAPIKeysToClients() {
        anthropicAPI.setAPIKey(configuration.apiKey(for: .anthropic))
        openAIAPI.setAPIKey(configuration.apiKey(for: .openai))
        cerebrasAPI.setAPIKey(configuration.apiKey(for: .cerebras))
        zaiAPI.setAPIKey(configuration.apiKey(for: .zai))
        openRouterAPI.setAPIKey(configuration.apiKey(for: .openRouter))
    }
}
