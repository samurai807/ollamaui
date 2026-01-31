//
//  AISearchTools.swift
//  Ollama UI
//
//  Specialized tools for AI-powered search engines (Perplexity, ChatGPT, etc.)
//
//  TOOL SELECTION GUIDE:
//  - web_search: Fast facts, URLs, news, weather (DuckDuckGo/Brave)
//  - perplexity_search: Complex topics, comparisons, analysis with citations
//  - github_search: GitHub repositories with stars/forks data
//  - ai_search: Smart default - routes to best available service
//  - browser_navigate: Direct page access for specific sites
//

import Foundation

// MARK: - Perplexity Search Tool

struct PerplexitySearchTool: BrowserAutomationTool {
    static var name: String { "perplexity_search" }

    static var description: String {
        """
        AI-powered search with Perplexity. Provides summarized answers with citations from
        multiple sources.

        USE THIS FOR:
        - Complex topics requiring synthesis (comparisons, analysis)
        - Research questions where context matters
        - "Explain...", "Compare...", "What are the differences...", "How does..."
        - Questions that benefit from AI-summarized information

        DO NOT USE FOR:
        - Simple factual lookups (use web_search instead - faster)
        - GitHub-specific queries (use github_search or browser_navigate)
        - Quick fact retrieval (weather, stock prices, definitions)

        Examples:
        - "Compare Python vs JavaScript for machine learning"
        - "Explain quantum computing in simple terms"
        - "What are the latest developments in AI?"
        """
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "query",
                type: .string,
                description: "The search query or question to ask Perplexity",
                required: true
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Search for latest AI developments",
                arguments: ["query": AnyCodableValue("latest developments in artificial intelligence 2024")],
                expectedOutput: "Navigates to Perplexity, enters the query, and returns AI-summarized search results."
            ),
            ToolExample(
                description: "Research a specific topic",
                arguments: ["query": AnyCodableValue("what are the benefits of meditation")],
                expectedOutput: "Returns Perplexity's AI response with cited sources."
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let startTime = Date()

        guard let query = arguments["query"] as? String else {
            throw ToolError.missingRequiredArgument("query")
        }

        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()

        // Use Perplexity's direct search URL - much more reliable than DOM manipulation
        guard let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return ToolResult.failure(error: "Failed to encode search query")
        }
        let searchURL = "https://www.perplexity.ai/search?q=\(encodedQuery)"

        // Navigate directly to the search results page
        try await automation.navigate(to: searchURL)

        // Wait for initial page load
        try await Task.sleep(nanoseconds: 2_000_000_000) // 2 seconds

        // Wait for the AI response to appear - poll for content using captureSnapshot
        // This avoids JavaScript execution issues with Perplexity's CSP and dynamic content
        var attempts = 0
        let maxAttempts = 10
        var foundContent = false
        var lastSnapshot: BrowserSnapshot?

        while attempts < maxAttempts && !foundContent {
            attempts += 1

            // Capture snapshot to check content length
            let snapshot = try await automation.captureSnapshot()
            lastSnapshot = snapshot

            // Check if we have substantial content (Perplexity answers are typically 200+ chars)
            if snapshot.textPreview.count > 300 {
                foundContent = true
                break
            }

            // Wait before next check
            try await Task.sleep(nanoseconds: 1_000_000_000) // 1 second
        }

        // Use the last snapshot or capture a fresh one
        let snapshot: BrowserSnapshot
        if let existing = lastSnapshot {
            snapshot = existing
        } else {
            snapshot = try await automation.captureSnapshot()
        }

        // Use structured content (markdown format) which provides better semantic extraction
        // Falls back to textPreview if structured content is empty
        let answer = snapshot.structuredContent.isEmpty ? snapshot.textPreview : snapshot.structuredContent

        var metadata: [String: AnyCodableValue] = [
            "url": AnyCodableValue(snapshot.url),
            "title": AnyCodableValue(snapshot.title),
            "query": AnyCodableValue(query)
        ]
        if let screenshotData = snapshot.screenshotData {
            metadata["screenshot_base64"] = AnyCodableValue(screenshotData.base64EncodedString())
        }

        let output = """
        Perplexity search for: "\(query)"

        \(answer.prefix(10000))

        ---
        Full results available in browser preview.
        """

        return ToolResult.success(
            output: output,
            executionTime: Date().timeIntervalSince(startTime),
            metadata: metadata
        )
    }
}

// MARK: - ChatGPT Search Tool

