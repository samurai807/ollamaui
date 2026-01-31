//
//  BrowserInteractionTools.swift
//  Ollama UI
//
//  Manus-style browser automation tool definitions powered by BrowserAutomationManager.
//

import Foundation

private extension Dictionary where Key == String, Value == AnyCodableValue {
    mutating func set(_ key: String, value: Any?) {
        guard let value else { return }
        self[key] = AnyCodableValue(value)
    }
}

private func encodeElements(_ elements: [BrowserSnapshot.Element]) -> [[String: Any]] {
    elements.map { element in
        var dict: [String: Any] = [
            "index": element.index,
            "tag": element.tag,
            "label": element.label,
            "x": element.x,
            "y": element.y,
            "width": element.width,
            "height": element.height
        ]
        if let text = element.text, !text.isEmpty {
            dict["text"] = text
        }
        if let ariaLabel = element.ariaLabel, !ariaLabel.isEmpty {
            dict["aria_label"] = ariaLabel
        }
        if let role = element.role, !role.isEmpty {
            dict["role"] = role
        }
        if let name = element.name, !name.isEmpty {
            dict["name"] = name
        }
        if let placeholder = element.placeholder, !placeholder.isEmpty {
            dict["placeholder"] = placeholder
        }
        return dict
    }
}

private func truncateForMetadata(_ text: String, limit: Int) -> String {
    guard text.count > limit else { return text }
    let endIndex = text.index(text.startIndex, offsetBy: limit)
    return "\(text[..<endIndex])…"
}

/// Base protocol for browser automation tools to reduce boilerplate.
protocol BrowserAutomationTool: AgentTool {}

extension BrowserAutomationTool {
    func ensureAutomationAvailable(_ dockerManager: DockerManager) async throws -> any BrowserAutomationProtocol {
        // For native browser, we don't need the container running
        let useNative = await MainActor.run { dockerManager.useNativeBrowser }
        if !useNative {
            let containerState = await MainActor.run { dockerManager.containerState }
            guard containerState == .running else {
                throw ToolError.executionFailed("Browser sandbox is not running. Activate agent mode first.")
            }
        }
        return await MainActor.run { dockerManager.browserAutomation }
    }

    func metadata(from snapshot: BrowserSnapshot) -> [String: AnyCodableValue] {
        var data: [String: AnyCodableValue] = [:]
        data.set("url", value: snapshot.url)
        data.set("title", value: snapshot.title)
        data.set("elements", value: encodeElements(snapshot.elements))

        if !snapshot.textPreview.isEmpty {
            data.set("text_preview", value: truncateForMetadata(snapshot.textPreview, limit: 2000))
        }

        if !snapshot.structuredContent.isEmpty {
            data.set("structured_content", value: truncateForMetadata(snapshot.structuredContent, limit: 6000))
        }

        if !snapshot.sanitizedDOM.isEmpty {
            data.set("sanitized_dom", value: truncateForMetadata(snapshot.sanitizedDOM, limit: 12000))
        }

        if !snapshot.landmarks.isEmpty {
            let encodedLandmarks = snapshot.landmarks.map { ["type": $0.type, "text": truncateForMetadata($0.text, limit: 600)] }
            data.set("landmarks", value: encodedLandmarks)
        }

        if !snapshot.domHash.isEmpty {
            data.set("dom_hash", value: snapshot.domHash)
        }

        if let bytes = snapshot.screenshotData {
            data.set("screenshot_base64", value: bytes.base64EncodedString())
        }
        return data
    }

    func metadata(from action: BrowserActionResult, snapshot: BrowserSnapshot?) -> [String: AnyCodableValue] {
        var data: [String: AnyCodableValue] = [:]
        data.set("details", value: action.details)

        if let snapshot {
            let snapshotMetadata = metadata(from: snapshot)
            for (key, value) in snapshotMetadata {
                data[key] = value
            }
        }

        if let bytes = action.screenshotData {
            data.set("screenshot_base64", value: bytes.base64EncodedString())
        }

        return data
    }
}

// MARK: - View Tool

struct BrowserViewTool: BrowserAutomationTool {
    static var name: String { "browser_view" }
    static var description: String {
        "View the current browser page, returning a text snapshot, interactive element list, and screenshot metadata."
    }
    static var parameters: [ToolParameter] { [] }
    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "View the current page",
                arguments: [:],
                expectedOutput: "Returns current URL, title, summary, and elements."
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()
        let snapshot = try await automation.captureSnapshot()

        var output = "URL: \(snapshot.url)\nTitle: \(snapshot.title)\n\n"

        // Prefer structured content (markdown format) over plain text preview
        let pageContent = snapshot.structuredContent.isEmpty
            ? snapshot.textPreview.trimmingCharacters(in: .whitespacesAndNewlines)
            : snapshot.structuredContent
        output += "Page Content:\n\(pageContent)\n\n"

        if snapshot.elements.isEmpty {
            output += "No interactive elements detected."
        } else {
            output += "Interactive elements:\n"
            snapshot.elements.prefix(20).enumerated().forEach { _, element in
                output += "[\(element.index)] <\(element.tag)> \(element.label)\n"
            }
        }

