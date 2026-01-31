//
//  Chat.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 9/8/25.
//

import Foundation

enum PromptMode: String, Codable {
    case chat
    case agent
}

enum PromptClassifier {
    // MARK: - Build/Create Patterns (Original)
    private static let agentArtifacts: [String] = [
        "web app", "website", "app ui", "dashboard", "prototype", "game",
        "api service", "terminal app", "cli tool", "automation", "script",
        "component", "landing page", "mobile app", "mac app", "swiftui view",
        "project structure", "architecture diagram"
    ]

    private static let buildVerbs: [String] = [
        "build", "create", "design", "develop", "implement", "launch",
        "ship", "generate", "scaffold", "code", "prototype"
    ]

    private static let executionHints: [String] = [
        "deliverable", "complete app", "full project", "set up", "spin up",
        "deploy", "host", "interactive", "responsive layout", "bundle",
        "assets folder", "objective", "workflow"
    ]

    // MARK: - Browsing Patterns
    private static let browsingVerbs: [String] = [
        "go to", "visit", "open", "navigate", "browse to", "browse", "search", "look up"
    ]

    private static let urlIndicators: [String] = [
        "http://", "https://", "www.", ".com", ".net", ".org", ".app", ".io"
    ]

    // MARK: - Research/Search Patterns (NEW - Manus-style agent triggers)
    private static let researchVerbs: [String] = [
        "find", "search for", "look for", "look up", "research", "investigate",
        "discover", "locate", "hunt for", "seek", "explore", "dig into",
        "gather information", "collect data", "get details", "fetch"
    ]

    private static let researchTargets: [String] = [
        "best price", "cheapest", "deals", "discounts", "offers", "sales",
        "prices", "pricing", "cost", "rates", "quotes",
        "reviews", "ratings", "recommendations", "options", "alternatives",
        "comparison", "versus", "vs", "compare",
        "information about", "info about", "details about", "data on",
        "documentation", "docs", "guide", "tutorial", "how to",
        "latest", "newest", "recent", "current", "updated",
        "news about", "updates on", "articles about"
    ]

    // MARK: - Shopping/E-commerce Patterns
    private static let shoppingPhrases: [String] = [
        "buy", "purchase", "order", "shop for", "shopping",
        "best price", "lowest price", "cheapest", "affordable",
        "where to buy", "where can i get", "where to get",
        "deals on", "sales on", "discounts on",
        "compare prices", "price comparison", "price check"
    ]

    // MARK: - Task-Oriented Phrases (Imply multi-step agent work)
    private static let taskPhrases: [String] = [
        "i need to find", "help me find", "can you find",
        "i want to", "i need to", "help me",
        "figure out", "work out", "sort out",
        "plan", "organize", "schedule", "book", "reserve",
        "analyze", "evaluate", "assess", "review",
        "summarize", "compile", "aggregate", "collect"
    ]

    // MARK: - Data Extraction Patterns
    private static let dataExtractionPhrases: [String] = [
        "extract", "scrape", "pull data", "get data from",
        "download", "export", "save from",
        "copy from", "grab from", "fetch from"
    ]

    static func classify(_ text: String) -> PromptMode {
        return heuristicClassify(text)
    }

    static func heuristicClassify(_ text: String) -> PromptMode {
        let normalized = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard !normalized.isEmpty else { return .chat }

        // MARK: - Original Build/Create Detection
        let artifactHit = agentArtifacts.contains(where: { normalized.contains($0) })
        let verbHit = buildVerbs.contains(where: { normalized.contains($0) })
        let executionHit = executionHints.contains(where: { normalized.contains($0) })

        if artifactHit && (verbHit || executionHit) {
            return .agent
        }

        if normalized.contains("web app") || normalized.contains("webapp") {
            return .agent
        }

        if normalized.contains("need a ui") || normalized.contains("need ui") {
            return .agent
        }

        // MARK: - URL + Browsing Detection
        let mentionsUrl = containsURL(normalized)
        let mentionsBrowsing = browsingVerbs.contains(where: { normalized.contains($0) }) ||
            normalized.contains("url") ||
            normalized.contains("website") ||
            normalized.contains("webpage") ||
            normalized.contains("browser")

        if mentionsUrl && mentionsBrowsing {
            return .agent
        }

        // MARK: - Explicit Agent Mode Request
        if normalized.contains("agent mode") || normalized.contains("use the agent") {
            return .agent
        }

        // MARK: - NEW: Research/Search Query Detection (Manus-style)
        // Queries like "find best price on rubber mats" should trigger agent mode
        let hasResearchVerb = researchVerbs.contains(where: { normalized.contains($0) })
        let hasResearchTarget = researchTargets.contains(where: { normalized.contains($0) })

        // Research verb + target = agent mode (e.g., "find best price", "search for deals")
        if hasResearchVerb && hasResearchTarget {
            return .agent
        }

        // MARK: - NEW: Shopping/E-commerce Detection
        // Direct shopping intent triggers agent mode
        let hasShoppingPhrase = shoppingPhrases.contains(where: { normalized.contains($0) })
        if hasShoppingPhrase {
            return .agent
        }

        // MARK: - NEW: Task-Oriented Phrase Detection
        // Phrases like "I need to find", "help me", "can you find" indicate agent work
        let hasTaskPhrase = taskPhrases.contains(where: { normalized.contains($0) })
        // Task phrase + any research verb = agent mode
        if hasTaskPhrase && hasResearchVerb {
            return .agent
        }

        // MARK: - NEW: Data Extraction Detection
        // Data extraction always requires agent mode (scraping, downloading, etc.)
        let hasDataExtraction = dataExtractionPhrases.contains(where: { normalized.contains($0) })
        if hasDataExtraction {
            return .agent
        }

        // MARK: - NEW: Standalone Research Verb with Object
        // "find X", "search for X", "look up X" where X is a noun (not just a verb)
        // Check if research verb is followed by meaningful content
        if hasResearchVerb && normalized.count > 15 {
            // If the query has a research verb and is substantial, likely needs agent
            // This catches queries like "find the best rubber mats" without explicit target keywords
            for verb in researchVerbs {
                if normalized.contains(verb) {
                    let afterVerb = normalized.components(separatedBy: verb).last ?? ""
                    // If there's meaningful content after the verb (not just "it" or similar)
                    if afterVerb.trimmingCharacters(in: .whitespaces).count > 5 {
                        return .agent
                    }
                }
            }
        }

        return .chat
    }

