//
//  BrowserAutomationProtocol.swift
//  Ollama UI
//
//  Protocol defining the browser automation interface.
//  Allows swapping between Docker+Browserless and native WKWebView implementations.
//

import Foundation

/// Protocol for browser automation implementations.
/// Both BrowserAutomationManager (Docker) and WKBrowserAutomationManager (native) conform to this.
@MainActor
protocol BrowserAutomationProtocol: ObservableObject {
    /// Current connection state
    var state: BrowserAutomationState { get }

    /// Ensure the browser is connected and ready
    func ensureConnected() async throws

    /// Disconnect from the browser
    func disconnect()

    /// Navigate to a URL with optional timeout
    func navigate(to url: String, timeout: TimeInterval) async throws

    /// Capture a snapshot of the current page
    /// - Parameters:
    ///   - limitElements: Maximum number of interactive elements to extract (default 30)
    ///   - contentLimit: Maximum characters for structured content extraction (default 5000)
    func captureSnapshot(limitElements: Int, contentLimit: Int) async throws -> BrowserSnapshot

    /// Capture only a screenshot
    func captureScreenshotOnly() async throws -> Data?

    /// Click an element by index or coordinates
    func clickElement(index: Int?, x: Double?, y: Double?) async throws -> BrowserActionResult

    /// Input text into an element
    func inputText(index: Int?, x: Double?, y: Double?, text: String, pressEnter: Bool) async throws -> BrowserActionResult

    /// Move the mouse to coordinates
    func moveMouse(x: Double, y: Double) async throws -> BrowserActionResult

    /// Scroll the page
    func scroll(direction: String, jumpToEdge: Bool) async throws -> BrowserActionResult

    /// Press a keyboard key
    func pressKey(_ key: String) async throws -> BrowserActionResult

    /// Select an option in a dropdown
    func selectOption(index: Int, option: Int) async throws -> BrowserActionResult

    /// Execute JavaScript code
    func executeJavaScript(_ source: String) async throws -> (String, [String: Any])

    /// Read console messages
    func readConsole(maxLines: Int) async throws -> [[String: Any]]

    /// Restart the browser and navigate to a URL
    func restartAndNavigate(to url: String) async throws

    // MARK: - Phase 6: New Browser Tools

    // Navigation
    /// Navigate back in browser history
    func goBack() async throws

    /// Navigate forward in browser history
    func goForward() async throws

    /// Refresh/reload the current page
    func refresh(hard: Bool) async throws

    // Horizontal Scrolling
    /// Scroll the page horizontally
    func scrollHorizontal(direction: String, jumpToEdge: Bool) async throws -> BrowserActionResult

    // Mouse Actions
    /// Hover over an element to trigger tooltips/menus
    func hoverElement(index: Int?, x: Double?, y: Double?) async throws -> BrowserActionResult

    /// Double-click an element
    func doubleClickElement(index: Int?, x: Double?, y: Double?) async throws -> BrowserActionResult

    /// Right-click an element to open context menu
    func rightClickElement(index: Int?, x: Double?, y: Double?) async throws -> BrowserActionResult

    /// Drag and drop from one element to another
    func dragAndDrop(fromIndex: Int, toIndex: Int) async throws -> BrowserActionResult

    // Focus
    /// Focus an element without clicking
    func focusElement(index: Int) async throws -> BrowserActionResult

    /// Remove focus from the currently focused element
    func blurActiveElement() async throws -> BrowserActionResult

    // Wait
    /// Wait for an element matching selector to appear
    func waitForElement(selector: String, timeout: TimeInterval) async throws -> BrowserActionResult

    /// Wait for page navigation to complete
    func waitForNavigation(timeout: TimeInterval) async throws

    // Inspection
    /// Get detailed information about an element
    func getElementInfo(index: Int, attributes: [String]?) async throws -> [String: Any]

