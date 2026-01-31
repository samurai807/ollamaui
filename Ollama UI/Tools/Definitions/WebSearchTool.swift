//
//  WebSearchTool.swift
//  Ollama UI
//
//  Native web search tool with support for multiple search backends
//  Similar to OpenAI's web_search tool capability
//
//  Supports:
//  - DuckDuckGo HTML (default, no API key required)
//  - Brave Search API (requires BRAVE_SEARCH_API_KEY in environment or UserDefaults)
//

import Foundation

// MARK: - Search Configuration

/// Configuration for web search backends
struct WebSearchConfig {
    static var braveAPIKey: String? {
        // Check UserDefaults first, then environment
        if let key = UserDefaults.standard.string(forKey: "brave_search_api_key"), !key.isEmpty {
            return key
        }
        return ProcessInfo.processInfo.environment["BRAVE_SEARCH_API_KEY"]
    }

    static var preferredBackend: SearchBackend {
        if braveAPIKey != nil {
            return .brave
        }
        return .duckduckgo
    }

    enum SearchBackend {
        case duckduckgo  // Free, no API key
        case brave       // Better results, requires API key
    }
}

/// Native web search tool that searches the web and returns results with citations
/// Supports multiple backends: DuckDuckGo (default, no API key), Brave Search API
struct WebSearchTool: AgentTool {
    // MARK: - Tool Definition

    static var name: String { "web_search" }