    private static func containsURL(_ text: String) -> Bool {
        if urlIndicators.contains(where: { text.contains($0) }) {
            return true
        }

        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let matches = detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
            return !matches.isEmpty
        }

        return false
    }
}

struct Chat: Identifiable, Codable {
    let id: UUID
    var title: String
    var model: String
    var systemPrompt: String
    var messages: [Message]
    var settings: ChatSettings
    var createdAt: Date
    var updatedAt: Date
    var isPinned: Bool
    var tags: [String]
    var projectId: UUID?
    var memoryEnabled: Bool
    var isHistoryComplete: Bool

    // Agent mode properties
    var isAgentMode: Bool
    var agentTasks: [AgentTask]
    var containerId: String?

    // Context reset flag - when true, buildMessages will clear history
    var resetContext: Bool

    init(
        id: UUID = UUID(),
        title: String = "New Chat",
        model: String = "",
        systemPrompt: String = "",
        messages: [Message] = [],
        settings: ChatSettings = ChatSettings(),
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isPinned: Bool = false,
        tags: [String] = [],
        projectId: UUID? = nil,
        memoryEnabled: Bool = true,
        isHistoryComplete: Bool = true,
        isAgentMode: Bool = true,
        agentTasks: [AgentTask] = [],
        containerId: String? = nil,
        resetContext: Bool = false
    ) {
        self.id = id
        self.title = title
        self.model = model
        self.systemPrompt = systemPrompt
        self.messages = messages
        self.settings = settings
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isPinned = isPinned
        self.tags = tags
        self.projectId = projectId
        self.memoryEnabled = memoryEnabled
        self.isHistoryComplete = isHistoryComplete
        self.isAgentMode = isAgentMode
        self.agentTasks = agentTasks
        self.containerId = containerId
        self.resetContext = resetContext
    }
}

struct Message: Identifiable, Codable {
    let id: UUID
    let role: MessageRole
    var content: String
    var thinking: String?  // Store thinking content separately
    let timestamp: Date
    var tokensIn: Int?
    var tokensOut: Int?
    var latencyMs: Int?
    var isStreaming: Bool
    var parentId: UUID?
    var images: [Data]? // Store image data for vision models
    var toolCalls: [ToolCallRecord]? // Store tool calls and results for agent mode
    var promptMode: PromptMode?

    init(
        id: UUID = UUID(),
        role: MessageRole,
        content: String,
        thinking: String? = nil,
        timestamp: Date = Date(),
        tokensIn: Int? = nil,
        tokensOut: Int? = nil,
        latencyMs: Int? = nil,
        isStreaming: Bool = false,
        parentId: UUID? = nil,
        images: [Data]? = nil,
        toolCalls: [ToolCallRecord]? = nil,
        promptMode: PromptMode? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.thinking = thinking
        self.timestamp = timestamp
        self.tokensIn = tokensIn
        self.tokensOut = tokensOut
        self.latencyMs = latencyMs
        self.isStreaming = isStreaming
        self.parentId = parentId
        self.images = images
        self.toolCalls = toolCalls
        self.promptMode = promptMode
    }
}

enum MessageRole: String, Codable {
    case system
    case user
    case assistant
}

struct ChatSettings: Codable {
    var temperature: Double
    var topP: Double
    var topK: Int
    var repeatPenalty: Double
    var seed: Int?
    var maxTokens: Int
    var numCtx: Int
    
    init(
        temperature: Double = 0.7,
        topP: Double = 0.95,
        topK: Int = 40,
        repeatPenalty: Double = 1.1,
        seed: Int? = nil,
        maxTokens: Int = 2048,
        numCtx: Int = 8192
    ) {
        self.temperature = temperature
        self.topP = topP
        self.topK = topK
        self.repeatPenalty = repeatPenalty
        self.seed = seed
        self.maxTokens = maxTokens
        self.numCtx = numCtx
    }
}
