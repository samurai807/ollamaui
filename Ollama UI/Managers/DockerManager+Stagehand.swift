//
//  Extension to DockerManager for Stagehand support
//
//  Updated to use the real Stagehand library via StagehandIntegration.
//  Now uses OpenRouter by default for better browser automation.
//

import Foundation
import ObjectiveC

// MARK: - DockerManager Stagehand Extension

extension DockerManager {
    /// Associated object keys
    private static var stagehandIntegrationKey: UInt8 = 0

    /// Stagehand integration instance for natural language browser automation
    var stagehandIntegration: StagehandIntegration? {
        get {
            objc_getAssociatedObject(self, &Self.stagehandIntegrationKey) as? StagehandIntegration
        }
        set {
            objc_setAssociatedObject(self, &Self.stagehandIntegrationKey, newValue, .OBJC_ASSOCIATION_RETAIN)
        }
    }

    /// Get OpenRouter API key from UserDefaults
    private func getOpenRouterAPIKey() -> String? {
        let userDefaults = UserDefaults.standard
        let apiKeysKey = "com.ollamaui.apikeys"
        guard let apiKeys = userDefaults.dictionary(forKey: apiKeysKey) as? [String: String] else {
            return nil
        }
        return apiKeys["OpenRouter"]
    }

    /// Get or create the Stagehand integration
    /// Uses OpenRouter with gemini-3-flash-preview if API key is available, otherwise falls back to Ollama
    @MainActor
    func getStagehandIntegration() async throws -> StagehandIntegration {
        if let existing = stagehandIntegration {
            return existing
        }

        // Try to get OpenRouter API key first
        let openRouterAPIKey = getOpenRouterAPIKey()

        let config: StagehandIntegration.Configuration
        let providerType: StagehandIntegration.LLMProviderType
        let modelName: String

        if let apiKey = openRouterAPIKey, !apiKey.isEmpty {
            // Use OpenRouter with gemini-3-flash-preview (structured outputs)
            providerType = .openrouter
            modelName = "google/gemini-3-flash-preview"

            #if DEBUG
            print("[DockerManager+Stagehand] Using OpenRouter with model: \(modelName)")
            #endif

            config = StagehandIntegration.Configuration(
                verbose: false,
                cacheEnabled: true,
                timeout: 30.0,
                providerType: .openrouter,
                ollamaBaseURL: URL(string: "http://127.0.0.1:11434")!,
                openrouterBaseURL: URL(string: "https://openrouter.ai/api/v1")!,
                modelName: modelName,
                openrouterAPIKey: apiKey
            )
        } else {
            // Fall back to Ollama
            providerType = .ollama
            modelName = self.selectedModelName ?? "gemma3:27b"

            #if DEBUG
            print("[DockerManager+Stagehand] OpenRouter API key not found, using Ollama with model: \(modelName)")
            #endif

            config = StagehandIntegration.Configuration(
                verbose: false,
                cacheEnabled: true,
                timeout: 30.0,
                providerType: .ollama,
                ollamaBaseURL: URL(string: "http://127.0.0.1:11434")!,
                openrouterBaseURL: URL(string: "https://openrouter.ai/api/v1")!,
                modelName: modelName,
                openrouterAPIKey: ""
            )
        }

        // Create Stagehand integration
        let integration = StagehandIntegration(
            automation: browserAutomation,
            modelName: modelName,
            ollamaBaseURL: URL(string: "http://127.0.0.1:11434")!,
            openrouterBaseURL: URL(string: "https://openrouter.ai/api/v1")!,
            openrouterAPIKey: openRouterAPIKey ?? "",
            providerType: providerType
        )

        // Initialize with configuration
        try await integration.initialize(configuration: config)

        self.stagehandIntegration = integration
        return integration
    }

    /// Clean up Stagehand resources
    func cleanupStagehand() async {
        if let integration = stagehandIntegration {
            try? await integration.close()
            self.stagehandIntegration = nil
        }
    }
}