struct ChatGPTSearchTool: BrowserAutomationTool {
    static var name: String { "chatgpt_search" }

    static var description: String {
        """
        Navigate to ChatGPT.com and submit a query. This tool provides direct access to
        OpenAI's ChatGPT interface. Use this when you need ChatGPT's specific knowledge
        or conversational capabilities.
        """
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "query",
                type: .string,
                description: "The prompt or question to ask ChatGPT",
                required: true
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Ask ChatGPT a coding question",
                arguments: ["query": AnyCodableValue("Explain how async/await works in JavaScript")],
                expectedOutput: "Navigates to ChatGPT, enters the prompt, and returns the AI response."
            ),
            ToolExample(
                description: "Get help with a problem",
                arguments: ["query": AnyCodableValue("How do I center a div in CSS?")],
                expectedOutput: "Returns ChatGPT's response with detailed explanation."
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let startTime = Date()

        guard let query = arguments["query"] as? String else {
            throw ToolError.missingRequiredArgument("query")
        }

        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()

        // Navigate to ChatGPT
        try await automation.navigate(to: "https://chatgpt.com")

        // Wait for page to fully load
        try await Task.sleep(nanoseconds: 2_000_000_000) // 2 seconds

        // Use browser_input style approach - find the input and type
        // First, get the page state to find the input element index
        let snapshot = try await automation.captureSnapshot()

        // Find the textarea/input element for the prompt
        var inputIndex: Int? = nil
        for element in snapshot.elements {
            let tag = element.tag.lowercased()
            let label = element.label.lowercased()
            if tag == "textarea" ||
               (tag == "div" && label.contains("message")) ||
               label.contains("prompt") ||
               label.contains("ask") {
                inputIndex = element.index
                break
            }
        }

        // If we found an input, use browser automation to type and submit
        if let index = inputIndex {
            // Type the query and press Enter
            _ = try await automation.inputText(index: index, x: nil, y: nil, text: query, pressEnter: true)
        } else {
            // Fallback: Try to find and interact with input via JavaScript
            // Note: Script uses explicit return for executeJavaScript wrapper
            let chatScript = """
            var selectors = ['#prompt-textarea', 'textarea[placeholder*="Message"]', 'textarea[placeholder*="help"]', 'div[contenteditable="true"]', 'textarea'];
            var inputEl = null;
            for (var i = 0; i < selectors.length; i++) {
                inputEl = document.querySelector(selectors[i]);
                if (inputEl) break;
            }
            if (!inputEl) {
                return { success: false, error: 'Input element not found' };
            }
            inputEl.focus();
            if (inputEl.tagName === 'TEXTAREA') {
                inputEl.value = '\(query.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'").replacingOccurrences(of: "\n", with: "\\n"))';
                inputEl.dispatchEvent(new Event('input', { bubbles: true }));
            } else {
                inputEl.innerText = '\(query.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'").replacingOccurrences(of: "\n", with: "\\n"))';
                inputEl.dispatchEvent(new InputEvent('input', { bubbles: true }));
            }
            var sendBtn = document.querySelector('button[data-testid="send-button"]') || document.querySelector('button[aria-label*="Send"]');
            if (sendBtn && !sendBtn.disabled) {
                sendBtn.click();
                return { success: true, method: 'button_click' };
            }
            var enterEvent = new KeyboardEvent('keydown', { bubbles: true, key: 'Enter', code: 'Enter', keyCode: 13 });
            inputEl.dispatchEvent(enterEvent);
            return { success: true, method: 'enter_key' };
            """

            let (_, chatDetails) = try await automation.executeJavaScript(chatScript)
            // Result is nested under "result" key
            let chatResult = chatDetails["result"] as? [String: Any] ?? chatDetails
            guard let success = chatResult["success"] as? Bool, success else {
                let error = (chatResult["error"] as? String) ?? "Unknown error"
                return ToolResult.failure(error: "Failed to submit ChatGPT query: \(error)")
            }
        }

        // Wait for ChatGPT response - poll for content
        var attempts = 0
        let maxAttempts = 15  // ChatGPT can be slow
        var foundResponse = false

        while attempts < maxAttempts && !foundResponse {
            attempts += 1
            try await Task.sleep(nanoseconds: 1_000_000_000) // 1 second

            let checkScript = """
            var responseSelectors = ['[data-message-author-role="assistant"]', '.markdown', '[class*="assistant"]'];
            for (var i = 0; i < responseSelectors.length; i++) {
                var el = document.querySelector(responseSelectors[i]);
                if (el && el.innerText && el.innerText.trim().length > 50) {
                    return { ready: true };
                }
            }
            return { ready: false };
            """

            let (_, checkResult) = try await automation.executeJavaScript(checkScript)
            // Result is nested under "result" key
            let checkDict = checkResult["result"] as? [String: Any] ?? checkResult
            if let ready = checkDict["ready"] as? Bool, ready {
                foundResponse = true
            }
        }

        // Capture the final results
        let finalSnapshot = try await automation.captureSnapshot()

        // Extract ChatGPT's response
        let extractResponseScript = """
        var selectors = ['[data-message-author-role="assistant"]', '.markdown', '[class*="assistant"]', '[class*="response"]', 'article'];
        var bestContent = '';
        for (var i = 0; i < selectors.length; i++) {
            var elements = document.querySelectorAll(selectors[i]);
            for (var j = 0; j < elements.length; j++) {
                var text = (elements[j].innerText || elements[j].textContent || '').trim();
                if (text.length > bestContent.length) {
                    bestContent = text;
                }
            }
        }
        return bestContent.length > 50 ? { text: bestContent } : { text: document.body.innerText.substring(0, 5000) };
        """

        let (_, responseDetails) = try await automation.executeJavaScript(extractResponseScript)
        // Result is nested under "result" key
        let responseDict = responseDetails["result"] as? [String: Any] ?? responseDetails
        let response = (responseDict["text"] as? String) ?? finalSnapshot.textPreview

        var metadata: [String: AnyCodableValue] = [
            "url": AnyCodableValue(finalSnapshot.url),
            "title": AnyCodableValue(finalSnapshot.title),
            "query": AnyCodableValue(query)
        ]
        if let screenshotData = finalSnapshot.screenshotData {
            metadata["screenshot_base64"] = AnyCodableValue(screenshotData.base64EncodedString())
        }

        let output = """
        ChatGPT query: "\(query)"

        \(response.prefix(10000))

        ---
        Full response available in browser preview.
        """

        return ToolResult.success(
            output: output,
            executionTime: Date().timeIntervalSince(startTime),
            metadata: metadata
        )
    }
}

