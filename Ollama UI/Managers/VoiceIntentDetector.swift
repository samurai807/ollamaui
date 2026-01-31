//
//  VoiceIntentDetector.swift
//  Ollama UI
//
//  Detects browser-related intent from voice transcription
//

import Foundation

/// Result of voice intent detection
enum VoiceIntent: Equatable {
    case browserAction(BrowserActionType)
    case generalQuery

    static func == (lhs: VoiceIntent, rhs: VoiceIntent) -> Bool {
        switch (lhs, rhs) {
        case (.generalQuery, .generalQuery):
            return true
        case let (.browserAction(lhsType), .browserAction(rhsType)):
            return lhsType == rhsType
        default:
            return false
        }
    }
}

/// Types of browser actions detected from voice
enum BrowserActionType: Equatable {
    case click(target: String?)       // "click on", "tap", "press", "select"
    case scroll(direction: String?)   // "scroll up/down"
    case navigate(url: String?)       // "go to", "open", "visit"
    case back                         // "go back"
    case forward                      // "go forward"
    case refresh                      // "refresh", "reload"
    case input(text: String?)         // "type", "enter", "search for"

    static func == (lhs: BrowserActionType, rhs: BrowserActionType) -> Bool {
        switch (lhs, rhs) {
        case let (.click(lhs), .click(rhs)):
            return lhs == rhs
        case let (.scroll(lhs), .scroll(rhs)):
            return lhs == rhs
        case let (.navigate(lhs), .navigate(rhs)):
            return lhs == rhs
        case (.back, .back), (.forward, .forward), (.refresh, .refresh):
            return true
        case let (.input(lhs), .input(rhs)):
            return lhs == rhs
        default:
            return false
        }
    }
}

/// Detects browser-related intent from voice transcription
final class VoiceIntentDetector {

    // MARK: - Keyword Sets

    /// Keywords that strongly indicate browser interaction intent
    private let clickKeywords: Set<String> = [
        "click", "tap", "press", "select", "choose", "hit"
    ]

    private let scrollKeywords: Set<String> = [
        "scroll", "swipe"
    ]

    private let navigationKeywords: Set<String> = [
        "go to", "navigate to", "open", "visit", "load", "browse to"
    ]

    private let backKeywords: Set<String> = [
        "go back", "back", "previous page", "previous"
    ]

    private let forwardKeywords: Set<String> = [
        "go forward", "forward", "next page"
    ]

    private let refreshKeywords: Set<String> = [
        "refresh", "reload", "refresh the page", "reload the page"
    ]

    private let inputKeywords: Set<String> = [
        "type", "enter", "search for", "input", "write", "fill in"
    ]

    /// Keywords that reference browser elements (secondary indicators)
    private let elementKeywords: Set<String> = [
        "link", "button", "element", "tab", "menu", "dropdown",
        "field", "box", "form", "image", "icon", "item",
        "option", "checkbox", "radio"
    ]

    // MARK: - Public Methods

    /// Detect browser-related intent from voice command
    func detectIntent(from transcript: String) -> VoiceIntent {
        let lowercased = transcript.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

        print("[VoiceIntentDetector] Analyzing: '\(lowercased)'")

        // Check for specific action patterns in order of priority

        // 1. Navigation: back/forward (check before general navigation)
        if matchesAnyPhrase(in: lowercased, phrases: backKeywords) {
            print("[VoiceIntentDetector] -> back")
            return .browserAction(.back)
        }

        if matchesAnyPhrase(in: lowercased, phrases: forwardKeywords) {
            print("[VoiceIntentDetector] -> forward")
            return .browserAction(.forward)
        }

        // 2. Refresh
        if matchesAnyPhrase(in: lowercased, phrases: refreshKeywords) {
            print("[VoiceIntentDetector] -> refresh")
            return .browserAction(.refresh)
        }

        // 3. Click actions
        if let clickTarget = detectClickIntent(in: lowercased) {
            print("[VoiceIntentDetector] -> click (target: '\(clickTarget)')")
            return .browserAction(.click(target: clickTarget))
        }

        // 4. Scroll actions
        if let scrollDirection = detectScrollIntent(in: lowercased) {
            print("[VoiceIntentDetector] -> scroll (direction: '\(scrollDirection)')")
            return .browserAction(.scroll(direction: scrollDirection))
        }

        // 5. Navigation to URL
        if let url = detectNavigationIntent(in: lowercased) {
            print("[VoiceIntentDetector] -> navigate (url: '\(url)')")
            return .browserAction(.navigate(url: url))
        }

        // 6. Text input
        if let inputText = detectInputIntent(in: lowercased) {
            print("[VoiceIntentDetector] -> input (text: '\(inputText)')")
            return .browserAction(.input(text: inputText))
        }

        // 7. Check for element references without explicit action
        // If user mentions "link", "button", etc., they likely want to interact with browser
        if containsElementReference(lowercased) && containsInteractionHint(lowercased) {
            // Extract potential target
            let target = extractTarget(from: lowercased)
            print("[VoiceIntentDetector] -> element click (target: '\(target ?? "nil")')")
            return .browserAction(.click(target: target))
        }

        // No browser intent detected
        print("[VoiceIntentDetector] -> generalQuery")
        return .generalQuery
    }

