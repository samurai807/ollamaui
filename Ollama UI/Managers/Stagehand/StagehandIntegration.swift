//
//  StagehandIntegration.swift
//  Ollama UI
//
//  Main facade for integrating Stagehand library with Ollama UI.
//  Provides a unified interface for browser automation using real Stagehand.
//

import Foundation
import Stagehand

// MARK: - Stagehand Integration

/// Main facade for Stagehand integration with Ollama UI
@MainActor
public final class StagehandIntegration {
    private var orchestrator: StagehandOrchestrator?
    private let automation: any BrowserAutomationProtocol
    private let modelName: String
    private let ollamaBaseURL: URL
    private var isInitialized: Bool = false

    /// LLM provider type
    public enum LLMProviderType {
        case ollama
        case openrouter
    }

    /// Configuration for Stagehand
    public struct Configuration {
        public var verbose: Bool = false
        public var cacheEnabled: Bool = true
        public var timeout: TimeInterval = 30.0
        public var providerType: LLMProviderType = .openrouter
        public var ollamaBaseURL: URL = URL(string: "http://127.0.0.1:11434")!
        public var openrouterBaseURL: URL = URL(string: "https://openrouter.ai/api/v1")!
        public var modelName: String = "mistralai/devstral-2512:free"
        public var openrouterAPIKey: String = ""

        public static var `default`: Configuration { Configuration() }
    }

    init(
        automation: any BrowserAutomationProtocol,
        modelName: String = "mistralai/devstral-2512:free",
        ollamaBaseURL: URL = URL(string: "http://127.0.0.1:11434")!,
        openrouterBaseURL: URL = URL(string: "https://openrouter.ai/api/v1")!,
        openrouterAPIKey: String = "",
        providerType: LLMProviderType = .openrouter
    ) {
        self.automation = automation
        self.modelName = modelName
        self.ollamaBaseURL = ollamaBaseURL
        self.providerType = providerType
        self.openrouterBaseURL = openrouterBaseURL
        self.openrouterAPIKey = openrouterAPIKey
    }

    private var providerType: LLMProviderType
    private var openrouterBaseURL: URL
    private var openrouterAPIKey: String

    /// Initialize the Stagehand integration
    public func initialize(configuration: Configuration = .default) async throws {
        guard !isInitialized else { return }

        // Ensure browser automation is connected
        try await automation.ensureConnected()

        // Create adapters
        let browserEngine = BrowserAutomationEngineAdapter(automation: automation)
        try await browserEngine.initialize()

        // Create LLM client and register provider based on configuration
        let llmClient: Stagehand.LLMClient
        let modelConfig: ModelConfiguration

        switch configuration.providerType {
        case .openrouter:
            // Validate API key
            guard !configuration.openrouterAPIKey.isEmpty else {
                throw StagehandError.invalidConfiguration("OpenRouter API key is required. Set it in configuration.openrouterAPIKey")
            }

            modelConfig = ModelConfiguration(
                provider: "openrouter",
                model: configuration.modelName,
                baseURL: configuration.openrouterBaseURL
            )

            llmClient = Stagehand.LLMClient(defaultConfiguration: modelConfig)

            let openRouterProvider = OpenRouterLLMProvider(
                baseURL: configuration.openrouterBaseURL,
                model: configuration.modelName,
                apiKey: configuration.openrouterAPIKey
            )
            await llmClient.registerProvider(openRouterProvider)

        case .ollama:
            modelConfig = ModelConfiguration(
                provider: "ollama",
                model: configuration.modelName,
                baseURL: configuration.ollamaBaseURL
            )

            llmClient = Stagehand.LLMClient(defaultConfiguration: modelConfig)

            let ollamaProvider = OllamaLLMProvider(
                baseURL: configuration.ollamaBaseURL,
                model: configuration.modelName
            )
            await llmClient.registerProvider(ollamaProvider)
        }

        // Create Stagehand orchestrator
        let config = StagehandConfig(
            modelConfiguration: modelConfig,
            cacheEnabled: configuration.cacheEnabled,
            verbose: configuration.verbose,
            timeout: configuration.timeout
        )

        orchestrator = try await StagehandOrchestrator(
            configuration: config,
            browserEngine: browserEngine,
            llmClient: llmClient
        )

        isInitialized = true

        #if DEBUG
        let providerName = configuration.providerType == .openrouter ? "OpenRouter" : "Ollama"
        print("[StagehandIntegration] Initialized with \(providerName) model: \(configuration.modelName)")
        #endif
    }

