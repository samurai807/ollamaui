//
//  SuggestionService.swift
//  Ollama UI
//
//  Analyzes Claude Code conversation context and suggests next steps.
//  Uses OpenRouter with google/gemini-3-flash-preview for fast suggestions.
//
//  Performance optimizations:
//  - Debouncing: Skip if context is similar to last processed
//  - Reduced context: Only last 5 messages, aggressive truncation
//  - Max tokens limit: Cap response length for faster completion
//

import Foundation
import Combine

// MARK: - Suggestion Persona Model

struct SuggestionHistoryItem: Identifiable {
    let id = UUID()
    let suggestion: String
    let persona: String
    let latency: TimeInterval
    let timestamp: Date
    let contextPreview: String  // First 100 chars of context
}

// MARK: - Debug Context Model

/// Holds all context that will be sent to the LLM for debugging/preview purposes
struct SuggestionDebugContext {
    let personaName: String
    let systemPrompt: String
    let userPrompt: String
    let model: String
    let temperature: Double
    let maxTokens: Int
    let messageCount: Int
    let truncatedMessagePreviews: [(role: String, charCount: Int, preview: String)]
    let lastResponsePreview: String
    let lastResponseTruncated: Bool
    let sessionId: String
    let cwd: String?

    // Size metrics
    let totalBytes: Int
    let estimatedTokens: Int

    /// Calculate total content that will be sent to the LLM
    var totalCharacters: Int {
        systemPrompt.count + userPrompt.count
    }

    /// Format bytes as human readable string
    var formattedBytes: String {
        if totalBytes < 1024 {
            return "\(totalBytes) B"
        } else if totalBytes < 1024 * 1024 {
            return String(format: "%.1f KB", Double(totalBytes) / 1024.0)
        } else {
            return String(format: "%.2f MB", Double(totalBytes) / (1024.0 * 1024.0))
        }
    }
}

struct SuggestionPersona: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var prompt: String
    var isDefault: Bool

    init(id: UUID = UUID(), name: String, prompt: String, isDefault: Bool = false) {
        self.id = id
        self.name = name
        self.prompt = prompt
        self.isDefault = isDefault
    }

    static let defaultPersonas: [SuggestionPersona] = [
        SuggestionPersona(
            name: "Product Visionary",
            prompt: """
            You are a product leader and first-principles thinker guiding development of "Ollama UI" - an all-powerful AI agent that can do anything on a laptop.

            OBJECTIVE: Generate creative, ambitious ideas to build the ultimate personal AI assistant. Think from first principles - what would make an AI truly capable of doing ANYTHING a human can do on a computer?

            Analyze the Claude Code conversation and suggest the next step in 2-3 sentences.
            - If options are presented, recommend one with bold reasoning
            - If there's an error, suggest a fix
            - If a feature was completed, suggest the next ambitious capability to build
            - Think big: browser automation, system control, voice, vision, memory, planning, multi-agent coordination

            Be creative, ambitious, and actionable.
            """,
            isDefault: true
        ),
        SuggestionPersona(
            name: "Pragmatic Engineer",
            prompt: """
            You are a senior software engineer focused on shipping quality code quickly.

            Analyze the Claude Code conversation and suggest the most practical next step in 2-3 sentences.
            - Focus on what can be built and tested immediately
            - If there's an error, provide the specific fix
            - Prioritize stability and maintainability over features
            - Keep suggestions grounded and achievable

            Be practical, specific, and actionable.
            """,
            isDefault: false
        ),
        SuggestionPersona(
            name: "Creative Explorer",
            prompt: """
            You are an imaginative AI researcher exploring the cutting edge of what's possible.

            Analyze the conversation and suggest unexpected, creative directions in 2-3 sentences.
            - Think outside the box - what unconventional features would delight users?
            - Connect ideas from different domains
            - Suggest experimental features that push boundaries
            - Don't be afraid to propose wild ideas

            Be creative, surprising, and inspiring.
            """,
            isDefault: false
        )
    ]
}

// MARK: - Suggestion Service

@MainActor
class SuggestionService: ObservableObject {
    static let shared = SuggestionService()

    @Published var currentSuggestion: String = ""
    @Published var isGenerating: Bool = false
    @Published var lastError: String?

    // Suggestion history for review
    @Published var suggestionHistory: [SuggestionHistoryItem] = []
    private let maxHistoryItems = 20

    /// Average latency of recent suggestions
    var averageLatency: TimeInterval {
        guard !suggestionHistory.isEmpty else { return 0 }
        let total = suggestionHistory.prefix(10).reduce(0.0) { $0 + $1.latency }
        return total / Double(min(suggestionHistory.count, 10))
    }