    // Text Selection
    /// Select text between two elements/positions
    func selectText(startIndex: Int, endIndex: Int) async throws -> BrowserActionResult

    // File Upload
    /// Upload a file to a file input element
    func uploadFile(index: Int, filePath: String) async throws -> BrowserActionResult

    // Tab Management
    /// Open a new browser tab
    func newTab(url: String?) async throws -> Int

    /// Switch to a specific tab by index
    func switchTab(tabIndex: Int) async throws

    /// Close a tab
    func closeTab(tabIndex: Int?) async throws

    /// Get list of open tabs
    func getTabs() async throws -> [(index: Int, url: String, title: String)]

    // Cookies
    /// Get cookies for the current page
    func getCookies(domain: String?) async throws -> [[String: Any]]

    // Element Screenshot
    /// Take a screenshot of a specific element
    func screenshotElement(index: Int) async throws -> Data?

    // MARK: - 2-Layer Scroll System

    /// Detect and cache the primary scroll container
    func detectPrimaryScroller() async throws -> BrowserActionResult

    /// Scroll to an absolute Y position (deterministic)
    func scrollToAbsoluteY(_ y: Int) async throws -> BrowserActionResult

    /// Get page outline with headings and anchors
    func getPageOutline() async throws -> BrowserActionResult

    /// Scroll to find specific text
    func scrollToText(_ text: String, occurrence: Int) async throws -> BrowserActionResult

    /// Scroll to a CSS selector
    func scrollToSelector(_ selector: String) async throws -> BrowserActionResult
}

/// Unified state enum for browser automation
enum BrowserAutomationState: Equatable {
    case idle
    case connecting
    case connected
    case error(String)
}

/// Extension to provide default parameter values and fallback implementations
extension BrowserAutomationProtocol {
    func navigate(to url: String) async throws {
        try await navigate(to: url, timeout: 5.0)
    }

    func captureSnapshot() async throws -> BrowserSnapshot {
        try await captureSnapshot(limitElements: 30, contentLimit: 5000)
    }

    func captureSnapshot(limitElements: Int) async throws -> BrowserSnapshot {
        try await captureSnapshot(limitElements: limitElements, contentLimit: 5000)
    }

    func refresh() async throws {
        try await refresh(hard: false)
    }

    func scrollHorizontal(direction: String) async throws -> BrowserActionResult {
        try await scrollHorizontal(direction: direction, jumpToEdge: false)
    }

    func waitForElement(selector: String) async throws -> BrowserActionResult {
        try await waitForElement(selector: selector, timeout: 10.0)
    }

    func waitForNavigation() async throws {
        try await waitForNavigation(timeout: 10.0)
    }

    func getElementInfo(index: Int) async throws -> [String: Any] {
        try await getElementInfo(index: index, attributes: nil)
    }

    func newTab() async throws -> Int {
        try await newTab(url: nil)
    }

    func closeTab() async throws {
        try await closeTab(tabIndex: nil)
    }

    func getCookies() async throws -> [[String: Any]] {
        try await getCookies(domain: nil)
    }

    // Default "not implemented" fallbacks for Docker implementation
    func goBack() async throws {
        throw BrowserAutomationError.requestFailed("goBack not implemented for this browser")
    }

    func goForward() async throws {
        throw BrowserAutomationError.requestFailed("goForward not implemented for this browser")
    }

    func refresh(hard: Bool) async throws {
        throw BrowserAutomationError.requestFailed("refresh not implemented for this browser")
    }

    func scrollHorizontal(direction: String, jumpToEdge: Bool) async throws -> BrowserActionResult {
        throw BrowserAutomationError.requestFailed("scrollHorizontal not implemented for this browser")
    }

    func hoverElement(index: Int?, x: Double?, y: Double?) async throws -> BrowserActionResult {
        throw BrowserAutomationError.requestFailed("hoverElement not implemented for this browser")
    }