// MARK: - Generic AI Search Tool (routes to appropriate service)

struct GenericAISearchTool: BrowserAutomationTool {
    static var name: String { "ai_search" }

    static var description: String {
        """
        Smart AI-powered search that automatically routes to the best available service.
        A good default when you're unsure which specific tool to use.

        USE THIS FOR:
        - General queries when you're uncertain which tool is best
        - Getting AI-synthesized answers without worrying about service selection
        - Fallback when other search tools don't suffice

        SERVICE OPTIONS:
        - 'perplexity' (default): Best for web research with citations
        - 'chatgpt': Best for conversational queries and explanations

        NOTE: For specific use cases, consider:
        - web_search: Faster for simple facts
        - github_search: For GitHub repositories
        - perplexity_search: Direct Perplexity access
        """
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "query",
                type: .string,
                description: "The search query or question",
                required: true
            ),
            ToolParameter(
                name: "service",
                type: .string,
                description: "Which AI search service to use: 'perplexity' (default, best for web search) or 'chatgpt' (best for conversational queries)",
                required: false
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Search for current events",
                arguments: [
                    "query": AnyCodableValue("latest tech news today"),
                    "service": AnyCodableValue("perplexity")
                ],
                expectedOutput: "Uses Perplexity to search and returns AI-summarized current results."
            ),
            ToolExample(
                description: "Ask a complex question",
                arguments: [
                    "query": AnyCodableValue("Explain quantum computing")
                ],
                expectedOutput: "Defaults to Perplexity for AI-powered search with citations."
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let service = (arguments["service"] as? String)?.lowercased() ?? "perplexity"

        switch service {
        case "chatgpt", "gpt":
            let chatgptTool = ChatGPTSearchTool()
            return try await chatgptTool.execute(arguments: arguments, dockerManager: dockerManager)
        case "perplexity", "pplx":
            let perplexityTool = PerplexitySearchTool()
            return try await perplexityTool.execute(arguments: arguments, dockerManager: dockerManager)
        default:
            // Default to Perplexity for web search
            let perplexityTool = PerplexitySearchTool()
            return try await perplexityTool.execute(arguments: arguments, dockerManager: dockerManager)
        }
    }
}