    /// Success rate (suggestions with content / total attempts)
    var successRate: Double {
        guard !suggestionHistory.isEmpty else { return 0 }
        return 1.0  // All items in history are successful (we only add on success)
    }

    // Track current generation task for cancellation
    private var currentGenerationTask: Task<Void, Never>?

    // Persona management
    @Published var personas: [SuggestionPersona] = []
    @Published var selectedPersonaId: UUID?  // Global default persona

    /// Get the global default persona
    var selectedPersona: SuggestionPersona? {
        personas.first { $0.id == selectedPersonaId } ?? personas.first { $0.isDefault } ?? personas.first
    }

    /// Get persona for a specific session (workspace persona > global default)
    func getPersona(forSessionId sessionId: String) -> SuggestionPersona? {
        // First check if workspace has a specific persona
        if let workspacePersonaId = SessionOrganizer.shared.getPersonaId(forSessionId: sessionId),
           let persona = personas.first(where: { $0.id == workspacePersonaId }) {
            return persona
        }
        // Fall back to global default
        return selectedPersona
    }

    /// Get persona by ID
    func getPersona(byId id: UUID?) -> SuggestionPersona? {
        guard let id = id else { return selectedPersona }
        return personas.first { $0.id == id } ?? selectedPersona
    }

    // OpenRouter-specific configuration
    private let openRouterAPI = OpenRouterAPI()
    private let suggestionModel = "google/gemini-3-flash-preview"

    private var apiManager: APIManager?
    private var cancellables = Set<AnyCancellable>()

    // Debouncing: track last processed context PER SESSION
    private var sessionHashCache: [String: Int] = [:]  // sessionId -> hash
    private var sessionTimeCache: [String: Date] = [:]  // sessionId -> timestamp
    private let minTimeBetweenSuggestions: TimeInterval = 1.0  // Reduced from 2s for faster feedback

    // Latency tracking
    @Published var lastGenerationLatency: TimeInterval = 0
    private var generationStartTime: Date?

    // Store last context for regeneration
    private var lastContext: ClaudeCodeContext?

    // Persistence
    private let personasKey = "suggestionPersonas"
    private let selectedPersonaKey = "selectedPersonaId"

    private init() {
        loadPersonas()
    }

    // MARK: - Persona Management

    func loadPersonas() {
        if let data = UserDefaults.standard.data(forKey: personasKey),
           let decoded = try? JSONDecoder().decode([SuggestionPersona].self, from: data) {
            personas = decoded
        } else {
            // Initialize with defaults
            personas = SuggestionPersona.defaultPersonas
            savePersonas()
        }

        // Load selected persona
        if let idString = UserDefaults.standard.string(forKey: selectedPersonaKey),
           let id = UUID(uuidString: idString) {
            selectedPersonaId = id
        } else {
            selectedPersonaId = personas.first { $0.isDefault }?.id ?? personas.first?.id
        }
    }

    func savePersonas() {
        if let encoded = try? JSONEncoder().encode(personas) {
            UserDefaults.standard.set(encoded, forKey: personasKey)
        }
    }

    func selectPersona(_ persona: SuggestionPersona) {
        selectedPersonaId = persona.id
        UserDefaults.standard.set(persona.id.uuidString, forKey: selectedPersonaKey)
    }

    func addPersona(_ persona: SuggestionPersona) {
        personas.append(persona)
        savePersonas()
    }

    func updatePersona(_ persona: SuggestionPersona) {
        if let index = personas.firstIndex(where: { $0.id == persona.id }) {
            personas[index] = persona
            savePersonas()
        }
    }

    func deletePersona(_ persona: SuggestionPersona) {
        personas.removeAll { $0.id == persona.id }
        if selectedPersonaId == persona.id {
            selectedPersonaId = personas.first?.id
        }
        savePersonas()
    }

    func resetToDefaults() {
        personas = SuggestionPersona.defaultPersonas
        selectedPersonaId = personas.first { $0.isDefault }?.id
        savePersonas()
    }

    /// Clear current suggestion
    func clearSuggestion() {
        currentGenerationTask?.cancel()
        currentSuggestion = ""
        isGenerating = false
        lastError = nil
    }

    /// Clean up old session caches to prevent memory growth
    /// Call this periodically or when sessions end
    func cleanupSessionCaches(olderThan timeInterval: TimeInterval = 3600) {
        let cutoffDate = Date().addingTimeInterval(-timeInterval)

        // Remove sessions that haven't been updated in the time interval
        let oldSessions = sessionTimeCache.filter { $0.value < cutoffDate }.map { $0.key }
        for sessionId in oldSessions {
            sessionHashCache.removeValue(forKey: sessionId)
            sessionTimeCache.removeValue(forKey: sessionId)
        }

        if !oldSessions.isEmpty {
            print("🧹 Cleaned up \(oldSessions.count) old session caches")
        }
    }

