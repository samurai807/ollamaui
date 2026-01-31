//
//  APIProvider.swift
//  Ollama UI
//
//  Created by Assistant on 12/27/24.
//

import Foundation

enum APIProvider: String, CaseIterable, Codable {
    case ollama = "Ollama"
    case openai = "OpenAI"
    case anthropic = "Anthropic (Claude)"
    case cerebras = "Cerebras"
    case zai = "Z.AI (GLM)"
    case openRouter = "OpenRouter"
    
    var requiresAPIKey: Bool {
        switch self {
        case .ollama:
            return false
        case .openai, .anthropic, .cerebras, .zai, .openRouter:
            return true
        }
    }
    
    var baseURL: String {
        switch self {
        case .ollama:
            return "http://localhost:11434"
        case .openai:
            return "https://api.openai.com/v1"
        case .anthropic:
            return "https://api.anthropic.com/v1"
        case .cerebras:
            return "https://api.cerebras.ai/v1"
        case .zai:
            return "https://api.z.ai/api/paas/v4"
        case .openRouter:
            return "https://openrouter.ai/api/v1"
        }
    }
    
    var icon: String {
        switch self {
        case .ollama:
            return "server.rack"
        case .openai:
            return "brain"
        case .anthropic:
            return "sparkles"
        case .cerebras:
            return "cpu"
        case .zai:
            return "bolt"
        case .openRouter:
            return "globe"
        }
    }
    
    var models: [String] {
        switch self {
        case .ollama:
            return [] // Dynamically loaded
        case .openai:
            return [
                "gpt-4-turbo-preview",
                "gpt-4",
                "gpt-4-32k",
                "gpt-3.5-turbo",
                "gpt-3.5-turbo-16k"
            ]
        case .anthropic:
            return [
                "claude-3-opus-20240229",
                "claude-3-sonnet-20240229",
                "claude-3-haiku-20240307",
                "claude-2.1",
                "claude-2.0",
                "claude-instant-1.2"
            ]
        case .cerebras:
            return [
                "llama-3.3-70b",
                "llama-3.1-70b",
                "llama-3.1-8b",
                "llama-3.1-405b",
                "gpt-oss-120b",
                "qwen-3-32b"
            ]
        case .zai:
            return [
                "glm-4.7",
                "glm"
            ]
        case .openRouter:
            return [
                "xiaomi/mimo-v2-flash:free",
                "mistralai/devstral-2512:free",
                "meta-llama/llama-3.2-3b-instruct:free",
                "google/gemma-2-9b-it:free",
                "mistralai/mistral-7b-instruct:free"
            ]
        }
    }

    struct FeaturedModel: Identifiable {
        let id: String
        let title: String
        let parameterLabel: String
        let costLabel: String
    }
    
    var featuredModels: [FeaturedModel] {
        switch self {
        case .cerebras:
            return [
                FeaturedModel(
                    id: "gpt-oss-120b",
                    title: "OpenAI GPT OSS",
                    parameterLabel: "120 billion",
                    costLabel: "~3000"
                ),
                FeaturedModel(
                    id: "qwen-3-32b",
                    title: "Qwen 3 32B",
                    parameterLabel: "32 billion",
                    costLabel: "~2600"
                )
            ]
        case .zai:
            return [
                FeaturedModel(
                    id: "glm-4.7",
                    title: "GLM 4.7",
                    parameterLabel: "Flagship",
                    costLabel: "z.ai"
                )
            ]
        default:
            return []
        }
    }

    static func provider(forModelName name: String) -> APIProvider? {
        for provider in APIProvider.allCases where provider != .ollama {
            if provider.models.contains(name) {
                return provider
            }
        }
        return nil
    }
}

struct APIConfiguration: Codable {
    var provider: APIProvider
    var apiKeys: [String: String]
    var customBaseURL: String?
    var selectedModel: String?
    
    init(
        provider: APIProvider = .ollama,
        apiKeys: [String: String] = [:],
        customBaseURL: String? = nil,
        selectedModel: String? = nil
    ) {
        self.provider = provider
        self.apiKeys = apiKeys
        self.customBaseURL = customBaseURL
        self.selectedModel = selectedModel
    }
    
    var apiKey: String? {
        get { apiKeys[provider.rawValue] }
        set { setAPIKey(newValue, for: provider) }
    }
    
    func apiKey(for provider: APIProvider) -> String? {
        apiKeys[provider.rawValue]
    }
    
    mutating func setAPIKey(_ key: String?, for provider: APIProvider) {
        guard let trimmed = key?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            apiKeys.removeValue(forKey: provider.rawValue)
            return
        }
        apiKeys[provider.rawValue] = trimmed
    }
    
    func configuredProviders() -> [APIProvider] {
        APIProvider.allCases.filter {
            $0 != .ollama && (apiKeys[$0.rawValue]?.isEmpty == false)
        }
    }
}
