//
//  PromptClassificationService.swift
//  Ollama UI
//
//  Classifies prompts using a lightweight local model before falling
//  back to heuristic matching.
//

import Foundation

/// Task complexity levels for smart model routing
/// Simple tasks use fast models (gemma3:1b), complex tasks use full models
enum TaskComplexity: String {
    case simple    // URL navigation, clicks, scrolls - use gemma3:1b
    case medium    // Multi-step tasks - use gemma3:1b or user model
    case complex   // Code generation, analysis - use user-selected model
}

actor PromptClassificationService {
    private let ollamaAPI = OllamaAPI()
    private let classifierModelName = "gemma3:1b"
    private var hasPermanentFailure = false

    // MARK: - Task Complexity Classification (for smart model routing)

    /// Classifies prompt complexity using fast heuristic matching (0ms overhead)
    /// Used to route simple commands to fast models for 75-87% latency reduction
    func classifyComplexity(_ prompt: String) -> TaskComplexity {
        let lowercased = prompt.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lowercased.isEmpty else { return .medium }

        // Simple: URL navigation, clicks, basic commands
        let simplePatterns = [
            "go to", "open", "navigate to", "visit",
            "click", "tap", "press",
            "scroll", "scroll down", "scroll up",
            "type", "enter", "input",
            "read file", "show file", "cat",
            "list", "ls", "tree", "dir",
            "view", "look at", "show me"
        ]

        for pattern in simplePatterns {
            if lowercased.hasPrefix(pattern) {
                return .simple
            }
        }

        // URL detection - simple navigation
        if lowercased.contains("http://") || lowercased.contains("https://") ||
           lowercased.contains(".com") || lowercased.contains(".org") ||
           lowercased.contains(".io") || lowercased.contains(".dev") {
            return .simple
        }

        // Complex: Reasoning, code generation, analysis
        let complexPatterns = [
            "analyze", "explain", "why", "how does",
            "fix", "debug", "troubleshoot",
            "improve", "optimize", "refactor",
            "write", "create", "implement", "build",
            "generate", "code", "function", "class",
            "compare", "review", "evaluate"
        ]

        for pattern in complexPatterns {
            if lowercased.contains(pattern) {
                return .complex
            }
        }

        // Multi-step detection
        if lowercased.contains(" then ") || lowercased.contains(" and then ") ||
           lowercased.contains(" after that ") || lowercased.contains(" also ") {
            return .medium
        }

        // Default to medium for unknown patterns
        return .medium
    }

    // MARK: - Agent/Chat Classification (existing)

    func classify(prompt: String) async -> PromptMode {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .chat }

        // Fast-path obvious agent prompts so "go to example.com" flips agent mode instantly.
        let heuristicResult = PromptClassifier.heuristicClassify(trimmed)
        if heuristicResult == .agent {
            return .agent
        }

        if hasPermanentFailure {
            return heuristicResult
        }

        do {
            let settings = ChatSettings(
                temperature: 0.1,
                topP: 0.8,
                topK: 40,
                repeatPenalty: 1.0,
                seed: 42,
                maxTokens: 8,
                numCtx: 512
            )

            let promptTemplate = """
            You are a prompt classifier. Read the user prompt below and respond with a single word: either "agent" or "chat".

            Respond with "agent" if the user expects:
            - Web browsing, searching, or visiting websites
            - Research tasks (finding prices, comparing products, gathering information)
            - Shopping/e-commerce tasks (finding deals, best prices, where to buy)
            - File operations (creating, editing, reading files)
            - Tool usage or automation
            - Data extraction or scraping
            - Any task requiring multiple steps or real-world information

            Respond with "chat" for:
            - Simple Q&A or conversational responses
            - Explanations or opinions
            - General knowledge questions (without needing to search)

            User prompt:
            \(trimmed)
            """

            let response = try await ollamaAPI.generateCompletion(
                model: classifierModelName,
                prompt: promptTemplate,
                settings: settings
            )

            let normalized = response
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()

            if normalized.contains("agent") {
                return .agent
            } else if normalized.contains("chat") {
                return .chat
            }
        } catch let error as OllamaAPI.APIError {
            if case .modelNotFound = error {
                hasPermanentFailure = true
            } else if case .serverOffline = error {
                // Leave hasPermanentFailure as false so we retry when server is back.
            }
            #if DEBUG
            print("[PromptClassificationService] Ollama error: \(error.localizedDescription)")
            #endif
        } catch {
            #if DEBUG
            print("[PromptClassificationService] Failed to classify prompt via LLM: \(error)")
            #endif
        }

        return heuristicResult
    }
}