        return ToolResult.success(
            output: output,
            metadata: metadata(from: snapshot)
        )
    }
}

// MARK: - Restart Tool

struct BrowserRestartTool: BrowserAutomationTool {
    static var name: String { "browser_restart" }
    static var description: String {
        "Restart the browser sandbox and navigate to a fresh URL. Use when the page becomes unresponsive."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "url",
                type: .string,
                description: "Destination URL to load after restarting.",
                required: true
            )
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        guard let rawURL = arguments["url"] as? String,
              let normalized = BrowserNavigateTool.normalizeURL(rawURL) else {
            throw ToolError.invalidArgumentType(name: "url", expected: "string", got: "\(arguments["url"] ?? "nil")")
        }
        try await automation.restartAndNavigate(to: normalized)
        let snapshot = try await automation.captureSnapshot()
        return ToolResult.success(
            output: "Browser restarted and navigated to \(normalized).",
            metadata: metadata(from: snapshot)
        )
    }
}

// MARK: - Click Tool

struct BrowserClickTool: BrowserAutomationTool {
    static var name: String { "browser_click" }
    static var description: String {
        "Click an element either by index (from browser_view) or by coordinates."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "index", type: .int, description: "Element index from browser_view listing", required: false),
            ToolParameter(name: "coordinate_x", type: .double, description: "Viewport X coordinate", required: false),
            ToolParameter(name: "coordinate_y", type: .double, description: "Viewport Y coordinate", required: false)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()

        let index = arguments["index"] as? Int
        let x = arguments["coordinate_x"] as? Double
        let y = arguments["coordinate_y"] as? Double

        if index == nil && (x == nil || y == nil) {
            throw ToolError.missingRequiredArgument("index or coordinates")
        }

        let action = try await automation.clickElement(index: index, x: x, y: y)
        let snapshot = try? await automation.captureSnapshot()

        return ToolResult.success(
            output: action.description,
            metadata: metadata(from: action, snapshot: snapshot)
        )
    }
}

// MARK: - Input Tool

struct BrowserInputTool: BrowserAutomationTool {
    static var name: String { "browser_input" }
    static var description: String {
        "Overwrite text inside an input, textarea, or contenteditable element."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "index", type: .int, description: "Index from browser_view input list", required: false),
            ToolParameter(name: "coordinate_x", type: .double, description: "Viewport X coordinate", required: false),
            ToolParameter(name: "coordinate_y", type: .double, description: "Viewport Y coordinate", required: false),
            ToolParameter(name: "text", type: .string, description: "Text to insert", required: true),
            ToolParameter(name: "press_enter", type: .bool, description: "Whether to press Enter afterwards", required: true)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()

        let index = arguments["index"] as? Int
        let x = arguments["coordinate_x"] as? Double
        let y = arguments["coordinate_y"] as? Double
        guard let text = arguments["text"] as? String else {
            throw ToolError.missingRequiredArgument("text")
        }
        guard let pressEnter = arguments["press_enter"] as? Bool else {
            throw ToolError.missingRequiredArgument("press_enter")
        }

        let action = try await automation.inputText(index: index, x: x, y: y, text: text, pressEnter: pressEnter)
        let snapshot = try? await automation.captureSnapshot()

        return ToolResult.success(
            output: action.description,
            metadata: metadata(from: action, snapshot: snapshot)
        )
    }
}

// MARK: - Move Mouse Tool

struct BrowserMoveMouseTool: BrowserAutomationTool {
    static var name: String { "browser_move_mouse" }
    static var description: String {
        "Simulate moving the mouse to a coordinate (used mainly to scroll into view)."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "coordinate_x", type: .double, description: "Target X coordinate", required: true),
            ToolParameter(name: "coordinate_y", type: .double, description: "Target Y coordinate", required: true)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()
        guard
            let x = arguments["coordinate_x"] as? Double,
            let y = arguments["coordinate_y"] as? Double
        else {
            throw ToolError.missingRequiredArgument("coordinate_x/coordinate_y")
        }
        let action = try await automation.moveMouse(x: x, y: y)
        let snapshot = try? await automation.captureSnapshot()
        return ToolResult.success(
            output: action.description,
            metadata: metadata(from: action, snapshot: snapshot)
        )
    }
}

// MARK: - Press Key Tool

struct BrowserPressKeyTool: BrowserAutomationTool {
    static var name: String { "browser_press_key" }
    static var description: String {
        "Dispatch keyboard events (supports combinations like Control+Enter)."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "key", type: .string, description: "Key or key combination", required: true)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()
        guard let key = arguments["key"] as? String else {
            throw ToolError.missingRequiredArgument("key")
        }

        let action = try await automation.pressKey(key)
        let snapshot = try? await automation.captureSnapshot()

        return ToolResult.success(
            output: action.description,
            metadata: metadata(from: action, snapshot: snapshot)
        )
    }
}

// MARK: - Select Option Tool

