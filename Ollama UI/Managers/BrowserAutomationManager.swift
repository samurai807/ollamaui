//
//  BrowserAutomationManager.swift
//  Ollama UI
//
//  Lightweight DevTools automation layer for the sandboxed browser.
//

import Foundation
import AppKit
import CryptoKit

/// Result of capturing a browser snapshot (HTML/text/screenshot/element descriptors)
struct BrowserSnapshot {
    struct Element: Codable {
        let index: Int
        let tag: String
        let label: String
        let text: String?
        let ariaLabel: String?
        let role: String?
        let name: String?
        let placeholder: String?
        let x: Double
        let y: Double
        let width: Double
        let height: Double
    }

    struct Landmark: Codable {
        let type: String
        let text: String
    }

    let url: String
    let title: String
    let textPreview: String
    /// Markdown-formatted semantic content extracted from the page (headings, paragraphs, lists, etc.)
    let structuredContent: String
    /// Sanitized DOM snapshot (post-hydration) for blueprint generation
    let sanitizedDOM: String
    let domHash: String
    let elements: [Element]
    let landmarks: [Landmark]
    let screenshotData: Data?
}

/// High-level action result returned from interaction helpers
struct BrowserActionResult {
    let description: String
    let details: [String: Any]
    let screenshotData: Data?
}

/// Error domain for browser automation
enum BrowserAutomationError: LocalizedError {
    case browserlessUnavailable
    case websocketUnavailable
    case invalidResponse(String)
    case sessionMissing
    case requestFailed(String)
    case disconnected
    case timeout(String)

    var errorDescription: String? {
        switch self {
        case .browserlessUnavailable:
            return "Browser sandbox endpoint unavailable."
        case .websocketUnavailable:
            return "Unable to establish websocket connection to browser sandbox."
        case .invalidResponse(let reason):
            return "Invalid response from browser: \(reason)"
        case .sessionMissing:
            return "Browser session missing. Reconnect to the sandbox."
        case .requestFailed(let message):
            return "Browser request failed: \(message)"
        case .disconnected:
            return "Browser automation disconnected."
        case .timeout(let message):
            return "Browser operation timed out: \(message)"
        }
    }
}

/// Handles low-level DevTools interaction with browserless/chrome.
@MainActor
final class BrowserAutomationManager: ObservableObject, BrowserAutomationProtocol {
    // Legacy alias for backward compatibility
    typealias State = BrowserAutomationState

    @Published private(set) var state: BrowserAutomationState = .idle

    private let baseURLProvider: () -> URL?
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var nextMessageId: Int = 1
    private var pendingContinuations: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private var sessionId: String?
    private var targetId: String?
    private var urlSession: URLSession = URLSession(configuration: .default)
    private var isConsoleHooked: Bool = false
    private var lastSnapshot: BrowserSnapshot?
    private var pageLoadContinuation: CheckedContinuation<Void, Never>?

    init(baseURLProvider: @escaping () -> URL?) {
        self.baseURLProvider = baseURLProvider
    }

    private func completePageLoadContinuation() {
        guard let continuation = pageLoadContinuation else { return }
        pageLoadContinuation = nil
        continuation.resume()
    }

    // MARK: - Connection Lifecycle

    func ensureConnected() async throws {
        if case .connected = state { return }
        guard state != .connecting else { return }
        guard let baseURL = baseURLProvider() else {
            throw BrowserAutomationError.browserlessUnavailable
        }
        try await connect(to: baseURL)
    }

    func disconnect() {
        receiveTask?.cancel()
        receiveTask = nil
        webSocketTask?.cancel()
        webSocketTask = nil
        sessionId = nil
        targetId = nil
        state = .idle
        isConsoleHooked = false
        completePageLoadContinuation()
    }

