//
//  LoadURLTool.swift
//  Ollama UI
//
//  Tool for fetching URL content from the Docker container
//

import Foundation

/// Tool for fetching URL content
/// Fetches URL content via the Docker container's network
struct LoadURLTool: AgentTool {
    // MARK: - Tool Definition

    static var name: String { "load_url" }

    static var description: String {
        "Fetch content from a URL. Supports HTTP/HTTPS. Returns the document content in the specified format (text, html, or markdown)."
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "url",
                type: .string,
                description: "URL to fetch (http or https)",
                required: true
            ),
            ToolParameter(
                name: "format",
                type: .string,
                description: "Output format: 'text' (plain text), 'html' (raw HTML), or 'markdown'",
                required: false,
                defaultValue: AnyCodableValue("text")
            ),
            ToolParameter(
                name: "timeout",
                type: .int,
                description: "Request timeout in seconds",
                required: false,
                defaultValue: AnyCodableValue(30)
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Fetch page as text",
                arguments: ["url": AnyCodableValue("https://example.com")],
                expectedOutput: "Example Domain\n\nThis domain is for use in illustrative examples..."
            ),
            ToolExample(
                description: "Fetch as markdown",
                arguments: [
                    "url": AnyCodableValue("https://docs.swift.org"),
                    "format": AnyCodableValue("markdown")
                ],
                expectedOutput: "# Swift Documentation\n\n## Getting Started\n..."
            ),
            ToolExample(
                description: "Quick fetch with timeout",
                arguments: [
                    "url": AnyCodableValue("https://api.example.com/data"),
                    "timeout": AnyCodableValue(10)
                ],
                expectedOutput: "{\"status\": \"ok\", \"data\": [...]}"
            )
        ]
    }

    // MARK: - Execution

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let startTime = Date()

        // Extract arguments
        guard let urlString = arguments["url"] as? String else {
            throw ToolError.missingRequiredArgument("url")
        }

        let format = (arguments["format"] as? String) ?? "text"
        let timeout = (arguments["timeout"] as? Int) ?? 30

        // Validate URL
        guard let url = URL(string: urlString) else {
            return ToolResult.failure(error: "Invalid URL: \(urlString)")
        }

        guard url.scheme == "http" || url.scheme == "https" else {
            return ToolResult.failure(error: "URL must use http or https scheme")
        }

        // Validate format
        guard ["text", "html", "markdown"].contains(format) else {
            return ToolResult.failure(error: "Invalid format: \(format). Must be 'text', 'html', or 'markdown'")
        }

        // Build the curl command to execute in container
        // Use curl with appropriate options
        var command = "curl -sL --max-time \(timeout) '\(urlString)'"

        // Add processing based on format
        switch format {
        case "text":
            // Strip HTML tags and decode entities for plain text
            command += " | sed 's/<[^>]*>//g' | sed 's/&nbsp;/ /g' | sed 's/&amp;/\\&/g' | sed 's/&lt;/</g' | sed 's/&gt;/>/g' | sed 's/&quot;/\"/g'"
        case "markdown":
            // Use simple HTML to markdown conversion
            // This is a basic conversion - in production you might want a proper converter
            command += " | sed 's/<h1[^>]*>/# /g' | sed 's/<\\/h1>//g'"
            command += " | sed 's/<h2[^>]*>/## /g' | sed 's/<\\/h2>//g'"
            command += " | sed 's/<h3[^>]*>/### /g' | sed 's/<\\/h3>//g'"
            command += " | sed 's/<p[^>]*>/\\n/g' | sed 's/<\\/p>/\\n/g'"
            command += " | sed 's/<br[^>]*>/\\n/g'"
            command += " | sed 's/<li[^>]*>/- /g' | sed 's/<\\/li>//g'"
            command += " | sed 's/<strong[^>]*>/**/g' | sed 's/<\\/strong>/**/g'"
            command += " | sed 's/<em[^>]*>/*/g' | sed 's/<\\/em>/*/g'"
            command += " | sed 's/<a[^>]*href=\"\\([^\"]*\\)\"[^>]*>/[/g' | sed 's/<\\/a>/](\\1)/g'"
            command += " | sed 's/<[^>]*>//g'"
        case "html":
            // Return raw HTML
            break
        default:
            break
        }

        do {
            let output = try await dockerManager.execShellCommandString(command)
            let executionTime = Date().timeIntervalSince(startTime)

            // Check for common error patterns
            if output.contains("Could not resolve host") {
                return ToolResult.failure(
                    error: "Could not resolve host: \(url.host ?? urlString)",
                    executionTime: executionTime
                )
            }

            if output.contains("Connection refused") {
                return ToolResult.failure(
                    error: "Connection refused: \(urlString)",
                    executionTime: executionTime
                )
            }

            if output.contains("Connection timed out") || output.contains("Operation timed out") {
                return ToolResult.failure(
                    error: "Connection timed out after \(timeout) seconds",
                    executionTime: executionTime
                )
            }

            // Clean up the output
            let cleanedOutput = output
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\\n\\n\\n+", with: "\n\n", options: .regularExpression)

            return ToolResult.success(
                output: cleanedOutput,
                executionTime: executionTime,
                metadata: [
                    "url": AnyCodableValue(urlString),
                    "format": AnyCodableValue(format),
                    "timeout": AnyCodableValue(timeout)
                ]
            )

        } catch {
            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.failure(from: error, executionTime: executionTime)
        }
    }
}