struct BrowserSelectOptionTool: BrowserAutomationTool {
    static var name: String { "browser_select_option" }
    static var description: String {
        "Select an option from a dropdown list."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "index", type: .int, description: "Dropdown index from browser_view", required: true),
            ToolParameter(name: "option", type: .int, description: "Option number (0-based)", required: true)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()
        guard
            let index = arguments["index"] as? Int,
            let option = arguments["option"] as? Int
        else {
            throw ToolError.missingRequiredArgument("index/option")
        }

        let action = try await automation.selectOption(index: index, option: option)
        let snapshot = try? await automation.captureSnapshot()

        return ToolResult.success(
            output: action.description,
            metadata: metadata(from: action, snapshot: snapshot)
        )
    }
}

// MARK: - Scroll Tools

struct BrowserScrollUpTool: BrowserAutomationTool {
    static var name: String { "browser_scroll_up" }
    static var description: String {
        "Scroll the page upward by one viewport or jump to the top."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "to_top", type: .bool, description: "Jump to page top", required: false)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()
        let toTop = (arguments["to_top"] as? Bool) ?? false
        let action = try await automation.scroll(direction: "up", jumpToEdge: toTop)
        let snapshot = try? await automation.captureSnapshot()
        return ToolResult.success(
            output: action.description,
            metadata: metadata(from: action, snapshot: snapshot)
        )
    }
}

struct BrowserScrollDownTool: BrowserAutomationTool {
    static var name: String { "browser_scroll_down" }
    static var description: String {
        "Scroll the page downward by one viewport or jump to the bottom."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "to_bottom", type: .bool, description: "Jump to bottom", required: false)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()
        let toBottom = (arguments["to_bottom"] as? Bool) ?? false
        let action = try await automation.scroll(direction: "down", jumpToEdge: toBottom)
        let snapshot = try? await automation.captureSnapshot()
        return ToolResult.success(
            output: action.description,
            metadata: metadata(from: action, snapshot: snapshot)
        )
    }
}

// MARK: - Console Tools

struct BrowserConsoleExecTool: BrowserAutomationTool {
    static var name: String { "browser_console_exec" }
    static var description: String {
        """
        Execute JavaScript code in the browser's active page and return the result.

        USE THIS FOR:
        - Extracting specific data from pages (text, attributes, element counts)
        - Interacting with page elements programmatically
        - Debugging page state or DOM structure
        - Running custom scripts that other browser tools can't handle
        - Getting computed styles, element positions, or dynamic content
        - Scraping structured data from web pages

        The JavaScript runs in the page context with full DOM access.
        Use 'return' statement to get values back from your script.
        """
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "javascript", type: .string, description: "JavaScript source code to execute. Use 'return' to get a value back.", required: true)
        ]
    }
    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Get all links on the page",
                arguments: ["javascript": AnyCodableValue("return Array.from(document.querySelectorAll('a')).map(a => ({text: a.innerText.trim(), href: a.href})).slice(0, 20)")],
                expectedOutput: "Returns array of link objects with text and href"
            ),
            ToolExample(
                description: "Extract main content text",
                arguments: ["javascript": AnyCodableValue("return (document.querySelector('main, article, .content') || document.body).innerText.substring(0, 5000)")],
                expectedOutput: "Returns the main content text from the page"
            ),
            ToolExample(
                description: "Check if element exists and get its text",
                arguments: ["javascript": AnyCodableValue("var el = document.querySelector('#result'); return el ? {exists: true, text: el.innerText} : {exists: false}")],
                expectedOutput: "Returns object with existence flag and text content"
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()
        guard let source = arguments["javascript"] as? String else {
            throw ToolError.missingRequiredArgument("javascript")
        }
        let (message, details) = try await automation.executeJavaScript(source)
        var resultMetadata: [String: AnyCodableValue] = [:]
        resultMetadata.set("result", value: details)
        if let snapshot = try? await automation.captureSnapshot() {
            resultMetadata.merge(metadata(from: snapshot)) { $1 }
        }
        return ToolResult.success(output: message, metadata: resultMetadata)
    }
}

struct BrowserConsoleViewTool: BrowserAutomationTool {
    static var name: String { "browser_console_view" }
    static var description: String {
        """
        View recent console output (console.log, console.error, console.warn) from the browser page.

        USE THIS FOR:
        - Debugging JavaScript errors on a page
        - Checking for runtime warnings or errors
        - Viewing application logs and debug output
        - Diagnosing why a page isn't working correctly
        - Monitoring API responses logged to console

        Returns formatted log entries with level (log/error/warn) and message.
        """
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "max_lines", type: .int, description: "Maximum log entries to return (default 50, max 200)", required: false)
        ]
    }
    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "View recent console logs",
                arguments: [:],
                expectedOutput: "Returns up to 50 recent console log entries"
            ),
            ToolExample(
                description: "Get last 10 console entries",
                arguments: ["max_lines": AnyCodableValue(10)],
                expectedOutput: "Returns last 10 console log entries"
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()
        let maxLines = max(1, min(200, (arguments["max_lines"] as? Int) ?? 50))
        let logs = try await automation.readConsole(maxLines: maxLines)
        if logs.isEmpty {
            return ToolResult.success(output: "No console logs recorded.", metadata: [:])
        }

        let formatted = logs.enumerated().map { offset, entry -> String in
            let level = (entry["level"] as? String) ?? "log"
            let message = (entry["message"] as? String) ?? ""
            return "\(offset + 1). [\(level)] \(message)"
        }.joined(separator: "\n")

        var resultMetadata: [String: AnyCodableValue] = [:]
        resultMetadata.set("logs", value: logs)
        if let snapshot = try? await automation.captureSnapshot() {
            resultMetadata.merge(metadata(from: snapshot)) { $1 }
        }

        return ToolResult.success(output: formatted, metadata: resultMetadata)
    }
}

