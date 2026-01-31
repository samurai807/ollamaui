//
//  DirectCommandExecutor.swift
//  Ollama UI
//
//  Bypasses LLM entirely for deterministic commands like URL navigation,
//  scrolling, and clicking. Saves 200-500ms per command by pattern matching.
//

import Foundation

/// Result of attempting direct command execution
enum DirectExecutionResult {
    /// Command was recognized and converted to tool call - skip LLM
    case directToolCall(ParsedToolCall)
    /// Command needs LLM reasoning - proceed normally
    case needsLLM
}

/// Executes deterministic commands directly without LLM inference.
/// Saves 200-500ms by pattern matching common agent commands.
struct DirectCommandExecutor {

    // MARK: - Main Entry Point

    /// Attempt to execute a command directly without LLM.
    /// Returns .directToolCall if command is deterministic, .needsLLM otherwise.
    static func tryDirectExecution(_ prompt: String) -> DirectExecutionResult {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowercased = trimmed.lowercased()

        // Try each pattern in order of likelihood
        if let toolCall = tryURLNavigation(trimmed, lowercased: lowercased) {
            return .directToolCall(toolCall)
        }

        if let toolCall = tryScrollCommand(lowercased) {
            return .directToolCall(toolCall)
        }

        if let toolCall = tryClickCommand(lowercased) {
            return .directToolCall(toolCall)
        }

        if let toolCall = tryViewCommand(lowercased) {
            return .directToolCall(toolCall)
        }

        if let toolCall = tryRefreshCommand(lowercased) {
            return .directToolCall(toolCall)
        }

        // Phase 6: New browser command patterns
        if let toolCall = tryNavigationCommands(lowercased) {
            return .directToolCall(toolCall)
        }

        if let toolCall = tryHorizontalScrollCommand(lowercased) {
            return .directToolCall(toolCall)
        }

        if let toolCall = tryMouseActionCommands(lowercased) {
            return .directToolCall(toolCall)
        }

        if let toolCall = tryFocusCommands(lowercased) {
            return .directToolCall(toolCall)
        }

        // Command needs LLM reasoning
        return .needsLLM
    }

    // MARK: - URL Navigation

    /// Detect and extract URLs from navigation commands
    private static func tryURLNavigation(_ prompt: String, lowercased: String) -> ParsedToolCall? {
        // Patterns: "go to X", "open X", "visit X", "navigate to X"
        let navigationPrefixes = [
            "go to ", "goto ", "open ", "visit ", "navigate to ", "nav to ",
            "load ", "browse to ", "head to ", "take me to "
        ]

        for prefix in navigationPrefixes {
            if lowercased.hasPrefix(prefix) {
                let remainder = String(prompt.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if let url = normalizeURL(remainder) {
                    return ParsedToolCall(
                        tool: "browser_navigate",
                        arguments: ["url": url]
                    )
                }
            }
        }

        // Also catch bare URLs: "google.com", "https://example.com"
        if let url = normalizeURL(prompt) {
            // Only if it looks like a standalone URL request
            let words = lowercased.split(separator: " ")
            if words.count <= 3 && containsURLIndicators(lowercased) {
                return ParsedToolCall(
                    tool: "browser_navigate",
                    arguments: ["url": url]
                )
            }
        }

        return nil
    }

    /// Check if string contains URL-like patterns
    private static func containsURLIndicators(_ text: String) -> Bool {
        let indicators = [
            "http://", "https://", "www.",
            ".com", ".org", ".net", ".io", ".dev", ".co", ".ai",
            ".edu", ".gov", ".app", ".xyz"
        ]
        return indicators.contains { text.contains($0) }
    }

    /// Normalize a raw URL string to a valid URL
    private static func normalizeURL(_ raw: String) -> String? {
        var urlString = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // Remove common surrounding punctuation
        urlString = urlString.trimmingCharacters(in: CharacterSet(charactersIn: "\"'<>()[]{}"))

        // If no scheme, add https://
        if !urlString.hasPrefix("http://") && !urlString.hasPrefix("https://") {
            // Check if it looks like a domain
            if urlString.contains(".") && !urlString.contains(" ") {
                urlString = "https://" + urlString
            } else {
                return nil
            }
        }

        // Validate URL structure
        guard URL(string: urlString) != nil else {
            return nil
        }

        return urlString
    }

    // MARK: - Scroll Commands

    private static func tryScrollCommand(_ lowercased: String) -> ParsedToolCall? {
        // Scroll down patterns
        let scrollDownPatterns = [
            "scroll down", "scrolldown", "page down", "pagedown",
            "scroll the page down", "go down", "move down"
        ]

        for pattern in scrollDownPatterns {
            if lowercased.hasPrefix(pattern) || lowercased == pattern {
                return ParsedToolCall(
                    tool: "browser_scroll_down",
                    arguments: [:]
                )
            }
        }

        // Scroll up patterns
        let scrollUpPatterns = [
            "scroll up", "scrollup", "page up", "pageup",
            "scroll the page up", "go up", "move up"
        ]

        for pattern in scrollUpPatterns {
            if lowercased.hasPrefix(pattern) || lowercased == pattern {
                return ParsedToolCall(
                    tool: "browser_scroll_up",
                    arguments: [:]
                )
            }
        }

        // Scroll to top
        if lowercased.contains("scroll to top") || lowercased == "go to top" ||
           lowercased == "top of page" || lowercased.hasPrefix("back to top") {
            return ParsedToolCall(
                tool: "browser_scroll_up",
                arguments: ["to_top": true]
            )
        }

        // Scroll to bottom
        if lowercased.contains("scroll to bottom") || lowercased == "go to bottom" ||
           lowercased == "bottom of page" || lowercased.hasPrefix("end of page") {
            return ParsedToolCall(
                tool: "browser_scroll_down",
                arguments: ["to_bottom": true]
            )
        }

        return nil
    }

    // MARK: - Click Commands

    private static func tryClickCommand(_ lowercased: String) -> ParsedToolCall? {
        // Patterns: "click element 3", "click 3", "click button 5", "press 2"
        let clickPatterns = [
            #"^click\s+(?:element\s+|button\s+|item\s+|#)?(\d+)$"#,
            #"^press\s+(?:element\s+|button\s+|item\s+|#)?(\d+)$"#,
            #"^tap\s+(?:element\s+|button\s+|item\s+|#)?(\d+)$"#,
            #"^select\s+(?:element\s+|option\s+|item\s+|#)?(\d+)$"#
        ]

        for pattern in clickPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                let range = NSRange(lowercased.startIndex..., in: lowercased)
                if let match = regex.firstMatch(in: lowercased, options: [], range: range) {
                    if let indexRange = Range(match.range(at: 1), in: lowercased) {
                        if let index = Int(lowercased[indexRange]) {
                            return ParsedToolCall(
                                tool: "browser_click",
                                arguments: ["index": index]
                            )
                        }
                    }
                }
            }
        }

