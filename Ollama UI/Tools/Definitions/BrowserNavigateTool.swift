//
//  BrowserNavigateTool.swift
//  Ollama UI
//
//  Tool that requests the sandboxed browser to load a URL so the
//  preview pane can display the updated page.
//

import Foundation

/// Navigation tool that mirrors Manus/browser tool behavior.
/// It validates the destination URL and instructs the agent loop to
/// refresh the browser preview.
struct BrowserNavigateTool: BrowserAutomationTool {
    // MARK: - Tool Definition

    static var name: String { "browser_navigate" }

    static var description: String {
        """
        Open a URL inside the sandboxed browser so the live preview updates. \
        Always call this before describing website content. Provide a full \
        HTTP or HTTPS URL (the scheme is required).
        """
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "url",
                type: .string,
                description: "The absolute URL to load (must include http or https).",
                required: true
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Load Google home page",
                arguments: [
                    "url": AnyCodableValue("https://www.google.com")
                ],
                expectedOutput: "Navigating browser to https://www.google.com…"
            ),
            ToolExample(
                description: "Open Apple developer documentation",
                arguments: [
                    "url": AnyCodableValue("https://developer.apple.com/documentation")
                ],
                expectedOutput: "Navigating browser to https://developer.apple.com/documentation…"
            )
        ]
    }

    // MARK: - Execution

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let startTime = Date()

        guard let rawURL = arguments["url"] as? String else {
            throw ToolError.missingRequiredArgument("url")
        }

        guard let normalized = Self.normalizeURL(rawURL) else {
            return ToolResult.failure(
                error: "Invalid or unsupported URL: \(rawURL). Include http:// or https://"
            )
        }

        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()
        try await automation.navigate(to: normalized)
        let snapshot = try await automation.captureSnapshot()
        var metadata = metadata(from: snapshot)

        let message = "Navigated to \(snapshot.url)."

        return ToolResult.success(
            output: message,
            executionTime: Date().timeIntervalSince(startTime),
            metadata: metadata
        )
    }

    // MARK: - Helpers

    /// Normalize and validate user-provided URL strings.
    static func normalizeURL(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Default to https:// if no scheme provided
        let urlString: String
        if trimmed.contains("://") {
            urlString = trimmed
        } else {
            urlString = "https://\(trimmed)"
        }

        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              url.host != nil else {
            return nil
        }

        return urlString
    }
}