// MARK: - Phase 6: New Browser Tools

// MARK: Navigation Tools

struct BrowserBackTool: BrowserAutomationTool {
    static var name: String { "browser_back" }
    static var description: String {
        "Navigate back in browser history."
    }
    static var parameters: [ToolParameter] { [] }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.goBack()
        let snapshot = try await automation.captureSnapshot()
        return ToolResult.success(
            output: "Navigated back to: \(snapshot.url)",
            metadata: metadata(from: snapshot)
        )
    }
}

struct BrowserForwardTool: BrowserAutomationTool {
    static var name: String { "browser_forward" }
    static var description: String {
        "Navigate forward in browser history."
    }
    static var parameters: [ToolParameter] { [] }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.goForward()
        let snapshot = try await automation.captureSnapshot()
        return ToolResult.success(
            output: "Navigated forward to: \(snapshot.url)",
            metadata: metadata(from: snapshot)
        )
    }
}

struct BrowserRefreshTool: BrowserAutomationTool {
    static var name: String { "browser_refresh" }
    static var description: String {
        "Reload the current page. Use hard_refresh to bypass cache."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "hard_refresh", type: .bool, description: "Bypass cache and do a full reload", required: false)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        let hard = (arguments["hard_refresh"] as? Bool) ?? false
        try await automation.refresh(hard: hard)
        let snapshot = try await automation.captureSnapshot()
        return ToolResult.success(
            output: "Page refreshed\(hard ? " (hard refresh)" : ""): \(snapshot.url)",
            metadata: metadata(from: snapshot)
        )
    }
}

// MARK: Horizontal Scroll Tools

struct BrowserScrollLeftTool: BrowserAutomationTool {
    static var name: String { "browser_scroll_left" }
    static var description: String {
        "Scroll the page horizontally to the left."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "to_left", type: .bool, description: "Jump to far left edge", required: false)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        let toEdge = (arguments["to_left"] as? Bool) ?? false
        let action = try await automation.scrollHorizontal(direction: "left", jumpToEdge: toEdge)
        let snapshot = try? await automation.captureSnapshot()
        return ToolResult.success(
            output: action.description,
            metadata: metadata(from: action, snapshot: snapshot)
        )
    }
}

struct BrowserScrollRightTool: BrowserAutomationTool {
    static var name: String { "browser_scroll_right" }
    static var description: String {
        "Scroll the page horizontally to the right."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "to_right", type: .bool, description: "Jump to far right edge", required: false)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        let toEdge = (arguments["to_right"] as? Bool) ?? false
        let action = try await automation.scrollHorizontal(direction: "right", jumpToEdge: toEdge)
        let snapshot = try? await automation.captureSnapshot()
        return ToolResult.success(
            output: action.description,
            metadata: metadata(from: action, snapshot: snapshot)
        )
    }
}

// MARK: Mouse Action Tools

struct BrowserHoverTool: BrowserAutomationTool {
    static var name: String { "browser_hover" }
    static var description: String {
        "Hover over an element to trigger tooltips, dropdown menus, or hover effects."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "index", type: .int, description: "Element index from browser_view", required: false),
            ToolParameter(name: "coordinate_x", type: .double, description: "Viewport X coordinate", required: false),
            ToolParameter(name: "coordinate_y", type: .double, description: "Viewport Y coordinate", required: false)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        let index = arguments["index"] as? Int
        let x = arguments["coordinate_x"] as? Double
        let y = arguments["coordinate_y"] as? Double

        if index == nil && (x == nil || y == nil) {
            throw ToolError.missingRequiredArgument("index or coordinates")
        }

        let action = try await automation.hoverElement(index: index, x: x, y: y)
        let snapshot = try? await automation.captureSnapshot()
        return ToolResult.success(
            output: action.description,
            metadata: metadata(from: action, snapshot: snapshot)
        )
    }
}

struct BrowserDoubleClickTool: BrowserAutomationTool {
    static var name: String { "browser_double_click" }
    static var description: String {
        "Double-click an element. Useful for selecting text, opening items, or triggering double-click handlers."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "index", type: .int, description: "Element index from browser_view", required: false),
            ToolParameter(name: "coordinate_x", type: .double, description: "Viewport X coordinate", required: false),
            ToolParameter(name: "coordinate_y", type: .double, description: "Viewport Y coordinate", required: false)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        let index = arguments["index"] as? Int
        let x = arguments["coordinate_x"] as? Double
        let y = arguments["coordinate_y"] as? Double

        if index == nil && (x == nil || y == nil) {
            throw ToolError.missingRequiredArgument("index or coordinates")
        }