    // MARK: - Act Method

    /// Execute a browser action described in natural language
    public func act(_ instruction: String) async throws -> StagehandActResult {
        log("🎬 [StagehandIntegration.act] Starting", [
            "instruction": instruction,
            "model": modelName,
            "provider": providerType == .openrouter ? "OpenRouter" : "Ollama"
        ])

        let startTime = Date()

        do {
            try await ensureInitialized()
            log("  → Initialized", ["isInitialized": isInitialized])

            log("  → Calling orchestrator.act()...")
            let result = try await orchestrator!.act(instruction)

            let duration = Date().timeIntervalSince(startTime)
            let actionInfo = result.actions.first.map { [
                "method": $0.method ?? "nil",
                "selector": $0.selector,
                "arguments": $0.arguments?.joined(separator: ",") ?? "nil"
            ] } ?? [:]

            log("✅ [StagehandIntegration.act] Success", [
                "duration": String(format: "%.2fs", duration),
                "success": result.success,
                "message": result.message,
                "actions": actionInfo
            ])

            return StagehandActResult(
                success: result.success,
                message: result.message,
                action: instruction,
                toolUsed: result.actions.first?.method,
                selector: result.actions.first?.selector,
                retryCount: 0,
                fromCache: false
            )
        } catch {
            let duration = Date().timeIntervalSince(startTime)
            log("❌ [StagehandIntegration.act] Error", [
                "duration": String(format: "%.2fs", duration),
                "error": error.localizedDescription,
                "errorType": String(describing: type(of: error))
            ])
            throw error
        }
    }

    // MARK: - Extract Method

    /// Extract structured data from the current page
    public func extract<T: Codable>(
        _ instruction: String,
        schema: T.Type,
        schemaHint: String? = nil
    ) async throws -> StagehandExtractResult<T> {
        try await ensureInitialized()

        var extractOptions: ExtractOptions?
        if let schemaHint {
            extractOptions = ExtractOptions(schemaHint: schemaHint)
        }

        let result = try await orchestrator!.extract(
            instruction,
            schema: schema,
            options: extractOptions
        )

        return StagehandExtractResult(
            data: result.data,
            summary: nil,
            metadata: StagehandExtractMetadata(
                confidence: result.metadata.confidence ?? 0.0,
                source: try await orchestrator!.getCurrentURL(),
                timestamp: Date()
            )
        )
    }

    // MARK: - Observe Method

    /// Plan actions without executing them
    public func observe(_ instruction: String) async throws -> StagehandObserveResult {
        try await ensureInitialized()

        let result = try await orchestrator!.observe(instruction)

        return StagehandObserveResult(
            actions: result.actions.map { action in
                StagehandPlannedAction(
                    description: action.description,
                    tool: action.method,
                    parameters: action.arguments?.enumerated().reduce(into: [String: Any]()) { dict, pair in
                        dict["arg\(pair.offset)"] = pair.element
                    }
                )
            },
            reasoning: result.reasoning
        )
    }

    // MARK: - Agent Method

    /// Create an agent for multi-step tasks
    public func agent(configuration: AgentConfiguration? = nil) throws -> StagehandAgentExecutor {
        guard isInitialized, let orchestrator = orchestrator else {
            fatalError("StagehandIntegration must be initialized before creating agent")
        }

        let executor = orchestrator.agent(configuration: configuration)
        return StagehandAgentExecutor(executor: executor)
    }

    // MARK: - Navigation

    /// Navigate to a URL
    public func goto(_ urlString: String) async throws {
        try await ensureInitialized()
        try await orchestrator!.goto(urlString)
    }

    /// Get current URL
    public func getCurrentURL() async throws -> String {
        try await ensureInitialized()
        return try await orchestrator!.getCurrentURL()
    }

    /// Get current page title
    public func getPageTitle() async throws -> String {
        try await ensureInitialized()
        return try await orchestrator!.getPageTitle()
    }

    // MARK: - Page Structure

    /// Get page outline (headings, structure) without scrolling
    /// This is much faster than scrolling and provides immediate page structure
    public func getOutline() async throws -> PageOutline {
        try await ensureInitialized()
        return try await orchestrator!.getOutline()
    }

    // MARK: - Cache Management