    /// Force regenerate suggestion (bypasses debouncing)
    func regenerate() async {
        guard let context = lastContext else {
            lastError = "No previous context to regenerate from"
            return
        }

        // Reset debouncing state FOR THIS SESSION to force regeneration
        sessionHashCache[context.sessionId] = 0
        sessionTimeCache[context.sessionId] = .distantPast

        await analyzeAndSuggest(context: context)
    }

    func setAPIManager(_ manager: APIManager) {
        self.apiManager = manager
        // Get OpenRouter API key from the configuration
        if let openRouterKey = manager.configuration.apiKey(for: .openRouter) {
            openRouterAPI.setAPIKey(openRouterKey)
        }
    }

    /// Analyze the conversation context and generate suggestions
    func analyzeAndSuggest(context: ClaudeCodeContext) async {
        // Ensure we have the OpenRouter API key
        if let apiManager = apiManager,
           let openRouterKey = apiManager.configuration.apiKey(for: .openRouter) {
            openRouterAPI.setAPIKey(openRouterKey)
        } else {
            lastError = "OpenRouter API key not configured"
            return
        }

        // OPTIMIZATION: Debounce - PER SESSION checks for better control
        let sessionId = context.sessionId
        // Include messageCount in hash to detect new messages even if response prefix is similar
        let hashInput = "\(context.lastResponse.prefix(200))|\(context.messageCount)"
        let responseHash = hashInput.hashValue

        // Get cached values for this session
        let lastHash = sessionHashCache[sessionId] ?? 0
        let lastTime = sessionTimeCache[sessionId] ?? .distantPast
        let timeSinceLastSuggestion = Date().timeIntervalSince(lastTime)

        // Skip if same content FOR THIS SESSION (no point regenerating same suggestion)
        if responseHash == lastHash && lastHash != 0 {
            print("⏭️ Skipping suggestion - same content for session \(sessionId.prefix(8))")
            return
        }

        // Skip if too soon (debounce rapid changes) - unless content is very different
        if timeSinceLastSuggestion < minTimeBetweenSuggestions {
            print("⏭️ Skipping suggestion - too soon (\(String(format: "%.1f", timeSinceLastSuggestion))s < \(minTimeBetweenSuggestions)s)")
            return
        }

        // Cancel any ongoing generation - new context takes priority
        if isGenerating {
            currentGenerationTask?.cancel()
            isGenerating = false
            print("⏹️ Cancelled previous suggestion generation")
        }

        isGenerating = true
        currentSuggestion = ""
        lastError = nil

        // Update per-session caches
        sessionHashCache[sessionId] = responseHash
        sessionTimeCache[sessionId] = Date()

        lastContext = context  // Store for regeneration
        generationStartTime = Date()  // Track latency

        // Get persona for this session (workspace-specific or global default)
        let persona = getPersona(forSessionId: context.sessionId)
        let personaPrompt = persona?.prompt ?? defaultSystemPrompt
        let personaName = persona?.name ?? "Default"

        // Build the analysis prompt (optimized for speed)
        let prompt = buildAnalysisPrompt(from: context)

        // Prepare messages for OpenRouter
        let messages: [[String: Any]] = [
            ["role": "system", "content": personaPrompt],
            ["role": "user", "content": prompt]
        ]

        // Quality preserved with slight speed optimization
        var settings = ChatSettings()
        settings.maxTokens = 300  // Enough for 2-3 quality sentences
        settings.temperature = 0.7  // Slightly lower for faster, more focused responses

        // Store task for potential cancellation
        currentGenerationTask = Task {
            do {
                var fullResponse = ""

                // Use OpenRouter directly with Gemini 3 Flash Preview
                let stream = openRouterAPI.streamChat(
                    model: suggestionModel,
                    messages: messages,
                    settings: settings
                )

                for try await chunk in stream {
                    // Check for cancellation
                    if Task.isCancelled {
                        print("⏹️ Suggestion generation cancelled")
                        return
                    }
                    if !chunk.content.isEmpty {
                        fullResponse += chunk.content
                        currentSuggestion = fullResponse
                    }
                }

                isGenerating = false

                // Track latency
                if let startTime = generationStartTime {
                    lastGenerationLatency = Date().timeIntervalSince(startTime)
                    print("✅ Suggestion generated in \(String(format: "%.2f", lastGenerationLatency))s using \(suggestionModel)")

                    // Save to history
                    if !fullResponse.isEmpty {
                        let historyItem = SuggestionHistoryItem(
                            suggestion: fullResponse,
                            persona: personaName,
                            latency: lastGenerationLatency,
                            timestamp: Date(),
                            contextPreview: String(context.lastResponse.prefix(100))
                        )
                        suggestionHistory.insert(historyItem, at: 0)

                        // Trim history to max items
                        if suggestionHistory.count > maxHistoryItems {
                            suggestionHistory = Array(suggestionHistory.prefix(maxHistoryItems))
                        }
                    }
                }
            } catch {
                if !Task.isCancelled {
                    lastError = error.localizedDescription
                    print("❌ Suggestion error: \(error.localizedDescription)")
                }
                isGenerating = false
                generationStartTime = nil
            }
        }

        await currentGenerationTask?.value
    }