        let action = try await automation.doubleClickElement(index: index, x: x, y: y)
        let snapshot = try? await automation.captureSnapshot()
        return ToolResult.success(
            output: action.description,
            metadata: metadata(from: action, snapshot: snapshot)
        )
    }
}

struct BrowserRightClickTool: BrowserAutomationTool {
    static var name: String { "browser_right_click" }
    static var description: String {
        "Right-click an element to open a context menu."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "index", type: .int, description: "Element index from browser_view", required: false),
            ToolParameter(name: "coordinate_x", type: .double, description: "Viewport X coordinate", required: false),
            ToolParameter(name: "coordinate_y", type: .double, description: "Viewport Y coordinate", required: false)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        let index = arguments["index"] as? Int
        let x = arguments["coordinate_x"] as? Double
        let y = arguments["coordinate_y"] as? Double

        if index == nil && (x == nil || y == nil) {
            throw ToolError.missingRequiredArgument("index or coordinates")
        }

        let action = try await automation.rightClickElement(index: index, x: x, y: y)
        let snapshot = try? await automation.captureSnapshot()
        return ToolResult.success(
            output: action.description,
            metadata: metadata(from: action, snapshot: snapshot)
        )
    }
}

struct BrowserDragDropTool: BrowserAutomationTool {
    static var name: String { "browser_drag_drop" }
    static var description: String {
        "Drag an element and drop it onto another element."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "from_index", type: .int, description: "Source element index to drag", required: true),
            ToolParameter(name: "to_index", type: .int, description: "Target element index to drop onto", required: true)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        guard let fromIndex = arguments["from_index"] as? Int,
              let toIndex = arguments["to_index"] as? Int else {
            throw ToolError.missingRequiredArgument("from_index and to_index")
        }

        let action = try await automation.dragAndDrop(fromIndex: fromIndex, toIndex: toIndex)
        let snapshot = try? await automation.captureSnapshot()
        return ToolResult.success(
            output: action.description,
            metadata: metadata(from: action, snapshot: snapshot)
        )
    }
}

// MARK: Focus Tools

struct BrowserFocusTool: BrowserAutomationTool {
    static var name: String { "browser_focus" }
    static var description: String {
        "Focus an element without clicking it. Useful for preparing to type or navigating with keyboard."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "index", type: .int, description: "Element index from browser_view", required: true)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        guard let index = arguments["index"] as? Int else {
            throw ToolError.missingRequiredArgument("index")
        }

        let action = try await automation.focusElement(index: index)
        let snapshot = try? await automation.captureSnapshot()
        return ToolResult.success(
            output: action.description,
            metadata: metadata(from: action, snapshot: snapshot)
        )
    }
}

struct BrowserBlurTool: BrowserAutomationTool {
    static var name: String { "browser_blur" }
    static var description: String {
        "Remove focus from the currently focused element."
    }
    static var parameters: [ToolParameter] { [] }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        let action = try await automation.blurActiveElement()
        let snapshot = try? await automation.captureSnapshot()
        return ToolResult.success(
            output: action.description,
            metadata: metadata(from: action, snapshot: snapshot)
        )
    }
}

// MARK: Wait Tools

struct BrowserWaitForElementTool: BrowserAutomationTool {
    static var name: String { "browser_wait_for_element" }
    static var description: String {
        "Wait until an element matching the CSS selector appears on the page."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "selector", type: .string, description: "CSS selector to wait for", required: true),
            ToolParameter(name: "timeout", type: .int, description: "Timeout in seconds (default 10)", required: false)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        guard let selector = arguments["selector"] as? String else {
            throw ToolError.missingRequiredArgument("selector")
        }
        let timeout = TimeInterval((arguments["timeout"] as? Int) ?? 10)

        let action = try await automation.waitForElement(selector: selector, timeout: timeout)
        let snapshot = try? await automation.captureSnapshot()
        return ToolResult.success(
            output: action.description,
            metadata: metadata(from: action, snapshot: snapshot)
        )
    }
}

struct BrowserWaitForNavigationTool: BrowserAutomationTool {
    static var name: String { "browser_wait_for_navigation" }
    static var description: String {
        "Wait for page navigation to complete (page fully loaded)."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "timeout", type: .int, description: "Timeout in seconds (default 10)", required: false)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        let timeout = TimeInterval((arguments["timeout"] as? Int) ?? 10)

        try await automation.waitForNavigation(timeout: timeout)
        let snapshot = try await automation.captureSnapshot()
        return ToolResult.success(
            output: "Page navigation completed: \(snapshot.url)",
            metadata: metadata(from: snapshot)
        )
    }
}

// MARK: Inspection Tools

struct BrowserGetElementTool: BrowserAutomationTool {
    static var name: String { "browser_get_element" }
    static var description: String {
        "Get detailed information about an element including attributes, styles, and content."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "index", type: .int, description: "Element index from browser_view", required: true),
            ToolParameter(name: "attributes", type: .array, description: "Specific attributes to retrieve (optional)", required: false)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        guard let index = arguments["index"] as? Int else {
            throw ToolError.missingRequiredArgument("index")
        }
        let attrs = arguments["attributes"] as? [String]