    private func connect(to baseURL: URL) async throws {
        state = .connecting

        let versionURL = baseURL.appendingPathComponent("json/version")
        let (data, _) = try await urlSession.data(from: versionURL)

        guard
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let wsString = json["webSocketDebuggerUrl"] as? String,
            let wsURL = URL(string: wsString)
        else {
            state = .error("Unable to parse browserless version payload.")
            throw BrowserAutomationError.invalidResponse("Missing debugger URL")
        }

        let task = urlSession.webSocketTask(with: wsURL)
        webSocketTask = task
        task.resume()
        startReceiveLoop()

        // Create isolated target + session
        let createResult = try await sendBrowserCommand(method: "Target.createTarget", params: [
            "url": "about:blank"
        ])
        guard let newTargetId = createResult["targetId"] as? String else {
            throw BrowserAutomationError.invalidResponse("Missing targetId")
        }
        targetId = newTargetId

        let attachResult = try await sendBrowserCommand(method: "Target.attachToTarget", params: [
            "targetId": newTargetId,
            "flatten": true
        ])
        guard let newSessionId = attachResult["sessionId"] as? String else {
            throw BrowserAutomationError.invalidResponse("Missing sessionId")
        }
        sessionId = newSessionId

        _ = try await sendCommand(method: "Page.enable")
        _ = try await sendCommand(method: "Runtime.enable")
        _ = try await sendCommand(method: "DOM.enable")
        _ = try await sendCommand(method: "Log.enable")
        _ = try await sendCommand(method: "Network.enable")

        state = .connected
    }

    // MARK: - Command Helpers

    private func startReceiveLoop() {
        receiveTask?.cancel()

        receiveTask = Task { [weak self] in
            guard let self else { return }

            while let task = await MainActor.run(body: { self.webSocketTask }) {
                do {
                    let message = try await task.receive()
                    await MainActor.run {
                        switch message {
                        case .data(let data):
                            self.handleMessageData(data)
                        case .string(let text):
                            self.handleMessageData(Data(text.utf8))
                        @unknown default:
                            break
                        }
                    }
                } catch {
                    if !Task.isCancelled {
                        await MainActor.run {
                            self.state = .error(error.localizedDescription)
                        }
                    }
                    break
                }
            }
        }
    }

    private func handleMessageData(_ data: Data) {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return
        }

        if let identifier = json["id"] as? Int,
           let continuation = pendingContinuations.removeValue(forKey: identifier) {
            // Check for CDP error response first
            if let error = json["error"] as? [String: Any],
               let message = error["message"] as? String {
                // Return a structured error that can be detected in evaluateExpression
                continuation.resume(returning: ["__cdp_error__": true, "message": message])
            } else if let result = json["result"] as? [String: Any] {
                continuation.resume(returning: result)
            } else {
                continuation.resume(returning: json)
            }
            return
        }