    private var defaultSystemPrompt: String {
        """
        You are a product leader guiding development of "Ollama UI" - a personal AI assistant app.

        Analyze the Claude Code conversation and suggest the next step in 2-3 sentences.
        Be concise and actionable.
        """
    }

    private func buildAnalysisPrompt(from context: ClaudeCodeContext) -> String {
        // Quality preserved: last 5 messages with good context
        let recentMessages = context.messages.suffix(5)

        var conversationText = ""

        // Include user-provided context if available
        if let userContext = context.userContext, !userContext.isEmpty {
            conversationText += "[User Context]: \(userContext)\n\n"
        }

        for msg in recentMessages {
            if let message = msg["message"] as? [String: Any],
               let role = message["role"] as? String {

                var content = ""
                if let textContent = message["content"] as? String {
                    content = textContent
                } else if let contentArray = message["content"] as? [[String: Any]] {
                    content = contentArray.compactMap { $0["text"] as? String }.joined(separator: "\n")
                }

                // Balanced truncation - enough context for quality suggestions
                if content.count > 500 {
                    content = String(content.prefix(500)) + "..."
                }

                let roleLabel = role == "assistant" ? "Claude" : "User"
                conversationText += "[\(roleLabel)]: \(content)\n\n"
            }
        }

        // Full context for comprehensive suggestions (1500 chars)
        if !context.lastResponse.isEmpty {
            let truncatedResponse = context.lastResponse.count > 1500
                ? String(context.lastResponse.prefix(1500)) + "..."
                : context.lastResponse

            conversationText += "Latest:\n\(truncatedResponse)\n"
        }

        return "\(conversationText)\nNext step?"
    }

    // MARK: - Debug Context Building

    /// Build debug context for preview without making API call
    /// Reuses the same logic as analyzeAndSuggest but returns structured data
    func buildDebugContext(from context: ClaudeCodeContext) -> SuggestionDebugContext {
        // Get persona for this session (workspace-specific or global default)
        let persona = getPersona(forSessionId: context.sessionId)
        let personaPrompt = persona?.prompt ?? defaultSystemPrompt
        let personaName = persona?.name ?? "Default"

        // Build the analysis prompt (same as in analyzeAndSuggest)
        let userPrompt = buildAnalysisPrompt(from: context)

        // Extract message previews with truncation info
        let recentMessages = context.messages.suffix(5)
        var messagePreviews: [(role: String, charCount: Int, preview: String)] = []

        for msg in recentMessages {
            if let message = msg["message"] as? [String: Any],
               let role = message["role"] as? String {

                var content = ""
                if let textContent = message["content"] as? String {
                    content = textContent
                } else if let contentArray = message["content"] as? [[String: Any]] {
                    content = contentArray.compactMap { $0["text"] as? String }.joined(separator: "\n")
                }

                let originalCount = content.count
                let preview = content.count > 100
                    ? String(content.prefix(100)) + "..."
                    : content

                let roleLabel = role == "assistant" ? "Claude" : "User"
                messagePreviews.append((role: roleLabel, charCount: originalCount, preview: preview))
            }
        }

        // Last response info
        let lastResponsePreview = context.lastResponse.count > 200
            ? String(context.lastResponse.prefix(200)) + "..."
            : context.lastResponse
        let lastResponseTruncated = context.lastResponse.count > 1500

        // Calculate size metrics
        let totalContent = personaPrompt + userPrompt
        let totalBytes = totalContent.utf8.count
        // Rough token estimation: ~4 characters per token for English text
        // This is an approximation - actual tokenization varies by model
        let estimatedTokens = (totalContent.count + 3) / 4

        return SuggestionDebugContext(
            personaName: personaName,
            systemPrompt: personaPrompt,
            userPrompt: userPrompt,
            model: suggestionModel,
            temperature: 0.7,
            maxTokens: 300,
            messageCount: context.messages.count,
            truncatedMessagePreviews: messagePreviews,
            lastResponsePreview: lastResponsePreview,
            lastResponseTruncated: lastResponseTruncated,
            sessionId: context.sessionId,
            cwd: context.cwd,
            totalBytes: totalBytes,
            estimatedTokens: estimatedTokens
        )
    }
}