        let info = try await automation.getElementInfo(index: index, attributes: attrs)

        var output = "Element \(index):\n"
        if let tagName = info["tagName"] as? String {
            output += "  Tag: \(tagName)\n"
        }
        if let text = info["innerText"] as? String, !text.isEmpty {
            output += "  Text: \(text.prefix(100))\n"
        }
        if let attributes = info["attributes"] as? [String: Any], !attributes.isEmpty {
            output += "  Attributes:\n"
            for (key, value) in attributes {
                output += "    \(key): \(value)\n"
            }
        }
        if let computed = info["computed"] as? [String: Any], !computed.isEmpty {
            output += "  Computed styles:\n"
            for (key, value) in computed {
                output += "    \(key): \(value)\n"
            }
        }

        var resultMetadata: [String: AnyCodableValue] = [:]
        resultMetadata.set("element_info", value: info)
        return ToolResult.success(output: output, metadata: resultMetadata)
    }
}

// MARK: Text Selection Tool

struct BrowserSelectTextTool: BrowserAutomationTool {
    static var name: String { "browser_select_text" }
    static var description: String {
        "Select text between two elements. Useful for copying text ranges."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "start_index", type: .int, description: "Start element index", required: true),
            ToolParameter(name: "end_index", type: .int, description: "End element index", required: true)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        guard let startIndex = arguments["start_index"] as? Int,
              let endIndex = arguments["end_index"] as? Int else {
            throw ToolError.missingRequiredArgument("start_index and end_index")
        }

        let action = try await automation.selectText(startIndex: startIndex, endIndex: endIndex)
        let snapshot = try? await automation.captureSnapshot()

        var output = action.description
        if let selectedText = action.details["selectedText"] as? String {
            output += "\n\nSelected text: \(selectedText)"
        }

        return ToolResult.success(
            output: output,
            metadata: metadata(from: action, snapshot: snapshot)
        )
    }
}

// MARK: File Upload Tool

struct BrowserUploadFileTool: BrowserAutomationTool {
    static var name: String { "browser_upload_file" }
    static var description: String {
        "Trigger file upload for a file input element. Note: Actual file selection may require OS-level interaction."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "index", type: .int, description: "File input element index", required: true),
            ToolParameter(name: "file_path", type: .string, description: "Path to the file to upload", required: true)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        guard let index = arguments["index"] as? Int,
              let filePath = arguments["file_path"] as? String else {
            throw ToolError.missingRequiredArgument("index and file_path")
        }

        let action = try await automation.uploadFile(index: index, filePath: filePath)
        let snapshot = try? await automation.captureSnapshot()
        return ToolResult.success(
            output: action.description,
            metadata: metadata(from: action, snapshot: snapshot)
        )
    }
}

// MARK: Tab Management Tools

struct BrowserNewTabTool: BrowserAutomationTool {
    static var name: String { "browser_new_tab" }
    static var description: String {
        "Open a new browser tab, optionally navigating to a URL."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "url", type: .string, description: "URL to load in new tab (optional)", required: false)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        let url = arguments["url"] as? String

        let tabIndex = try await automation.newTab(url: url)
        return ToolResult.success(
            output: "Opened new tab (index \(tabIndex))" + (url != nil ? " with URL: \(url!)" : ""),
            metadata: ["tab_index": AnyCodableValue(tabIndex)]
        )
    }
}

struct BrowserSwitchTabTool: BrowserAutomationTool {
    static var name: String { "browser_switch_tab" }
    static var description: String {
        "Switch to a different browser tab by index."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "tab_index", type: .int, description: "Tab index to switch to", required: true)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        guard let tabIndex = arguments["tab_index"] as? Int else {
            throw ToolError.missingRequiredArgument("tab_index")
        }

        try await automation.switchTab(tabIndex: tabIndex)
        let snapshot = try await automation.captureSnapshot()
        return ToolResult.success(
            output: "Switched to tab \(tabIndex): \(snapshot.url)",
            metadata: metadata(from: snapshot)
        )
    }
}

struct BrowserCloseTabTool: BrowserAutomationTool {
    static var name: String { "browser_close_tab" }
    static var description: String {
        "Close a browser tab. Closes current tab if no index specified."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "tab_index", type: .int, description: "Tab index to close (current if not specified)", required: false)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        let tabIndex = arguments["tab_index"] as? Int

        try await automation.closeTab(tabIndex: tabIndex)
        return ToolResult.success(
            output: tabIndex != nil ? "Closed tab \(tabIndex!)" : "Closed current tab",
            metadata: [:]
        )
    }
}

struct BrowserGetTabsTool: BrowserAutomationTool {
    static var name: String { "browser_get_tabs" }
    static var description: String {
        "Get a list of all open browser tabs with their URLs and titles."
    }
    static var parameters: [ToolParameter] { [] }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        let tabs = try await automation.getTabs()

        var output = "Open tabs:\n"
        for tab in tabs {
            output += "[\(tab.index)] \(tab.title)\n    \(tab.url)\n"
        }

