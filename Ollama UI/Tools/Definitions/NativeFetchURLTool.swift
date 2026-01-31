//
//  NativeFetchURLTool.swift
//  Ollama UI
//
//  Native HTTP fetch tool - a thin HTTP client that gives the agent
//  full control over requests and raw access to responses.
//
//  Similar to Codex's fetch-url tool:
//  - Supports all HTTP methods (GET, POST, PUT, DELETE, etc.)
//  - Custom headers and request bodies
//  - Returns status, headers, body, and metadata
//  - Enforces size limits with truncation
//  - Sandbox-approved HTTP requests
//

import Foundation

/// Native HTTP fetch tool for making arbitrary HTTP requests
/// Returns structured response with status, headers, body, and metadata
struct NativeFetchURLTool: AgentTool {
    // MARK: - Tool Definition

    static var name: String { "fetch_url" }

    static var description: String {
        """
        Make an HTTP request to a URL and get the raw response. Supports all HTTP methods, \
        custom headers, and request bodies. Returns status code, response headers, body content, \
        and metadata. Use this for API calls, fetching data, or any HTTP interaction. \
        The response body is truncated if it exceeds 1MB.
        """
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "url",
                type: .string,
                description: "The URL to fetch (http or https)",
                required: true
            ),
            ToolParameter(
                name: "method",
                type: .string,
                description: "HTTP method: GET, POST, PUT, DELETE, PATCH, HEAD, OPTIONS",
                required: false,
                defaultValue: AnyCodableValue("GET")
            ),
            ToolParameter(
                name: "headers",
                type: .object,
                description: "Request headers as key-value pairs (e.g., {\"Content-Type\": \"application/json\"})",
                required: false
            ),
            ToolParameter(
                name: "body",
                type: .string,
                description: "Request body content (for POST, PUT, PATCH). Can be JSON string or plain text.",
                required: false
            ),
            ToolParameter(
                name: "timeout",
                type: .int,
                description: "Request timeout in seconds (1-60)",
                required: false,
                defaultValue: AnyCodableValue(15)
            ),
            ToolParameter(
                name: "max_bytes",
                type: .int,
                description: "Maximum response body size in bytes (default 1MB, max 10MB)",
                required: false,
                defaultValue: AnyCodableValue(1_000_000)
            ),
            ToolParameter(
                name: "follow_redirects",
                type: .bool,
                description: "Whether to follow HTTP redirects",
                required: false,
                defaultValue: AnyCodableValue(true)
            ),
            ToolParameter(
                name: "response_format",
                type: .string,
                description: "How to return body: 'text' (UTF-8 string), 'base64' (binary), 'auto' (detect)",
                required: false,
                defaultValue: AnyCodableValue("auto")
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Simple GET request",
                arguments: [
                    "url": AnyCodableValue("https://api.example.com/data")
                ],
                expectedOutput: """
                    {"status": 200, "headers": {"Content-Type": "application/json"}, \
                    "body": "{...}", "truncated": false, "bytes": 1234}
                    """
            ),
            ToolExample(
                description: "POST with JSON body",
                arguments: [
                    "url": AnyCodableValue("https://api.example.com/users"),
                    "method": AnyCodableValue("POST"),
                    "headers": AnyCodableValue(["Content-Type": "application/json"]),
                    "body": AnyCodableValue("{\"name\": \"Alice\", \"email\": \"alice@example.com\"}")
                ],
                expectedOutput: """
                    {"status": 201, "headers": {...}, "body": "{\"id\": 123, \"name\": \"Alice\"}", ...}
                    """
            ),
            ToolExample(
                description: "GET with custom headers",
                arguments: [
                    "url": AnyCodableValue("https://api.github.com/user"),
                    "headers": AnyCodableValue([
                        "Authorization": "Bearer ghp_xxx",
                        "Accept": "application/vnd.github.v3+json"
                    ])
                ],
                expectedOutput: "GitHub API response with user data"
            ),
            ToolExample(
                description: "Download binary as base64",
                arguments: [
                    "url": AnyCodableValue("https://example.com/image.png"),
                    "response_format": AnyCodableValue("base64"),
                    "max_bytes": AnyCodableValue(5_000_000)
                ],
                expectedOutput: """
                    {"status": 200, "body": "iVBORw0KGgo...", "content_type": "image/png", ...}
                    """
            )
        ]
    }

    // MARK: - HTTP Session

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        // Allow cookies for session-based APIs
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        return URLSession(configuration: config)
    }()

    // MARK: - Allowed Methods

    private static let allowedMethods = Set(["GET", "POST", "PUT", "DELETE", "PATCH", "HEAD", "OPTIONS"])

    // MARK: - Execution

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let startTime = Date()

        // Extract and validate URL
        guard let urlString = arguments["url"] as? String else {
            throw ToolError.missingRequiredArgument("url")
        }

        guard let url = URL(string: urlString) else {
            return ToolResult.failure(error: "Invalid URL: \(urlString)")
        }

        guard url.scheme == "http" || url.scheme == "https" else {
            return ToolResult.failure(error: "URL must use http or https scheme")
        }

        // Extract optional arguments
        let method = ((arguments["method"] as? String) ?? "GET").uppercased()
        let headers = extractHeaders(arguments["headers"])
        let bodyString = arguments["body"] as? String
        let timeout = TimeInterval(min(60, max(1, (arguments["timeout"] as? Int) ?? 15)))
        let maxBytes = min(10_000_000, max(1000, (arguments["max_bytes"] as? Int) ?? 1_000_000))
        let followRedirects = (arguments["follow_redirects"] as? Bool) ?? true
        let responseFormat = (arguments["response_format"] as? String) ?? "auto"

        // Validate HTTP method
        guard Self.allowedMethods.contains(method) else {
            return ToolResult.failure(
                error: "Invalid HTTP method: \(method). Allowed: \(Self.allowedMethods.sorted().joined(separator: ", "))"
            )
        }

        // Build the request
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method

        // Set headers
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        // Set default User-Agent if not provided
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue("OllamaUI/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        }

        // Set body for methods that support it
        if let bodyString = bodyString, ["POST", "PUT", "PATCH"].contains(method) {
            request.httpBody = bodyString.data(using: .utf8)

            // Set Content-Type if not already set
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                // Try to detect JSON
                if bodyString.trimmingCharacters(in: .whitespaces).hasPrefix("{") ||
                   bodyString.trimmingCharacters(in: .whitespaces).hasPrefix("[") {
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                } else {
                    request.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
                }
            }
        }

        do {
            // Create a custom delegate to handle redirects if needed
            let delegate = followRedirects ? nil : NoRedirectDelegate()

            let (data, response) = try await Self.session.data(for: request, delegate: delegate)

            guard let httpResponse = response as? HTTPURLResponse else {
                return ToolResult.failure(error: "Invalid response type")
            }

            let executionTime = Date().timeIntervalSince(startTime)

            // Check if response was truncated
            let truncated = data.count > maxBytes
            let finalData = truncated ? data.prefix(maxBytes) : data

            // Determine response format
            let contentType = httpResponse.value(forHTTPHeaderField: "Content-Type") ?? ""
            let format = determineFormat(responseFormat, contentType: contentType, data: Data(finalData))

            // Format the body
            let (bodyOutput, encoding) = formatBody(Data(finalData), format: format, contentType: contentType)

            // Build response headers dictionary
            var responseHeaders: [String: String] = [:]
            for (key, value) in httpResponse.allHeaderFields {
                if let keyStr = key as? String, let valStr = value as? String {
                    responseHeaders[keyStr] = valStr
                }
            }

            // Build the response object
            let responseObject: [String: Any] = [
                "status": httpResponse.statusCode,
                "status_text": HTTPURLResponse.localizedString(forStatusCode: httpResponse.statusCode),
                "headers": responseHeaders,
                "body": bodyOutput,
                "encoding": encoding,
                "content_type": contentType,
                "bytes": data.count,
                "truncated": truncated,
                "url": httpResponse.url?.absoluteString ?? urlString
            ]

            // Format as JSON for the LLM
            let jsonData = try JSONSerialization.data(withJSONObject: responseObject, options: [.prettyPrinted, .sortedKeys])
            let jsonString = String(data: jsonData, encoding: .utf8) ?? "{}"

            return ToolResult.success(
                output: jsonString,
                executionTime: executionTime,
                metadata: [
                    "status_code": AnyCodableValue(httpResponse.statusCode),
                    "bytes": AnyCodableValue(data.count),
                    "truncated": AnyCodableValue(truncated),
                    "content_type": AnyCodableValue(contentType)
                ]
            )

        } catch let error as URLError {
            let executionTime = Date().timeIntervalSince(startTime)
            let errorMessage: String

            switch error.code {
            case .timedOut:
                errorMessage = "Request timed out after \(Int(timeout)) seconds"
            case .cannotFindHost:
                errorMessage = "Cannot find host: \(url.host ?? urlString)"
            case .cannotConnectToHost:
                errorMessage = "Cannot connect to host: \(url.host ?? urlString)"
            case .networkConnectionLost:
                errorMessage = "Network connection lost"
            case .notConnectedToInternet:
                errorMessage = "Not connected to internet"
            case .secureConnectionFailed:
                errorMessage = "SSL/TLS connection failed"
            case .serverCertificateUntrusted:
                errorMessage = "Server certificate is untrusted"
            default:
                errorMessage = "Network error: \(error.localizedDescription)"
            }

            return ToolResult.failure(error: errorMessage, executionTime: executionTime)

        } catch {
            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.failure(from: error, executionTime: executionTime)
        }
    }

    // MARK: - Helpers

    private func extractHeaders(_ value: Any?) -> [String: String] {
        if let dict = value as? [String: String] {
            return dict
        }
        if let dict = value as? [String: Any] {
            var result: [String: String] = [:]
            for (key, val) in dict {
                if let strVal = val as? String {
                    result[key] = strVal
                } else {
                    result[key] = String(describing: val)
                }
            }
            return result
        }
        return [:]
    }

    private func determineFormat(_ requested: String, contentType: String, data: Data) -> ResponseFormat {
        switch requested.lowercased() {
        case "text":
            return .text
        case "base64":
            return .base64
        case "auto":
            // Check if content appears to be text
            let textTypes = ["text/", "application/json", "application/xml", "application/javascript",
                           "application/x-www-form-urlencoded", "+json", "+xml"]
            let isTextType = textTypes.contains { contentType.lowercased().contains($0) }

            if isTextType {
                return .text
            }

            // Check if data is valid UTF-8
            if String(data: data, encoding: .utf8) != nil {
                // Check for binary indicators
                let sampleSize = min(data.count, 1000)
                let sample = data.prefix(sampleSize)
                let nullCount = sample.filter { $0 == 0 }.count
                if nullCount == 0 || Double(nullCount) / Double(sampleSize) < 0.01 {
                    return .text
                }
            }

            return .base64
        default:
            return .text
        }
    }

    private enum ResponseFormat {
        case text
        case base64
    }

    private func formatBody(_ data: Data, format: ResponseFormat, contentType: String) -> (String, String) {
        switch format {
        case .text:
            if let text = String(data: data, encoding: .utf8) {
                return (text, "utf-8")
            } else if let text = String(data: data, encoding: .isoLatin1) {
                return (text, "iso-8859-1")
            } else {
                // Fall back to base64
                return (data.base64EncodedString(), "base64")
            }
        case .base64:
            return (data.base64EncodedString(), "base64")
        }
    }
}

// MARK: - No Redirect Delegate

/// URLSession delegate that prevents automatic redirect following
private class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Return nil to prevent redirect
        completionHandler(nil)
    }
}