    /// Clear all cache
    public func clearCache() async throws {
        guard isInitialized else { return }
        try await orchestrator!.clearCache()
    }

    /// Get cache statistics
    public func getCacheStats() async throws -> CacheStatistics? {
        guard isInitialized else { return nil }
        return try await orchestrator!.getCacheStats()
    }

    // MARK: - Cleanup

    /// Close and cleanup resources
    public func close() async throws {
        guard isInitialized else { return }
        try await orchestrator!.close()
        isInitialized = false
    }

    // MARK: - Private Helpers

    private func ensureInitialized() async throws {
        if !isInitialized {
            try await initialize()
        }
    }

    /// Detailed logging helper
    private func log(_ message: String, _ details: [String: Any] = [:]) {
        let timestamp = ISO8601DateFormatter().string(from: Date())
        var output = "[\(timestamp)] \(message)"
        if !details.isEmpty {
            let detailsStr = details.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
            output += " | \(detailsStr)"
        }
        print(output)
    }
}

// MARK: - Stagehand Agent Executor Wrapper

/// Wrapper around Stagehand's AgentExecutor
public struct StagehandAgentExecutor {
    let executor: AgentExecutor

    /// Execute a multi-step task
    public func execute(_ instruction: String, maxSteps: Int = 20) async throws -> StagehandAgentResult {
        let options = AgentExecuteOptions(instruction: instruction, maxSteps: maxSteps)
        let result = try await executor.execute(instruction, options: options)

        return StagehandAgentResult(
            success: result.success,
            message: result.message,
            completed: result.completed,
            steps: result.metadata?.steps ?? 0,
            duration: result.metadata?.duration ?? 0.0
        )
    }
}

// MARK: - Result Types (Ollama UI specific)

/// Result of a browser action execution
public struct StagehandActResult {
    public let success: Bool
    public let message: String
    public let action: String
    public let toolUsed: String?
    public let selector: String?
    public let retryCount: Int
    public let fromCache: Bool
}

/// Result of data extraction
public struct StagehandExtractResult<T: Codable> {
    public let data: T
    public let summary: String?
    public let metadata: StagehandExtractMetadata
}

/// Metadata for extraction results
public struct StagehandExtractMetadata {
    public let confidence: Double
    public let source: String
    public let timestamp: Date
}

/// Result of action planning
public struct StagehandObserveResult {
    public let actions: [StagehandPlannedAction]
    public let reasoning: String?
}

/// A planned action
public struct StagehandPlannedAction {
    public let description: String
    public let tool: String?
    public let parameters: [String: Any]?
}

/// Result of agent execution
public struct StagehandAgentResult {
    public let success: Bool
    public let message: String
    public let completed: Bool
    public let steps: Int
    public let duration: TimeInterval
}

// MARK: - Test Helper

/// Simple test function to verify Stagehand LLM integration
public struct StagehandTest {
    /// Test the LLM connection and response
    public static func testLLM() async throws {
        print("🧪 [StagehandTest] Testing LLM connection...")

        // Import Stagehand types
        let config = StagehandIntegration.Configuration(
            verbose: true,
            cacheEnabled: false,
            timeout: 30.0,
            providerType: .ollama,
            ollamaBaseURL: URL(string: "http://127.0.0.1:11434")!,
            openrouterBaseURL: URL(string: "https://openrouter.ai/api/v1")!,
            modelName: "gemma3:4b",
            openrouterAPIKey: ""
        )

        // Create a simple test LLM provider
        let provider = OllamaLLMProvider(
            baseURL: config.ollamaBaseURL,
            model: "gemma3:4b"
        )

        print("🧪 [StagehandTest] Calling LLM with simple test...")

        let response = try await provider.generateText(
            prompt: "Respond with just the word 'SUCCESS' if you receive this message.",
            systemPrompt: "You are a helpful assistant. Keep responses brief.",
            temperature: 0.1,
            maxTokens: 10
        )

        print("🧪 [StagehandTest] LLM Response: \(response.content)")
        print("🧪 [StagehandTest] Tokens used: \(response.usage?.totalTokens ?? 0)")

        if response.content.contains("SUCCESS") || response.content.contains("success") {
            print("✅ [StagehandTest] LLM integration working!")
        } else {
            print("⚠️ [StagehandTest] LLM responded but content unexpected: \(response.content)")
        }
    }
}