        let tabsData = tabs.map { ["index": $0.index, "url": $0.url, "title": $0.title] }
        var resultMetadata: [String: AnyCodableValue] = [:]
        resultMetadata.set("tabs", value: tabsData)
        return ToolResult.success(output: output, metadata: resultMetadata)
    }
}

// MARK: Cookies Tool

struct BrowserGetCookiesTool: BrowserAutomationTool {
    static var name: String { "browser_get_cookies" }
    static var description: String {
        "Get cookies for the current page, optionally filtered by domain."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "domain", type: .string, description: "Filter cookies by domain (optional)", required: false)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        let domain = arguments["domain"] as? String

        let cookies = try await automation.getCookies(domain: domain)

        if cookies.isEmpty {
            return ToolResult.success(
                output: "No cookies found" + (domain != nil ? " for domain \(domain!)" : ""),
                metadata: [:]
            )
        }

        var output = "Cookies" + (domain != nil ? " for \(domain!)" : "") + ":\n"
        for cookie in cookies {
            if let name = cookie["name"] as? String,
               let value = cookie["value"] as? String {
                output += "  \(name): \(value.prefix(50))\n"
            }
        }

        var resultMetadata: [String: AnyCodableValue] = [:]
        resultMetadata.set("cookies", value: cookies)
        return ToolResult.success(output: output, metadata: resultMetadata)
    }
}

// MARK: Element Screenshot Tool

struct BrowserScreenshotElementTool: BrowserAutomationTool {
    static var name: String { "browser_screenshot_element" }
    static var description: String {
        "Take a screenshot of a specific element."
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "index", type: .int, description: "Element index to screenshot", required: true)
        ]
    }
    static var examples: [ToolExample] { [] }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        guard let index = arguments["index"] as? Int else {
            throw ToolError.missingRequiredArgument("index")
        }

        let screenshotData = try await automation.screenshotElement(index: index)

        var resultMetadata: [String: AnyCodableValue] = [:]
        if let data = screenshotData {
            resultMetadata.set("screenshot_base64", value: data.base64EncodedString())
        }

        return ToolResult.success(
            output: screenshotData != nil ? "Captured screenshot of element \(index)" : "Failed to capture element screenshot",
            metadata: resultMetadata
        )
    }
}

// MARK: - 2-Layer Scroll System Tools

struct BrowserGetOutlineTool: BrowserAutomationTool {
    static var name: String { "browser_get_outline" }
    static var description: String {
        """
        Get a structured outline of the page including all headings (h1, h2, h3) and anchors with their absolute Y positions.

        USE THIS FOR:
        - Understanding page structure before navigating
        - Jumping to specific sections without incremental scrolling
        - Finding table of contents or navigation links
        - Planning efficient navigation paths
        - Reducing API calls by targeting specific content

        Returns array of { type, text, y, selector } entries sorted by Y position.
        """
    }
    static var parameters: [ToolParameter] { [] }
    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Get page outline for navigation",
                arguments: [:],
                expectedOutput: "Returns structured list of headings and anchors with Y positions"
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()

        let action = try await automation.getPageOutline()

        var output = "Page outline:\n"
        if let outline = action.details["outline"] as? [[String: Any]] {
            for item in outline {
                if let type = item["type"] as? String,
                   let text = (item["text"] as? String)?.prefix(80),
                   let y = item["y"] as? Int {
                    let icon = type == "h1" ? "#" : type == "h2" ? "##" : type == "h3" ? "###" : "🔗"
                    output += "\(icon) \(text) (Y: \(y))\n"
                }
            }
            output += "\nTotal items: \(outline.count)"
        }

        var resultMetadata: [String: AnyCodableValue] = [:]
        resultMetadata.set("outline", value: action.details["outline"])
        if let snapshot = try? await automation.captureSnapshot() {
            resultMetadata.merge(metadata(from: snapshot)) { $1 }
        }

        return ToolResult.success(output: output, metadata: resultMetadata)
    }
}

struct BrowserScrollToTextTool: BrowserAutomationTool {
    static var name: String { "browser_scroll_to_text" }
    static var description: String {
        """
        Jump directly to text on the page, scrolling it into view. More efficient than incremental scrolling.

        USE THIS FOR:
        - Finding specific content without manual scrolling
        - Jumping to known text markers
        - Navigating to specific sections by their content
        - Reducing the number of scroll operations needed

        The page will be scrolled so the text is centered in the viewport.
        """
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "text", type: .string, description: "Text to search for", required: true),
            ToolParameter(name: "occurrence", type: .int, description: "Which occurrence to scroll to (1-based, default 1)", required: false)
        ]
    }
    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Scroll to first occurrence of text",
                arguments: ["text": AnyCodableValue("Contact Us")],
                expectedOutput: "Scrolls page to center the first 'Contact Us' text"
            ),
            ToolExample(
                description: "Scroll to second occurrence",
                arguments: ["text": AnyCodableValue("Privacy Policy"), "occurrence": AnyCodableValue(2)],
                expectedOutput: "Scrolls to the second 'Privacy Policy' text"
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()

        guard let text = arguments["text"] as? String else {
            throw ToolError.missingRequiredArgument("text")
        }
        let occurrence = (arguments["occurrence"] as? Int) ?? 1

        let action = try await automation.scrollToText(text, occurrence: occurrence)
        let snapshot = try? await automation.captureSnapshot()

        return ToolResult.success(
            output: action.description,
            metadata: metadata(from: action, snapshot: snapshot)
        )
    }
}