    /// Check if transcript contains browser-related keywords
    func hasBrowserIntent(_ transcript: String) -> Bool {
        let intent = detectIntent(from: transcript)
        if case .browserAction = intent {
            return true
        }
        return false
    }

    // MARK: - Private Detection Methods

    private func detectClickIntent(in text: String) -> String? {
        for keyword in clickKeywords {
            if text.contains(keyword) {
                // Extract what comes after the click keyword
                return extractTarget(after: keyword, in: text)
            }
        }
        return nil
    }

    private func detectScrollIntent(in text: String) -> String? {
        for keyword in scrollKeywords {
            if text.contains(keyword) {
                if text.contains("up") || text.contains("top") {
                    return "up"
                } else if text.contains("down") || text.contains("bottom") {
                    return "down"
                } else if text.contains("left") {
                    return "left"
                } else if text.contains("right") {
                    return "right"
                }
                // Default to down if no direction specified
                return "down"
            }
        }
        return nil
    }

    private func detectNavigationIntent(in text: String) -> String? {
        for keyword in navigationKeywords {
            if text.contains(keyword) {
                // Extract URL or site name after the keyword
                return extractURLTarget(after: keyword, in: text)
            }
        }
        return nil
    }

    private func detectInputIntent(in text: String) -> String? {
        for keyword in inputKeywords {
            if text.contains(keyword) {
                return extractInputText(after: keyword, in: text)
            }
        }
        return nil
    }

    // MARK: - Helper Methods

    private func matchesAnyPhrase(in text: String, phrases: Set<String>) -> Bool {
        for phrase in phrases {
            if text.contains(phrase) {
                return true
            }
        }
        return false
    }

    private func containsElementReference(_ text: String) -> Bool {
        for keyword in elementKeywords {
            if text.contains(keyword) {
                return true
            }
        }
        return false
    }

    private func containsInteractionHint(_ text: String) -> Bool {
        // Words that suggest the user wants to interact
        let interactionHints = ["the", "that", "this", "on", "at", "to"]
        for hint in interactionHints {
            if text.contains(hint) {
                return true
            }
        }
        return false
    }

    private func extractTarget(from text: String) -> String? {
        // Remove common prefixes and extract the target description
        var cleaned = text

        // Remove action words
        let removeWords = ["click", "tap", "press", "select", "choose", "on", "the", "a", "an"]
        for word in removeWords {
            cleaned = cleaned.replacingOccurrences(of: word, with: "")
        }

        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    private func extractTarget(after keyword: String, in text: String) -> String? {
        guard let range = text.range(of: keyword) else { return nil }

        var afterKeyword = String(text[range.upperBound...])
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Remove common articles/prepositions
        let removeWords = ["on", "the", "a", "an", "that", "this"]
        for word in removeWords {
            if afterKeyword.hasPrefix(word + " ") {
                afterKeyword = String(afterKeyword.dropFirst(word.count + 1))
            }
        }

        return afterKeyword.isEmpty ? nil : afterKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func extractURLTarget(after keyword: String, in text: String) -> String? {
        guard let range = text.range(of: keyword) else { return nil }

        let afterKeyword = String(text[range.upperBound...])
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Check if it looks like a URL or domain
        if afterKeyword.contains(".") || afterKeyword.contains("http") {
            return afterKeyword
        }

        // Could be a site name like "google" or "github"
        return afterKeyword.isEmpty ? nil : afterKeyword
    }

    private func extractInputText(after keyword: String, in text: String) -> String? {
        guard let range = text.range(of: keyword) else { return nil }

        var afterKeyword = String(text[range.upperBound...])
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Remove quotes if present
        if afterKeyword.hasPrefix("\"") && afterKeyword.hasSuffix("\"") {
            afterKeyword = String(afterKeyword.dropFirst().dropLast())
        }

        return afterKeyword.isEmpty ? nil : afterKeyword
    }
}