        return nil
    }

    // MARK: - View/Refresh Commands

    private static func tryViewCommand(_ lowercased: String) -> ParsedToolCall? {
        let viewPatterns = [
            "view page", "view the page", "show page", "show the page",
            "what's on the page", "what is on the page", "describe the page",
            "capture page", "screenshot", "take screenshot", "get screenshot"
        ]

        for pattern in viewPatterns {
            if lowercased == pattern || lowercased.hasPrefix(pattern) {
                return ParsedToolCall(
                    tool: "browser_view",
                    arguments: [:]
                )
            }
        }

        return nil
    }

    private static func tryRefreshCommand(_ lowercased: String) -> ParsedToolCall? {
        let refreshPatterns = [
            "refresh", "reload", "refresh page", "reload page",
            "refresh the page", "reload the page"
        ]

        for pattern in refreshPatterns {
            if lowercased == pattern || lowercased.hasPrefix(pattern) {
                return ParsedToolCall(
                    tool: "browser_refresh",
                    arguments: [:]
                )
            }
        }

        // Hard refresh patterns
        let hardRefreshPatterns = [
            "hard refresh", "force refresh", "clear cache and refresh",
            "reload without cache", "hard reload"
        ]

        for pattern in hardRefreshPatterns {
            if lowercased == pattern || lowercased.hasPrefix(pattern) {
                return ParsedToolCall(
                    tool: "browser_refresh",
                    arguments: ["hard_refresh": true]
                )
            }
        }

        return nil
    }

    // MARK: - Navigation Commands (Phase 6)

    private static func tryNavigationCommands(_ lowercased: String) -> ParsedToolCall? {
        // Go back patterns
        let backPatterns = [
            "go back", "back", "navigate back", "previous page",
            "go to previous page", "browser back"
        ]
        for pattern in backPatterns {
            if lowercased == pattern || lowercased.hasPrefix(pattern) {
                return ParsedToolCall(
                    tool: "browser_back",
                    arguments: [:]
                )
            }
        }

        // Go forward patterns
        let forwardPatterns = [
            "go forward", "forward", "navigate forward", "next page",
            "go to next page", "browser forward"
        ]
        for pattern in forwardPatterns {
            if lowercased == pattern || lowercased.hasPrefix(pattern) {
                return ParsedToolCall(
                    tool: "browser_forward",
                    arguments: [:]
                )
            }
        }

        return nil
    }

    // MARK: - Horizontal Scroll Commands (Phase 6)

    private static func tryHorizontalScrollCommand(_ lowercased: String) -> ParsedToolCall? {
        // Scroll left patterns
        let scrollLeftPatterns = [
            "scroll left", "scrollleft", "move left", "pan left"
        ]
        for pattern in scrollLeftPatterns {
            if lowercased.hasPrefix(pattern) || lowercased == pattern {
                return ParsedToolCall(
                    tool: "browser_scroll_left",
                    arguments: [:]
                )
            }
        }

        // Scroll right patterns
        let scrollRightPatterns = [
            "scroll right", "scrollright", "move right", "pan right"
        ]
        for pattern in scrollRightPatterns {
            if lowercased.hasPrefix(pattern) || lowercased == pattern {
                return ParsedToolCall(
                    tool: "browser_scroll_right",
                    arguments: [:]
                )
            }
        }

        // Scroll to left edge
        if lowercased.contains("scroll to left") || lowercased == "far left" {
            return ParsedToolCall(
                tool: "browser_scroll_left",
                arguments: ["to_left": true]
            )
        }

        // Scroll to right edge
        if lowercased.contains("scroll to right") || lowercased == "far right" {
            return ParsedToolCall(
                tool: "browser_scroll_right",
                arguments: ["to_right": true]
            )
        }

        return nil
    }

    // MARK: - Mouse Action Commands (Phase 6)

    private static func tryMouseActionCommands(_ lowercased: String) -> ParsedToolCall? {
        // Hover patterns: "hover element 3", "hover over 5", "hover 2"
        let hoverPattern = #"^hover\s+(?:element\s+|over\s+|on\s+)?(?:#)?(\d+)$"#
        if let regex = try? NSRegularExpression(pattern: hoverPattern, options: .caseInsensitive) {
            let range = NSRange(lowercased.startIndex..., in: lowercased)
            if let match = regex.firstMatch(in: lowercased, options: [], range: range) {
                if let indexRange = Range(match.range(at: 1), in: lowercased) {
                    if let index = Int(lowercased[indexRange]) {
                        return ParsedToolCall(
                            tool: "browser_hover",
                            arguments: ["index": index]
                        )
                    }
                }
            }
        }

        // Double-click patterns: "double click 3", "double-click element 5", "dblclick 2"
        let dblclickPatterns = [
            #"^double[\s-]?click\s+(?:element\s+|button\s+|item\s+|#)?(\d+)$"#,
            #"^dblclick\s+(?:element\s+|button\s+|item\s+|#)?(\d+)$"#
        ]
        for pattern in dblclickPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                let range = NSRange(lowercased.startIndex..., in: lowercased)
                if let match = regex.firstMatch(in: lowercased, options: [], range: range) {
                    if let indexRange = Range(match.range(at: 1), in: lowercased) {
                        if let index = Int(lowercased[indexRange]) {
                            return ParsedToolCall(
                                tool: "browser_double_click",
                                arguments: ["index": index]
                            )
                        }
                    }
                }
            }
        }

        // Right-click patterns: "right click 3", "right-click element 5", "context menu 2"
        let rightClickPatterns = [
            #"^right[\s-]?click\s+(?:element\s+|button\s+|item\s+|#)?(\d+)$"#,
            #"^context[\s-]?menu\s+(?:element\s+|on\s+|#)?(\d+)$"#
        ]
        for pattern in rightClickPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                let range = NSRange(lowercased.startIndex..., in: lowercased)
                if let match = regex.firstMatch(in: lowercased, options: [], range: range) {
                    if let indexRange = Range(match.range(at: 1), in: lowercased) {
                        if let index = Int(lowercased[indexRange]) {
                            return ParsedToolCall(
                                tool: "browser_right_click",
                                arguments: ["index": index]
                            )
                        }
                    }
                }
            }
        }

        return nil
    }

    // MARK: - Focus Commands (Phase 6)

    private static func tryFocusCommands(_ lowercased: String) -> ParsedToolCall? {
        // Focus patterns: "focus element 3", "focus on 5", "focus 2"
        let focusPattern = #"^focus\s+(?:element\s+|on\s+|#)?(\d+)$"#
        if let regex = try? NSRegularExpression(pattern: focusPattern, options: .caseInsensitive) {
            let range = NSRange(lowercased.startIndex..., in: lowercased)
            if let match = regex.firstMatch(in: lowercased, options: [], range: range) {
                if let indexRange = Range(match.range(at: 1), in: lowercased) {
                    if let index = Int(lowercased[indexRange]) {
                        return ParsedToolCall(
                            tool: "browser_focus",
                            arguments: ["index": index]
                        )
                    }
                }
            }
        }

        // Blur patterns
        let blurPatterns = [
            "blur", "unfocus", "remove focus", "clear focus"
        ]
        for pattern in blurPatterns {
            if lowercased == pattern {
                return ParsedToolCall(
                    tool: "browser_blur",
                    arguments: [:]
                )
            }
        }

        return nil
    }
}