struct BrowserScrollToSelectorTool: BrowserAutomationTool {
    static var name: String { "browser_scroll_to_selector" }
    static var description: String {
        """
        Jump directly to an element matching a CSS selector, scrolling it into view.

        USE THIS FOR:
        - Navigating to specific elements by ID, class, or tag
        - Jumping to sections with known selectors
        - Scrolling to anchors, footers, headers, or specific UI elements
        - Precise navigation when you know the element's selector

        The element will be centered in the viewport after scrolling.
        """
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "selector", type: .string, description: "CSS selector to scroll to", required: true)
        ]
    }
    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Scroll to footer",
                arguments: ["selector": AnyCodableValue("footer")],
                expectedOutput: "Scrolls to center the footer element"
            ),
            ToolExample(
                description: "Scroll to element by ID",
                arguments: ["selector": AnyCodableValue("#main-content")],
                expectedOutput: "Scrolls to center the element with ID 'main-content'"
            ),
            ToolExample(
                description: "Scroll to first article",
                arguments: ["selector": AnyCodableValue("article:first-of-type")],
                expectedOutput: "Scrolls to center the first article element"
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()

        guard let selector = arguments["selector"] as? String else {
            throw ToolError.missingRequiredArgument("selector")
        }

        let action = try await automation.scrollToSelector(selector)
        let snapshot = try? await automation.captureSnapshot()

        return ToolResult.success(
            output: action.description,
            metadata: metadata(from: action, snapshot: snapshot)
        )
    }
}

struct BrowserScrollToYTool: BrowserAutomationTool {
    static var name: String { "browser_scroll_to_y" }
    static var description: String {
        """
        Scroll to an absolute Y position on the page. This is the most deterministic way to scroll.

        USE THIS FOR:
        - Jumping to specific Y coordinates from get_outline
        - Precise, repeatable scrolling
        - Navigating to known positions on the page
        - Combining with get_outline for efficient navigation

        The page will scroll so the Y position is at the top of the viewport.
        """
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "y", type: .int, description: "Absolute Y position to scroll to (in pixels)", required: true)
        ]
    }
    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Scroll to Y position 420 (from get_outline)",
                arguments: ["y": AnyCodableValue(420)],
                expectedOutput: "Scrolls page to Y=420, positioning that point at viewport top"
            ),
            ToolExample(
                description: "Scroll to Y position 1600",
                arguments: ["y": AnyCodableValue(1600)],
                expectedOutput: "Scrolls page to Y=1600"
            ),
            ToolExample(
                description: "Scroll to top of page",
                arguments: ["y": AnyCodableValue(0)],
                expectedOutput: "Scrolls to top of page"
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()

        guard let y = arguments["y"] as? Int else {
            throw ToolError.missingRequiredArgument("y")
        }

        let action = try await automation.scrollToAbsoluteY(y)
        let snapshot = try? await automation.captureSnapshot()

        var resultMetadata = metadata(from: action, snapshot: snapshot)
        resultMetadata.set("scroll_y", value: y)

        return ToolResult.success(
            output: "Scrolled to Y=\(y)",
            metadata: resultMetadata
        )
    }
}

struct BrowserWaitTool: BrowserAutomationTool {
    static var name: String { "browser_wait" }
    static var description: String {
        """
        Wait for a specified amount of time. Useful for waiting for animations, page updates, or dynamic content loading.

        USE THIS FOR:
        - Waiting for animations to complete after interactions
        - Allowing time for page re-renders after clicking sort/filter buttons
        - Waiting for dynamic content to load
        - Pausing between actions when needed

        Prefer specific wait tools (wait_for_element, wait_for_navigation) when possible, as they are more efficient.
        """
    }
    static var parameters: [ToolParameter] {
        [
            ToolParameter(name: "ms", type: .int, description: "Time to wait in milliseconds (1-10000)", required: false)
        ]
    }
    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Wait 300ms for animation",
                arguments: ["ms": AnyCodableValue(300)],
                expectedOutput: "Waits 300ms then continues"
            ),
            ToolExample(
                description: "Wait 1 second for page update",
                arguments: ["ms": AnyCodableValue(1000)],
                expectedOutput: "Waits 1000ms (1 second) then continues"
            ),
            ToolExample(
                description: "Wait with default time",
                arguments: [:],
                expectedOutput: "Waits 500ms (default) then continues"
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        _ = try await automation.ensureConnected()

        // Clamp between 1ms and 10 seconds
        let ms = max(1, min(10000, (arguments["ms"] as? Int) ?? 500))

        // Wait in Task.sleep
        try await Task.sleep(nanoseconds: UInt64(ms * 1_000_000))

        return ToolResult.success(
            output: "Waited \(ms)ms",
            metadata: ["waited_ms": AnyCodableValue(ms)]
        )
    }
}