    func doubleClickElement(index: Int?, x: Double?, y: Double?) async throws -> BrowserActionResult {
        throw BrowserAutomationError.requestFailed("doubleClickElement not implemented for this browser")
    }

    func rightClickElement(index: Int?, x: Double?, y: Double?) async throws -> BrowserActionResult {
        throw BrowserAutomationError.requestFailed("rightClickElement not implemented for this browser")
    }

    func dragAndDrop(fromIndex: Int, toIndex: Int) async throws -> BrowserActionResult {
        throw BrowserAutomationError.requestFailed("dragAndDrop not implemented for this browser")
    }

    func focusElement(index: Int) async throws -> BrowserActionResult {
        throw BrowserAutomationError.requestFailed("focusElement not implemented for this browser")
    }

    func blurActiveElement() async throws -> BrowserActionResult {
        throw BrowserAutomationError.requestFailed("blurActiveElement not implemented for this browser")
    }

    func waitForElement(selector: String, timeout: TimeInterval) async throws -> BrowserActionResult {
        throw BrowserAutomationError.requestFailed("waitForElement not implemented for this browser")
    }

    func waitForNavigation(timeout: TimeInterval) async throws {
        throw BrowserAutomationError.requestFailed("waitForNavigation not implemented for this browser")
    }

    func getElementInfo(index: Int, attributes: [String]?) async throws -> [String: Any] {
        throw BrowserAutomationError.requestFailed("getElementInfo not implemented for this browser")
    }

    func selectText(startIndex: Int, endIndex: Int) async throws -> BrowserActionResult {
        throw BrowserAutomationError.requestFailed("selectText not implemented for this browser")
    }

    func uploadFile(index: Int, filePath: String) async throws -> BrowserActionResult {
        throw BrowserAutomationError.requestFailed("uploadFile not implemented for this browser")
    }

    func newTab(url: String?) async throws -> Int {
        throw BrowserAutomationError.requestFailed("newTab not implemented for this browser")
    }

    func switchTab(tabIndex: Int) async throws {
        throw BrowserAutomationError.requestFailed("switchTab not implemented for this browser")
    }

    func closeTab(tabIndex: Int?) async throws {
        throw BrowserAutomationError.requestFailed("closeTab not implemented for this browser")
    }

    func getTabs() async throws -> [(index: Int, url: String, title: String)] {
        throw BrowserAutomationError.requestFailed("getTabs not implemented for this browser")
    }

    func getCookies(domain: String?) async throws -> [[String: Any]] {
        throw BrowserAutomationError.requestFailed("getCookies not implemented for this browser")
    }

    func screenshotElement(index: Int) async throws -> Data? {
        throw BrowserAutomationError.requestFailed("screenshotElement not implemented for this browser")
    }

    // Convenience defaults for 2-Layer Scroll System
    func scrollToText(_ text: String) async throws -> BrowserActionResult {
        try await scrollToText(text, occurrence: 1)
    }

    // Default "not implemented" fallbacks for 2-Layer Scroll System
    func detectPrimaryScroller() async throws -> BrowserActionResult {
        throw BrowserAutomationError.requestFailed("detectPrimaryScroller not implemented for this browser")
    }

    func scrollToAbsoluteY(_ y: Int) async throws -> BrowserActionResult {
        throw BrowserAutomationError.requestFailed("scrollToAbsoluteY not implemented for this browser")
    }

    func getPageOutline() async throws -> BrowserActionResult {
        throw BrowserAutomationError.requestFailed("getPageOutline not implemented for this browser")
    }

    func scrollToText(_ text: String, occurrence: Int) async throws -> BrowserActionResult {
        throw BrowserAutomationError.requestFailed("scrollToText not implemented for this browser")
    }

    func scrollToSelector(_ selector: String) async throws -> BrowserActionResult {
        throw BrowserAutomationError.requestFailed("scrollToSelector not implemented for this browser")
    }
}
