//
//  GitHubSearchTool.swift
//  Ollama UI
//
//  GitHub repository search tool using browser automation
//  Returns structured repository data with stars, forks, descriptions
//

import Foundation

// MARK: - GitHub Search Tool

struct GitHubSearchTool: BrowserAutomationTool {
    static var name: String { "github_search" }

    static var description: String {
        """
        Search GitHub repositories and return structured results with repo names,
        star counts, fork counts, descriptions, and URLs.

        USE THIS FOR:
        - Finding GitHub repositories ("find top React repos")
        - Discovering open source libraries ("best Python ML libraries")
        - Exploring projects by language or popularity

        DO NOT USE FOR:
        - General web search (use web_search instead)
        - AI-summarized research (use perplexity_search instead)

        The tool uses browser automation to navigate GitHub and extract actual
        repository data (not blog posts about repos).
        """
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "query",
                type: .string,
                description: "The search query (e.g., 'machine learning', 'react framework', 'data processing')",
                required: true
            ),
            ToolParameter(
                name: "language",
                type: .string,
                description: "Filter by programming language (e.g., 'python', 'javascript', 'rust', 'go')",
                required: false
            ),
            ToolParameter(
                name: "min_stars",
                type: .int,
                description: "Minimum star count threshold (e.g., 1000 for popular repos, 100 for trending)",
                required: false
            ),
            ToolParameter(
                name: "sort",
                type: .string,
                description: "Sort order: 'stars' (default), 'forks', 'helpful-issues', 'updated'",
                required: false
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Find top React repositories",
                arguments: [
                    "query": AnyCodableValue("react"),
                    "language": AnyCodableValue("typescript"),
                    "min_stars": AnyCodableValue(1000)
                ],
                expectedOutput: "Returns a list of popular React repositories with TypeScript, sorted by stars."
            ),
            ToolExample(
                description: "Search for machine learning libraries",
                arguments: [
                    "query": AnyCodableValue("machine learning"),
                    "language": AnyCodableValue("python"),
                    "min_stars": AnyCodableValue(5000)
                ],
                expectedOutput: "Returns popular Python ML libraries like tensorflow, pytorch, scikit-learn."
            ),
            ToolExample(
                description: "Find recently updated Rust projects",
                arguments: [
                    "query": AnyCodableValue("web framework"),
                    "language": AnyCodableValue("rust"),
                    "sort": AnyCodableValue("updated")
                ],
                expectedOutput: "Returns recently updated Rust web frameworks."
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let startTime = Date()

        guard let query = arguments["query"] as? String else {
            throw ToolError.missingRequiredArgument("query")
        }

        let language = arguments["language"] as? String
        let minStars = arguments["min_stars"] as? Int
        let sort = arguments["sort"] as? String ?? "stars"

        // Build GitHub search URL
        var searchParts = [query]

        if let lang = language {
            searchParts.append("language:\(lang)")
        }

        if let stars = minStars {
            searchParts.append("stars:>\(stars)")
        }

        let searchQuery = searchParts.joined(separator: "+")
        let encodedQuery = searchQuery.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? searchQuery
        let githubURL = "https://github.com/search?q=\(encodedQuery)&type=repositories&s=\(sort)&o=desc"

        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()

        // Navigate to GitHub search results
        try await automation.navigate(to: githubURL)

        // Wait for page to load
        try await Task.sleep(nanoseconds: 1_500_000_000) // 1.5 seconds

        // Extract repository data from the page
        // Note: Script must use explicit 'return' for the executeJavaScript wrapper
        let extractScript = #"""
        var repos = [];

        // GitHub uses different container classes, try multiple selectors
        var repoSelectors = [
            '[data-testid="results-list"] > li',
            '.repo-list-item',
            'li[aria-level="3"]',
            '.search-title'
        ];

        var repoElements = [];

        // Try to find repo elements using different selectors
        for (var i = 0; i < repoSelectors.length; i++) {
            repoElements = Array.from(document.querySelectorAll(repoSelectors[i]));
            if (repoElements.length > 0) break;
        }

        // If no specific repo elements found, try parsing from the entire page
        if (repoElements.length === 0) {
            var allLinks = Array.from(document.querySelectorAll('a[href*="/"]'));
            var repoLinks = allLinks.filter(function(a) {
                var href = a.getAttribute('href');
                return href && href.match(/^[/][^/]+[/][^/]+$/) && !href.includes('.');
            });

            // Dedupe by href
            var seen = {};
            repoElements = repoLinks.filter(function(a) {
                var href = a.getAttribute('href');
                if (seen[href]) return false;
                seen[href] = true;
                return true;
            }).slice(0, 10);
        }

        // Extract data from each repo element
        var limit = Math.min(repoElements.length, 10);
        for (var j = 0; j < limit; j++) {
            var el = repoElements[j];
            try {
                var linkEl = el.querySelector('a[href*="/"]') || el;
                if (!linkEl || !linkEl.href) continue;

                var href = linkEl.href;
                if (!href.match(/github\.com\/[^\/]+\/[^\/]+/)) continue;

                var urlParts = href.replace('https://github.com/', '').replace('http://github.com/', '').split('/');
                if (urlParts.length < 2) continue;

                var owner = urlParts[0];
                var repoName = urlParts[1].split('/')[0];
                var fullName = owner + '/' + repoName;

                var description = '';
                var descSelectors = ['[data-testid="repo-description"]', '.repo-description', 'p', 'div'];

                for (var k = 0; k < descSelectors.length; k++) {
                    var descEl = el.querySelector(descSelectors[k]);
                    if (descEl && descEl.textContent && descEl.textContent.length > 20) {
                        description = descEl.textContent.trim().substring(0, 200);
                        break;
                    }
                }

                var stars = 'N/A';
                var forks = 'N/A';
                var lang = '';

                var metadataText = el.textContent || '';

                var starMatch = metadataText.match(/([0-9,]+[kK]?|[0-9]+)\s*(stars?|⭐)/i);
                if (starMatch) stars = starMatch[1];

                var forkMatch = metadataText.match(/([0-9,]+[kK]?|[0-9]+)\s*(forks?|🔱)/i);
                if (forkMatch) forks = forkMatch[1];

                var langMatch = metadataText.match(/([A-Z][a-zA-Z+#]+)\s*[0-9,]+[kK]?\s*(stars?|⭐)/);
                if (langMatch) lang = langMatch[1];

                repos.push({
                    name: fullName,
                    url: href.split('/')[0] + '//' + href.split('/').slice(2).join('/').split('?')[0],
                    description: description || 'No description available',
                    stars: stars,
                    forks: forks,
                    language: lang
                });
            } catch (e) {
                continue;
            }
        }

        return {
            repos: repos,
            count: repos.length,
            searchUrl: window.location.href
        };
        """#

        let (_, details) = try await automation.executeJavaScript(extractScript)

        // Result is nested under "result" key due to executeJavaScript wrapper
        let resultDict = details["result"] as? [String: Any] ?? details
        guard let reposData = resultDict["repos"] as? [[String: Any]] else {
            // If extraction failed, capture page for user to see
            let snapshot = try await automation.captureSnapshot()
            return ToolResult.success(
                output: """
                GitHub search for: "\(query)"\(language != nil ? " (language: \(language!))" : "")\(minStars != nil ? " (stars: >\(minStars!))" : "")

                Navigate to: \(githubURL)

                Could not automatically extract repo data. The browser has navigated to GitHub.
                Use browser_view to see the results page.

                Page title: \(snapshot.title)
                """,
                executionTime: Date().timeIntervalSince(startTime),
                metadata: [
                    "url": AnyCodableValue(githubURL),
                    "query": AnyCodableValue(query)
                ]
            )
        }

        // Format the results
        var output = "GitHub search results for: \"\(query)\""
        if let lang = language {
            output += " (language: \(lang))"
        }
        if let stars = minStars {
            output += " (stars: >\(stars))"
        }
        output += "\nFound \(reposData.count) repositories\n\n"

        for (index, repo) in reposData.enumerated() {
            let name = repo["name"] as? String ?? "Unknown"
            let url = repo["url"] as? String ?? ""
            let description = repo["description"] as? String ?? "No description"
            let stars = repo["stars"] as? String ?? "N/A"
            let forks = repo["forks"] as? String ?? "N/A"
            let lang = repo["language"] as? String ?? ""

            output += "\(index + 1). **\(name)**\n"
            output += "   URL: \(url)\n"
            output += "   ⭐ \(stars) | 🔱 \(forks)\(lang.isEmpty ? "" : " | 📝 \(lang)")\n"
            output += "   \(description)\n\n"
        }

        if reposData.isEmpty {
            output += "\nNo repositories found. Try:\n"
            output += "- Using a more general search query\n"
            output += "- Reducing the minimum star count\n"
            output += "- Removing the language filter\n"
        }

        var metadata: [String: AnyCodableValue] = [
            "url": AnyCodableValue(githubURL),
            "query": AnyCodableValue(query),
            "result_count": AnyCodableValue(reposData.count)
        ]

        if let language = language {
            metadata["language"] = AnyCodableValue(language)
        }
        if let minStars = minStars {
            metadata["min_stars"] = AnyCodableValue(minStars)
        }

        return ToolResult.success(
            output: output,
            executionTime: Date().timeIntervalSince(startTime),
            metadata: metadata
        )
    }
}