        // Handle Page.loadEventFired for navigation completion
        if let method = json["method"] as? String {
            if method == "Page.loadEventFired" {
                completePageLoadContinuation()
            } else if method == "Runtime.consoleAPICalled" && !isConsoleHooked {
                // No-op, console hooking done through injected script
            }
        }
    }

    private func sendBrowserCommand(method: String, params: [String: Any] = [:], sessionId: String? = nil) async throws -> [String: Any] {
        guard let task = webSocketTask else {
            throw BrowserAutomationError.disconnected
        }

        let commandId = nextMessageId
        nextMessageId += 1

        var payload: [String: Any] = [
            "id": commandId,
            "method": method
        ]

        if !params.isEmpty {
            payload["params"] = params
        }

        if let sessionId {
            payload["sessionId"] = sessionId
        }

        return try await withCheckedThrowingContinuation { continuation in
            pendingContinuations[commandId] = continuation

            guard
                let data = try? JSONSerialization.data(withJSONObject: payload),
                let jsonString = String(data: data, encoding: .utf8)
            else {
                pendingContinuations.removeValue(forKey: commandId)
                continuation.resume(throwing: BrowserAutomationError.invalidResponse("Unable to encode command"))
                return
            }

            // Chrome DevTools expects text frames, binary frames cause the browserless proxy
            // to close the socket immediately with "Socket is not connected".
            task.send(.string(jsonString)) { error in
                if let error {
                    Task { @MainActor in
                        self.pendingContinuations.removeValue(forKey: commandId)
                    }
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func sendCommand(method: String, params: [String: Any] = [:]) async throws -> [String: Any] {
        guard let sessionId else {
            throw BrowserAutomationError.sessionMissing
        }
        return try await sendBrowserCommand(method: method, params: params, sessionId: sessionId)
    }

    // MARK: - Navigation & Snapshot

    /// Navigate to a URL, waiting for page load event (with timeout fallback)
    /// - Parameters:
    ///   - url: The URL to navigate to
    ///   - timeout: Maximum time to wait for page load (default 5s)
    func navigate(to url: String, timeout: TimeInterval = 5.0) async throws {
        try await ensureConnected()

        isConsoleHooked = false

        // Send navigate command
        _ = try await sendCommand(method: "Page.navigate", params: ["url": url])

        // Wait for page load event with timeout using actor-safe pattern
        await waitForPageLoad(timeout: timeout)

        // Small buffer for rendering (50ms)
        try? await Task.sleep(nanoseconds: 50_000_000)
        try await hookConsoleCapture()
    }

    /// Wait for page load event with timeout - handles continuation lifecycle safely
    private func waitForPageLoad(timeout: TimeInterval) async {
        // Use a task-local flag to track if we've already resumed
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            // Store continuation for Page.loadEventFired handler
            self.pageLoadContinuation = continuation

            // Start timeout task
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                // Only resume if continuation hasn't been consumed yet
                guard let self = self, self.pageLoadContinuation != nil else { return }
                self.pageLoadContinuation = nil
                continuation.resume()
            }
        }
    }

    func captureSnapshot(limitElements: Int = 30, contentLimit: Int = 5000) async throws -> BrowserSnapshot {
        try await ensureConnected()

        let domLimit = 20_000
        let screenshotData = try await captureScreenshot()
        let info = try await evaluateExpression(
            expression: BrowserAutomationManager.elementExtractionScript(
                elementLimit: limitElements,
                domLimit: domLimit
            )
        )

        // Extract structured content in markdown format
        let structuredContentResult = try? await evaluateExpression(expression: BrowserAutomationManager.structuredContentScript(limit: contentLimit))
        let structuredContent = (structuredContentResult as? String) ?? ""

        guard
            let dict = info as? [String: Any],
            let url = dict["url"] as? String,
            let title = dict["title"] as? String,
            let text = dict["text"] as? String,
            let rawElements = dict["elements"] as? [[String: Any]]
        else {
            throw BrowserAutomationError.invalidResponse("Invalid snapshot payload")
        }

        let sanitizedDOM = (dict["sanitizedDOM"] as? String) ?? ""
        let domHash = BrowserAutomationManager.hashForDOM(sanitizedDOM)
        let rawLandmarks = dict["landmarks"] as? [[String: Any]] ?? []

        let elements: [BrowserSnapshot.Element] = rawElements.compactMap { item in
            guard
                let index = item["index"] as? Int,
                let tag = item["tag"] as? String,
                let label = item["label"] as? String,
                let rect = item["rect"] as? [String: Any],
                let x = rect["x"] as? Double,
                let y = rect["y"] as? Double,
                let width = rect["width"] as? Double,
                let height = rect["height"] as? Double
            else {
                return nil
            }
            let text = item["text"] as? String
            let ariaLabel = item["ariaLabel"] as? String
            let role = item["role"] as? String
            let name = item["name"] as? String
            let placeholder = item["placeholder"] as? String

            return BrowserSnapshot.Element(
                index: index,
                tag: tag,
                label: label,
                text: text,
                ariaLabel: ariaLabel,
                role: role,
                name: name,
                placeholder: placeholder,
                x: x,
                y: y,
                width: width,
                height: height
            )
        }

        let landmarks: [BrowserSnapshot.Landmark] = rawLandmarks.compactMap { item in
            guard
                let type = item["type"] as? String,
                let text = item["text"] as? String
            else {
                return nil
            }
            return BrowserSnapshot.Landmark(type: type, text: text)
        }

        let snapshot = BrowserSnapshot(
            url: url,
            title: title,
            textPreview: text,
            structuredContent: structuredContent,
            sanitizedDOM: sanitizedDOM,
            domHash: domHash,
            elements: elements,
            landmarks: landmarks,
            screenshotData: screenshotData
        )
        lastSnapshot = snapshot
        return snapshot
    }

    private func captureScreenshot() async throws -> Data? {
        guard state == .connected else { return nil }
        let result = try await sendCommand(method: "Page.captureScreenshot", params: [
            "format": "png",
            "captureBeyondViewport": false,
            "fromSurface": true
        ])
        guard let base64 = result["data"] as? String,
              let data = Data(base64Encoded: base64) else {
            return nil
        }
        return data
    }

    func captureScreenshotOnly() async throws -> Data? {
        try await ensureConnected()
        return try await captureScreenshot()
    }

    // MARK: - Actions

    func clickElement(index: Int?, x: Double?, y: Double?) async throws -> BrowserActionResult {
        try await ensureConnected()
        let script = BrowserAutomationManager.actionScript(action: "click", index: index, x: x, y: y)
        let result = try await evaluateExpression(expression: script)
        let description = BrowserAutomationManager.parseActionDescription(from: result) ?? "Clicked target element."
        let screenshot = try await captureScreenshot()
        return BrowserActionResult(description: description, details: result as? [String: Any] ?? [:], screenshotData: screenshot)
    }

    func inputText(index: Int?, x: Double?, y: Double?, text: String, pressEnter: Bool) async throws -> BrowserActionResult {
        try await ensureConnected()
        let script = BrowserAutomationManager.inputScript(index: index, x: x, y: y, text: text, pressEnter: pressEnter)
        let result = try await evaluateExpression(expression: script)
        let description = BrowserAutomationManager.parseActionDescription(from: result) ?? "Updated field text."
        let screenshot = try await captureScreenshot()
        return BrowserActionResult(description: description, details: result as? [String: Any] ?? [:], screenshotData: screenshot)
    }

    func moveMouse(x: Double, y: Double) async throws -> BrowserActionResult {
        try await ensureConnected()
        let script = """
        (function() {
            window.scrollTo(Math.max(0, \(x) - window.innerWidth / 2), Math.max(0, \(y) - window.innerHeight / 2));
            return { success: true, description: "Moved simulated cursor to (\(x), \(y))." };
        })();
        """
        let result = try await evaluateExpression(expression: script)
        let screenshot = try await captureScreenshot()
        return BrowserActionResult(description: BrowserAutomationManager.parseActionDescription(from: result) ?? "Moved mouse.", details: result as? [String: Any] ?? [:], screenshotData: screenshot)
    }

    func scroll(direction: String, jumpToEdge: Bool) async throws -> BrowserActionResult {
        try await ensureConnected()
        let script = """
        (function() {
            var behavior = 'auto';
            if (\(jumpToEdge ? "true" : "false")) {
                window.scrollTo({
                    top: \(direction == "down" ? "document.body.scrollHeight" : "0"),
                    behavior: behavior
                });
            } else {
                window.scrollBy({ top: \(direction == "down" ? "window.innerHeight" : "-window.innerHeight"), left: 0, behavior: behavior });
            }
            return { success: true, description: "Scrolled \(direction)." };
        })();
        """
        let result = try await evaluateExpression(expression: script)
        let screenshot = try await captureScreenshot()
        return BrowserActionResult(description: BrowserAutomationManager.parseActionDescription(from: result) ?? "Scrolled \(direction).", details: result as? [String: Any] ?? [:], screenshotData: screenshot)
    }

    func pressKey(_ key: String) async throws -> BrowserActionResult {
        try await ensureConnected()
        let script = """
        (function() {
            var parts = "\(key)".split('+');
            var keyName = parts.pop();
            var eventInit = {
                key: keyName,
                code: keyName,
                bubbles: true,
                cancelable: true,
                composed: true,
                ctrlKey: parts.indexOf('Control') >= 0,
                metaKey: parts.indexOf('Meta') >= 0 || parts.indexOf('Command') >= 0,
                altKey: parts.indexOf('Alt') >= 0,
                shiftKey: parts.indexOf('Shift') >= 0
            };
            var target = document.activeElement || document.body;
            var types = ['keydown', 'keypress', 'keyup'];
            for (var i = 0; i < types.length; i++) {
                target.dispatchEvent(new KeyboardEvent(types[i], eventInit));
            }
            return { success: true, description: "Pressed key \(key)." };
        })();
        """
        let result = try await evaluateExpression(expression: script)
        let screenshot = try await captureScreenshot()
        return BrowserActionResult(description: BrowserAutomationManager.parseActionDescription(from: result) ?? "Pressed \(key).", details: result as? [String: Any] ?? [:], screenshotData: screenshot)
    }

    func selectOption(index: Int, option: Int) async throws -> BrowserActionResult {
        try await ensureConnected()
        let script = """
        (function() {
            var options = Array.from(document.querySelectorAll('select'));
            var dropdown = options[\(index)];
            if (!dropdown) {
                return { success: false, description: "Dropdown index not found." };
            }
            dropdown.selectedIndex = \(option);
            dropdown.dispatchEvent(new Event('change', { bubbles: true }));
            return { success: true, description: "Selected option \(option) on dropdown \(index)." };
        })();
        """
        let result = try await evaluateExpression(expression: script)
        let screenshot = try await captureScreenshot()
        return BrowserActionResult(description: BrowserAutomationManager.parseActionDescription(from: result) ?? "Updated dropdown.", details: result as? [String: Any] ?? [:], screenshotData: screenshot)
    }

    func executeJavaScript(_ source: String) async throws -> (String, [String: Any]) {
        try await ensureConnected()

        // Wrap the source code in an async function to capture return values
        // Source code should use 'return' to return values, e.g., 'return { key: value }'
        // or end with a return statement after variable declarations
        let wrappedSource = """
        (async function() {
            try {
                var __result = await (async function() {
                    return \(source)
                })();
                return { success: true, result: __result };
            } catch (error) {
                return { success: false, error: String(error) };
            }
        })();
        """

        // Log the source for debugging
        let logPath = "/tmp/parity-js-exec.log"
        let logText = "=== executeJavaScript ===\nSource:\n\(source)\n\nWrapped:\n\(wrappedSource)\n\n"
        if let handle = FileHandle(forWritingAtPath: logPath) {
            handle.seekToEndOfFile()
            handle.write(logText.data(using: .utf8)!)
            handle.closeFile()
        } else {
            FileManager.default.createFile(atPath: logPath, contents: logText.data(using: .utf8))
        }

        let output = try await evaluateExpression(expression: wrappedSource)
        let resultDict = output as? [String: Any] ?? [:]
        if let success = resultDict["success"] as? Bool, success {
            return ("Console execution succeeded.", resultDict)
        } else {
            let message = (resultDict["error"] as? String) ?? "Console execution failed."
            return (message, resultDict)
        }
    }

    func readConsole(maxLines: Int) async throws -> [[String: Any]] {
        try await ensureConnected()
        let expression = """
        (function() {
            window.__ollamaConsoleBuffer = window.__ollamaConsoleBuffer || [];
            var count = \(maxLines);
            var slice = window.__ollamaConsoleBuffer.slice(-count);
            return slice;
        })();
        """
        let result = try await evaluateExpression(expression: expression)
        return result as? [[String: Any]] ?? []
    }

    func restartAndNavigate(to url: String) async throws {
        disconnect()
        try await ensureConnected()
        try await navigate(to: url)
    }

    // MARK: - Helper Scripts

    private func evaluateExpression(expression: String) async throws -> Any {
        try await ensureConnected()
        let result = try await sendCommand(method: "Runtime.evaluate", params: [
            "expression": expression,
            "returnByValue": true,
            "awaitPromise": true
        ])

        // Check for CDP protocol error (e.g., "JavaScript execution returned a result of an unsupported type")
        if let isCDPError = result["__cdp_error__"] as? Bool, isCDPError,
           let message = result["message"] as? String {
            // Log the CDP error for debugging
            let logPath = "/tmp/parity-js-error.log"
            let logText = "=== CDP Error ===\nError: \(message)\nExpression:\n\(expression)\n\n"
            if let handle = FileHandle(forWritingAtPath: logPath) {
                handle.seekToEndOfFile()
                handle.write(logText.data(using: .utf8)!)
                handle.closeFile()
            } else {
                FileManager.default.createFile(atPath: logPath, contents: logText.data(using: .utf8))
            }
            throw BrowserAutomationError.requestFailed(message)
        }

        if let exception = result["exceptionDetails"] as? [String: Any],
           let details = exception["text"] as? String {
            // Debug: log the failing expression
            let logPath = "/tmp/parity-js-error.log"
            let logText = "=== JS Error ===\nError: \(details)\nExpression:\n\(expression)\n\nFull exception:\n\(exception)\n\n"
            if let handle = FileHandle(forWritingAtPath: logPath) {
                handle.seekToEndOfFile()
                handle.write(logText.data(using: .utf8)!)
                handle.closeFile()
            } else {
                FileManager.default.createFile(atPath: logPath, contents: logText.data(using: .utf8))
            }
            throw BrowserAutomationError.requestFailed(details)
        }

        guard
            let payload = result["result"] as? [String: Any],
            let value = payload["value"]
        else {
            throw BrowserAutomationError.invalidResponse("Runtime.evaluate returned no value")
        }

        return value
    }

    private func hookConsoleCapture() async throws {
        guard !isConsoleHooked else { return }
        _ = try await evaluateExpression(expression: BrowserAutomationManager.consoleHookScript)
        isConsoleHooked = true
    }

    private static func parseActionDescription(from value: Any) -> String? {
        guard let dict = value as? [String: Any],
              let description = dict["description"] as? String else {
            return nil
        }
        return description
    }

    private static func elementExtractionScript(elementLimit: Int, domLimit: Int) -> String {
        """
        (function() {
            var interactiveSelectors = 'a, button, input, textarea, select, [role="button"], [contenteditable="true"]';
            var candidates = Array.from(document.querySelectorAll(interactiveSelectors));
            var elements = [];
            var maxLen = Math.min(candidates.length, \(elementLimit));
            for (var i = 0; i < maxLen; i++) {
                var element = candidates[i];
                var rect = element.getBoundingClientRect();
                var text = (element.innerText || '').trim();
                var ariaLabel = element.getAttribute('aria-label');
                var role = element.getAttribute('role');
                var name = element.getAttribute('name');
                var placeholder = element.getAttribute('placeholder');
                var label = text || element.value || placeholder || ariaLabel || element.getAttribute('title') || element.outerHTML.slice(0, 60);
                elements.push({
                    index: i,
                    tag: element.tagName.toLowerCase(),
                    label: label || "(no label)",
                    text: text || null,
                    ariaLabel: ariaLabel || null,
                    role: role || null,
                    name: name || null,
                    placeholder: placeholder || null,
                    rect: { x: rect.x, y: rect.y, width: rect.width, height: rect.height }
                });
            }

            function sanitizeDOM(limit) {
                try {
                    var clone = document.documentElement.cloneNode(true);
                    var removeSelectors = ['script', 'style', 'noscript', 'iframe'];
                    removeSelectors.forEach(function(selector) {
                        clone.querySelectorAll(selector).forEach(function(node) { node.remove(); });
                    });
                    // Remove comments
                    var iterator = document.createNodeIterator(clone, NodeFilter.SHOW_COMMENT);
                    var current;
                    while ((current = iterator.nextNode())) {
                        current.parentNode.removeChild(current);
                    }
                    var serializer = new XMLSerializer();
                    var serialized = serializer.serializeToString(clone);
                    serialized = serialized.replace(/\\s+/g, ' ').trim();
                    if (serialized.length > limit) {
                        serialized = serialized.slice(0, limit) + '…';
                    }
                    return serialized;
                } catch (error) {
                    return '';
                }
            }

            function collectLandmarks() {
                var definitions = [
                    { type: 'header', selector: 'header' },
                    { type: 'nav', selector: 'nav, [role="navigation"]' },
                    { type: 'main', selector: 'main, [role="main"]' },
                    { type: 'footer', selector: 'footer' }
                ];
                var landmarks = [];
                definitions.forEach(function(def) {
                    var nodes = document.querySelectorAll(def.selector);
                    if (!nodes.length) {
                        return;
                    }
                    var added = 0;
                    nodes.forEach(function(node) {
                        if (added >= 2) { return; }
                        var snippet = (node.innerText || '').replace(/\\s+/g, ' ').trim();
                        if (snippet.length) {
                            landmarks.push({
                                type: def.type,
                                text: snippet.slice(0, 500)
                            });
                            added++;
                        }
                    });
                });
                return landmarks.slice(0, 8);
            }

            return {
                url: document.location.href,
                title: document.title || "(untitled)",
                text: document.body.innerText.slice(0, 800),
                elements: elements,
                sanitizedDOM: sanitizeDOM(\(domLimit)),
                landmarks: collectLandmarks()
            };
        })();
        """
    }

    /// Extracts structured content from the page in markdown format
    private static func structuredContentScript(limit: Int) -> String {
        """
        (function() {
            var result = [];
            var charCount = 0;
            var maxChars = \(limit);

            function addContent(text) {
                if (charCount >= maxChars) return false;
                var remaining = maxChars - charCount;
                var toAdd = text.length > remaining ? text.slice(0, remaining) + '...' : text;
                result.push(toAdd);
                charCount += toAdd.length;
                return charCount < maxChars;
            }

            function cleanText(el) {
                return (el.innerText || el.textContent || '').trim();
            }

            // Find main content area
            var contentSelectors = ['main', 'article', '[role="main"]', '.content', '#content', '.post', '.entry'];
            var contentRoot = null;
            for (var i = 0; i < contentSelectors.length; i++) {
                contentRoot = document.querySelector(contentSelectors[i]);
                if (contentRoot) break;
            }
            contentRoot = contentRoot || document.body;

            // Process semantic elements in order
            var elements = contentRoot.querySelectorAll('h1, h2, h3, h4, h5, h6, p, ul, ol, table, blockquote, pre, code');
            var processed = new Set();

            for (var j = 0; j < elements.length && charCount < maxChars; j++) {
                var el = elements[j];
                if (processed.has(el)) continue;

                // Skip if inside nav, footer, header, aside
                var parent = el.parentElement;
                var skip = false;
                while (parent && parent !== contentRoot) {
                    var tag = parent.tagName;
                    if (tag === 'NAV' || tag === 'FOOTER' || tag === 'HEADER' || tag === 'ASIDE' || tag === 'SCRIPT' || tag === 'STYLE') {
                        skip = true;
                        break;
                    }
                    parent = parent.parentElement;
                }
                if (skip) continue;

                var tag = el.tagName;
                var text = cleanText(el);

                if (tag.match(/^H[1-6]$/)) {
                    var level = parseInt(tag.charAt(1));
                    var prefix = '';
                    for (var k = 0; k < level; k++) prefix += '#';
                    if (text) addContent(prefix + ' ' + text + '\\n\\n');
                } else if (tag === 'P') {
                    if (text && text.length > 15) addContent(text + '\\n\\n');
                } else if (tag === 'UL' || tag === 'OL') {
                    var items = el.querySelectorAll(':scope > li');
                    var isOrdered = tag === 'OL';
                    for (var li = 0; li < items.length && charCount < maxChars; li++) {
                        var itemText = cleanText(items[li]);
                        if (itemText) {
                            var prefix = isOrdered ? (li + 1) + '. ' : '- ';
                            addContent(prefix + itemText.slice(0, 200) + '\\n');
                        }
                        processed.add(items[li]);
                    }
                    addContent('\\n');
                } else if (tag === 'TABLE') {
                    var rows = el.querySelectorAll('tr');
                    for (var r = 0; r < Math.min(rows.length, 10) && charCount < maxChars; r++) {
                        var cells = rows[r].querySelectorAll('th, td');
                        var cellTexts = [];
                        for (var c = 0; c < cells.length; c++) {
                            cellTexts.push(cleanText(cells[c]).slice(0, 30).replace(/\\|/g, ' '));
                        }
                        if (cellTexts.length > 0) {
                            addContent('| ' + cellTexts.join(' | ') + ' |\\n');
                            if (r === 0) {
                                var sep = cellTexts.map(function() { return '---'; }).join('|');
                                addContent('|' + sep + '|\\n');
                            }
                        }
                    }
                    addContent('\\n');
                } else if (tag === 'BLOCKQUOTE') {
                    if (text) addContent('> ' + text.slice(0, 300) + '\\n\\n');
                } else if (tag === 'PRE' || tag === 'CODE') {
                    if (text && !processed.has(el.parentElement)) {
                        addContent('```\\n' + text.slice(0, 500) + '\\n```\\n\\n');
                    }
                }

                processed.add(el);
            }

            // Collect important links if space remains
            if (charCount < maxChars - 200) {
                var links = contentRoot.querySelectorAll('a[href]');
                var importantLinks = [];
                for (var l = 0; l < links.length && importantLinks.length < 10; l++) {
                    var link = links[l];
                    var linkText = cleanText(link);
                    var href = link.getAttribute('href');
                    if (linkText && linkText.length > 3 && linkText.length < 80 && href && !href.startsWith('#') && !href.startsWith('javascript:')) {
                        importantLinks.push('[' + linkText + '](' + href + ')');
                    }
                }
                if (importantLinks.length > 0) {
                    addContent('\\n---\\nLinks:\\n');
                    for (var m = 0; m < importantLinks.length; m++) {
                        addContent(importantLinks[m] + '\\n');
                    }
                }
            }

            return result.join('');
        })();
        """
    }

    private static func actionScript(action: String, index: Int?, x: Double?, y: Double?) -> String {
        let selector = "var elements = Array.from(document.querySelectorAll('a, button, input, textarea, select, [role=\"button\"], [contenteditable=\"true\"]'));\n"
        var targetLookup = ""
        if let index {
            targetLookup = "var target = elements[\(index)];\n"
        } else if let x, let y {
            targetLookup = "var target = document.elementFromPoint(\(x), \(y));\n"
        } else {
            targetLookup = "var target = null;\n"
        }

        let actionBody: String
        switch action {
        case "click":
            actionBody = """
                if (!target) { return { success: false, description: "Element not found." }; }
                target.scrollIntoView({ block: 'center', inline: 'center' });
                if (target.click) { target.click(); } else {
                    target.dispatchEvent(new MouseEvent('click', { bubbles: true }));
                }
                return { success: true, description: "Clicked element: " + (target.innerText || target.value || target.tagName) };
            """
        default:
            actionBody = "return { success: false, description: 'Unsupported action.' };"
        }

        return """
        (function() {
            \(selector)
            \(targetLookup)
            \(actionBody)
        })();
        """
    }

    private static func inputScript(index: Int?, x: Double?, y: Double?, text: String, pressEnter: Bool) -> String {
        var targetLookup = ""
        if let index {
            targetLookup = "var target = Array.from(document.querySelectorAll('input, textarea, [contenteditable=\"true\"]'))[\(index)];"
        } else if let x, let y {
            targetLookup = "var target = document.elementFromPoint(\(x), \(y));"
        } else {
            targetLookup = "var target = document.activeElement;"
        }

        let enterScript = pressEnter ? """
            target.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true }));
            target.dispatchEvent(new KeyboardEvent('keypress', { key: 'Enter', bubbles: true }));
            target.dispatchEvent(new KeyboardEvent('keyup', { key: 'Enter', bubbles: true }));
        """ : ""

        return """
        (function() {
            \(targetLookup)
            if (!target) {
                return { success: false, description: "Unable to find input target." };
            }
            if (target.tagName === 'INPUT' || target.tagName === 'TEXTAREA') {
                target.value = \(BrowserAutomationManager.escapeForJS(text));
            } else {
                target.innerText = \(BrowserAutomationManager.escapeForJS(text));
            }
            target.dispatchEvent(new Event('input', { bubbles: true }));
            \(enterScript)
            return { success: true, description: "Set text on target element." };
        })();
        """
    }

    private static func escapeForJS(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
        return "\"\(escaped)\""
    }

    private static var consoleHookScript: String {
        """
        (function() {
            if (window.__ollamaConsoleInstalled) { return true; }
            window.__ollamaConsoleInstalled = true;
            window.__ollamaConsoleBuffer = [];
            var levels = ['log', 'warn', 'error', 'info'];
            for (var i = 0; i < levels.length; i++) {
                (function(level) {
                    var original = console[level];
                    console[level] = function() {
                        var args = Array.prototype.slice.call(arguments);
                        var messageParts = [];
                        for (var j = 0; j < args.length; j++) {
                            var item = args[j];
                            if (typeof item === 'string') {
                                messageParts.push(item);
                            } else {
                                try { messageParts.push(JSON.stringify(item)); } catch (e) { messageParts.push(String(item)); }
                            }
                        }
                        window.__ollamaConsoleBuffer.push({
                            level: level,
                            message: messageParts.join(' '),
                            timestamp: Date.now()
                        });
                        original.apply(console, args);
                    };
                })(levels[i]);
            }
            return true;
        })();
        """
    }

    private static func hashForDOM(_ dom: String) -> String {
        guard !dom.isEmpty else { return "" }
        let digest = SHA256.hash(data: Data(dom.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