    static var description: String {
        """
        Search the web for current information. Returns search results with titles, URLs, and snippets \
        that can be used as citations. Use this tool when you need up-to-date information, recent news, \
        or facts that may have changed after your knowledge cutoff.
        """
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "query",
                type: .string,
                description: "The search query to execute",
                required: true
            ),
            ToolParameter(
                name: "num_results",
                type: .int,
                description: "Number of results to return (1-10)",
                required: false,
                defaultValue: AnyCodableValue(5)
            ),
            ToolParameter(
                name: "allowed_domains",
                type: .array,
                description: "Only include results from these domains (e.g., ['wikipedia.org', 'github.com'])",
                required: false
            ),
            ToolParameter(
                name: "blocked_domains",
                type: .array,
                description: "Exclude results from these domains",
                required: false
            ),
            ToolParameter(
                name: "region",
                type: .string,
                description: "Region code for localized results (e.g., 'us-en', 'uk-en', 'de-de')",
                required: false,
                defaultValue: AnyCodableValue("wt-wt")  // Worldwide
            ),
            ToolParameter(
                name: "time_range",
                type: .string,
                description: "Filter by time: 'd' (day), 'w' (week), 'm' (month), 'y' (year)",
                required: false
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Search for recent news",
                arguments: [
                    "query": AnyCodableValue("latest AI developments 2024"),
                    "num_results": AnyCodableValue(5)
                ],
                expectedOutput: """
                    Found 5 results:

                    1. Title: Latest AI Breakthroughs in 2024
                       URL: https://example.com/ai-news
                       Snippet: A comprehensive look at the most significant AI developments...
                    """
            ),
            ToolExample(
                description: "Search with domain filter",
                arguments: [
                    "query": AnyCodableValue("Swift concurrency tutorial"),
                    "allowed_domains": AnyCodableValue(["apple.com", "swift.org"])
                ],
                expectedOutput: "Results from Apple and Swift.org documentation..."
            ),
            ToolExample(
                description: "Search recent content only",
                arguments: [
                    "query": AnyCodableValue("macOS Sequoia features"),
                    "time_range": AnyCodableValue("m")
                ],
                expectedOutput: "Results from the past month about macOS Sequoia..."
            )
        ]
    }

    // MARK: - Search Result Types

    struct SearchResult: Codable {
        let title: String
        let url: String
        let snippet: String
        let displayUrl: String?
        let publishedDate: String?
    }

    struct SearchResponse: Codable {
        let query: String
        let results: [SearchResult]
        let totalResults: Int
        let searchTime: Double
    }

    // MARK: - Execution

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let startTime = Date()

        // Extract required argument
        guard let query = arguments["query"] as? String else {
            throw ToolError.missingRequiredArgument("query")
        }

        // Extract optional arguments
        let numResults = min(10, max(1, (arguments["num_results"] as? Int) ?? 5))
        let allowedDomains = extractStringArray(arguments["allowed_domains"])
        let blockedDomains = extractStringArray(arguments["blocked_domains"])
        let region = (arguments["region"] as? String) ?? "wt-wt"
        let timeRange = arguments["time_range"] as? String

        do {
            // Choose search backend based on configuration
            let results: [SearchResult]

            switch WebSearchConfig.preferredBackend {
            case .brave:
                results = try await performBraveSearch(
                    query: query,
                    numResults: numResults,
                    allowedDomains: allowedDomains,
                    blockedDomains: blockedDomains,
                    region: region,
                    timeRange: timeRange
                )
            case .duckduckgo:
                results = try await performDuckDuckGoSearch(
                    query: query,
                    numResults: numResults,
                    allowedDomains: allowedDomains,
                    blockedDomains: blockedDomains,
                    region: region,
                    timeRange: timeRange
                )
            }

            let executionTime = Date().timeIntervalSince(startTime)

            // Format results for the LLM
            let formattedOutput = formatSearchResults(results, query: query)

            return ToolResult.success(
                output: formattedOutput,
                executionTime: executionTime,
                metadata: [
                    "query": AnyCodableValue(query),
                    "num_results": AnyCodableValue(results.count),
                    "region": AnyCodableValue(region),
                    "sources": AnyCodableValue(results.map { ["title": $0.title, "url": $0.url] })
                ]
            )

        } catch {
            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.failure(from: error, executionTime: executionTime)
        }
    }

    // MARK: - Brave Search API Implementation

    private func performBraveSearch(
        query: String,
        numResults: Int,
        allowedDomains: [String],
        blockedDomains: [String],
        region: String,
        timeRange: String?
    ) async throws -> [SearchResult] {
        guard let apiKey = WebSearchConfig.braveAPIKey else {
            throw WebSearchError.networkError("Brave Search API key not configured")
        }

        // Build the search query with domain restrictions
        var searchQuery = query

        // Add site restrictions for allowed domains
        if !allowedDomains.isEmpty {
            let siteQuery = allowedDomains.map { "site:\($0)" }.joined(separator: " OR ")
            searchQuery = "(\(siteQuery)) \(query)"
        }

        // Add exclusions for blocked domains
        for domain in blockedDomains {
            searchQuery += " -site:\(domain)"
        }

        // Build Brave Search API URL
        var urlComponents = URLComponents(string: "https://api.search.brave.com/res/v1/web/search")!
        var queryItems = [
            URLQueryItem(name: "q", value: searchQuery),
            URLQueryItem(name: "count", value: String(numResults))
        ]

        // Add region/country filter
        if region != "wt-wt" {
            // Parse region code (e.g., "us-en" -> country: "US")
            let parts = region.split(separator: "-")
            if let country = parts.first {
                queryItems.append(URLQueryItem(name: "country", value: String(country).uppercased()))
            }
        }

        // Add freshness filter if specified
        if let timeRange = timeRange {
            let freshness: String
            switch timeRange {
            case "d": freshness = "pd"  // Past day
            case "w": freshness = "pw"  // Past week
            case "m": freshness = "pm"  // Past month
            case "y": freshness = "py"  // Past year
            default: freshness = timeRange
            }
            queryItems.append(URLQueryItem(name: "freshness", value: freshness))
        }

        urlComponents.queryItems = queryItems

        guard let url = urlComponents.url else {
            throw WebSearchError.invalidQuery
        }

        // Create request with API key
        var request = URLRequest(url: url)
        request.setValue(apiKey, forHTTPHeaderField: "X-Subscription-Token")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw WebSearchError.searchFailed
        }

        if httpResponse.statusCode == 429 {
            throw WebSearchError.rateLimited
        }

        guard httpResponse.statusCode == 200 else {
            throw WebSearchError.networkError("HTTP \(httpResponse.statusCode)")
        }

        // Parse Brave Search API response
        return try parseBraveResponse(data: data)
    }

    private func parseBraveResponse(data: Data) throws -> [SearchResult] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let web = json["web"] as? [String: Any],
              let results = web["results"] as? [[String: Any]] else {
            throw WebSearchError.parseError
        }

        return results.compactMap { result -> SearchResult? in
            guard let title = result["title"] as? String,
                  let url = result["url"] as? String else {
                return nil
            }

            let description = result["description"] as? String ?? ""
            let displayUrl = (result["profile"] as? [String: Any])?["name"] as? String
            let publishedDate = result["age"] as? String

            return SearchResult(
                title: title,
                url: url,
                snippet: description,
                displayUrl: displayUrl,
                publishedDate: publishedDate
            )
        }
    }

    // MARK: - DuckDuckGo Search Implementation

    private func performDuckDuckGoSearch(
        query: String,
        numResults: Int,
        allowedDomains: [String],
        blockedDomains: [String],
        region: String,
        timeRange: String?
    ) async throws -> [SearchResult] {
        // Build the search query with domain restrictions
        var searchQuery = query

        // Add site restrictions for allowed domains
        if !allowedDomains.isEmpty {
            let siteQuery = allowedDomains.map { "site:\($0)" }.joined(separator: " OR ")
            searchQuery = "(\(siteQuery)) \(query)"
        }

        // Add exclusions for blocked domains
        for domain in blockedDomains {
            searchQuery += " -site:\(domain)"
        }

        // Build the DuckDuckGo HTML search URL
        var urlComponents = URLComponents(string: "https://html.duckduckgo.com/html/")!
        var queryItems = [
            URLQueryItem(name: "q", value: searchQuery),
            URLQueryItem(name: "kl", value: region)
        ]

        // Add time filter if specified
        if let timeRange = timeRange {
            queryItems.append(URLQueryItem(name: "df", value: timeRange))
        }

        urlComponents.queryItems = queryItems

        guard let url = urlComponents.url else {
            throw WebSearchError.invalidQuery
        }

        // Create request with browser-like headers
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw WebSearchError.searchFailed
        }

        guard let html = String(data: data, encoding: .utf8) else {
            throw WebSearchError.parseError
        }

        // Parse the HTML to extract search results
        let results = parseSearchResults(html: html, maxResults: numResults)

        return results
    }

    // MARK: - HTML Parsing

    private func parseSearchResults(html: String, maxResults: Int) -> [SearchResult] {
        var results: [SearchResult] = []

        // DuckDuckGo HTML results are in <div class="result"> or <div class="results_links">
        // Each result has:
        // - <a class="result__a"> for title and URL
        // - <a class="result__snippet"> for the snippet

        // Regex pattern to find result links
        let linkPattern = #"<a\s+rel="nofollow"\s+class="result__a"\s+href="([^"]+)"[^>]*>([^<]+)</a>"#

        // Find all result links
        if let linkRegex = try? NSRegularExpression(pattern: linkPattern, options: [.dotMatchesLineSeparators]) {
            let matches = linkRegex.matches(in: html, range: NSRange(html.startIndex..., in: html))

            for match in matches.prefix(maxResults) {
                if let urlRange = Range(match.range(at: 1), in: html),
                   let titleRange = Range(match.range(at: 2), in: html) {

                    var url = String(html[urlRange])
                    let title = String(html[titleRange])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .replacingOccurrences(of: "&amp;", with: "&")
                        .replacingOccurrences(of: "&lt;", with: "<")
                        .replacingOccurrences(of: "&gt;", with: ">")
                        .replacingOccurrences(of: "&#x27;", with: "'")
                        .replacingOccurrences(of: "&quot;", with: "\"")

                    // DuckDuckGo uses redirect URLs, extract the actual URL
                    if url.contains("uddg=") {
                        if let uddgRange = url.range(of: "uddg="),
                           let decodedUrl = url[uddgRange.upperBound...].removingPercentEncoding {
                            // Extract just the URL part (up to any & if present)
                            if let ampIndex = decodedUrl.firstIndex(of: "&") {
                                url = String(decodedUrl[..<ampIndex])
                            } else {
                                url = decodedUrl
                            }
                        }
                    }

                    // Skip if URL is empty or invalid
                    guard !url.isEmpty, url.hasPrefix("http") else { continue }

                    // Try to find the corresponding snippet
                    var snippet = ""

                    // Look for snippet after this result
                    if let snippetRegex = try? NSRegularExpression(pattern: #"<a[^>]*class="result__snippet"[^>]*>([^<]+(?:<[^>]*>[^<]*)*)</a>"#, options: []) {
                        // Create NSRange from the end of the match to the end of the string
                        let searchStart = match.range.upperBound
                        let searchLength = (html as NSString).length - searchStart
                        let searchRange = NSRange(location: searchStart, length: searchLength)
                        if let snippetMatch = snippetRegex.firstMatch(in: html, range: searchRange) {
                            if let snippetRange = Range(snippetMatch.range(at: 1), in: html) {
                                snippet = String(html[snippetRange])
                                    .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                                    .replacingOccurrences(of: "&amp;", with: "&")
                                    .replacingOccurrences(of: "&lt;", with: "<")
                                    .replacingOccurrences(of: "&gt;", with: ">")
                                    .replacingOccurrences(of: "&#x27;", with: "'")
                                    .replacingOccurrences(of: "&quot;", with: "\"")
                                    .replacingOccurrences(of: "&nbsp;", with: " ")
                                    .trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                        }
                    }

                    results.append(SearchResult(
                        title: title,
                        url: url,
                        snippet: snippet,
                        displayUrl: URL(string: url)?.host,
                        publishedDate: nil
                    ))
                }
            }
        }

        // Fallback: Try a more lenient pattern if no results found
        if results.isEmpty {
            // Look for any links that look like search results
            let fallbackPattern = #"href="(https?://[^"]+)"[^>]*>([^<]{10,})</a>"#
            if let regex = try? NSRegularExpression(pattern: fallbackPattern, options: []) {
                let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))

                for match in matches.prefix(maxResults) {
                    if let urlRange = Range(match.range(at: 1), in: html),
                       let titleRange = Range(match.range(at: 2), in: html) {

                        let url = String(html[urlRange])
                        let title = String(html[titleRange])
                            .trimmingCharacters(in: .whitespacesAndNewlines)

                        // Skip DuckDuckGo internal links
                        guard !url.contains("duckduckgo.com"),
                              !title.isEmpty else { continue }

                        results.append(SearchResult(
                            title: title,
                            url: url,
                            snippet: "",
                            displayUrl: URL(string: url)?.host,
                            publishedDate: nil
                        ))
                    }
                }
            }
        }

        return results
    }

    // MARK: - Formatting

    private func formatSearchResults(_ results: [SearchResult], query: String) -> String {
        if results.isEmpty {
            return "No search results found for: \"\(query)\""
        }

        var output = "Found \(results.count) result(s) for: \"\(query)\"\n\n"

        for (index, result) in results.enumerated() {
            output += "[\(index + 1)] \(result.title)\n"
            output += "    URL: \(result.url)\n"
            if !result.snippet.isEmpty {
                output += "    \(result.snippet)\n"
            }
            output += "\n"
        }

        output += "---\nSources can be cited using the URLs above."

        return output
    }

    // MARK: - Helpers

    private func extractStringArray(_ value: Any?) -> [String] {
        if let array = value as? [String] {
            return array
        }
        if let array = value as? [Any] {
            return array.compactMap { $0 as? String }
        }
        return []
    }
}

// MARK: - Errors

enum WebSearchError: LocalizedError {
    case invalidQuery
    case searchFailed
    case parseError
    case rateLimited
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case .invalidQuery:
            return "Invalid search query"
        case .searchFailed:
            return "Search request failed"
        case .parseError:
            return "Failed to parse search results"
        case .rateLimited:
            return "Search rate limit exceeded. Try again later."
        case .networkError(let message):
            return "Network error: \(message)"
        }
    }
}
