//
//  BrowserTab.swift
//  Ollama UI
//
//  Browser tab model for multi-tab browsing support
//

import Foundation
import WebKit
import AppKit

/// Represents a browser tab with its own WKWebView instance
struct BrowserTab: Identifiable, Equatable {
    let id: UUID
    var url: URL?
    var title: String
    var favicon: NSImage?
    var isLoading: Bool
    var canGoBack: Bool
    var canGoForward: Bool

    // Each tab has its own WKWebView - stored separately to avoid Equatable issues
    // The webView is managed by BrowserTabManager

    init(
        id: UUID = UUID(),
        url: URL? = nil,
        title: String = "New Tab",
        favicon: NSImage? = nil,
        isLoading: Bool = false,
        canGoBack: Bool = false,
        canGoForward: Bool = false
    ) {
        self.id = id
        self.url = url
        self.title = title
        self.favicon = favicon
        self.isLoading = isLoading
        self.canGoBack = canGoBack
        self.canGoForward = canGoForward
    }

    static func == (lhs: BrowserTab, rhs: BrowserTab) -> Bool {
        lhs.id == rhs.id &&
        lhs.url == rhs.url &&
        lhs.title == rhs.title &&
        lhs.isLoading == rhs.isLoading &&
        lhs.canGoBack == rhs.canGoBack &&
        lhs.canGoForward == rhs.canGoForward
    }
}

/// Manages browser tabs and their associated WKWebViews
@MainActor
final class BrowserTabManager: NSObject, ObservableObject {
    @Published var tabs: [BrowserTab] = []
    @Published var activeTabId: UUID?

    // Store WKWebViews separately keyed by tab ID
    private var webViews: [UUID: WKWebView] = [:]

    // Delegate for navigation events
    weak var navigationDelegate: WKNavigationDelegate?

    var activeTabIndex: Int? {
        guard let activeId = activeTabId else { return nil }
        return tabs.firstIndex(where: { $0.id == activeId })
    }

    var activeTab: BrowserTab? {
        guard let activeId = activeTabId else { return nil }
        return tabs.first(where: { $0.id == activeId })
    }

    var activeWebView: WKWebView? {
        guard let activeId = activeTabId else { return nil }
        return webViews[activeId]
    }

    override init() {
        super.init()
    }

    // MARK: - Tab Operations

    /// Create a new tab with optional URL
    @discardableResult
    func createTab(url: URL? = nil, makeActive: Bool = true) -> BrowserTab {
        let tab = BrowserTab(
            url: url,
            title: url?.host ?? "New Tab",
            isLoading: url != nil
        )

        // Create WKWebView for this tab
        let webView = createWebView()
        webViews[tab.id] = webView

        tabs.append(tab)

        if makeActive {
            activeTabId = tab.id
        }

        // Navigate if URL provided
        if let url = url {
            webView.load(URLRequest(url: url))
        }

        return tab
    }

    /// Close a tab by ID
    func closeTab(id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }

        // Clean up webview
        webViews[id]?.stopLoading()
        webViews.removeValue(forKey: id)

        tabs.remove(at: index)

        // Update active tab if needed
        if activeTabId == id {
            if tabs.isEmpty {
                activeTabId = nil
            } else {
                // Select previous tab, or first if we closed the first one
                let newIndex = max(0, index - 1)
                activeTabId = tabs[safe: newIndex]?.id ?? tabs.first?.id
            }
        }
    }

    /// Switch to a tab by ID
    func switchToTab(id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        activeTabId = id
    }

    /// Switch to tab by index
    func switchToTab(at index: Int) {
        guard let tab = tabs[safe: index] else { return }
        activeTabId = tab.id
    }

    /// Move tab from one position to another
    func moveTab(from sourceIndex: Int, to destinationIndex: Int) {
        guard sourceIndex != destinationIndex,
              sourceIndex >= 0, sourceIndex < tabs.count,
              destinationIndex >= 0, destinationIndex < tabs.count else { return }

        let tab = tabs.remove(at: sourceIndex)
        tabs.insert(tab, at: destinationIndex)
    }

    /// Get the WebView for a specific tab
    func webView(for tabId: UUID) -> WKWebView? {
        return webViews[tabId]
    }

    /// Navigate active tab to URL
    func navigate(to urlString: String) {
        guard let activeId = activeTabId,
              let webView = webViews[activeId] else { return }

        var finalUrlString = urlString.trimmingCharacters(in: .whitespacesAndNewlines)

        // Add https:// if no scheme specified
        if !finalUrlString.contains("://") {
            if finalUrlString.contains(".") && !finalUrlString.contains(" ") {
                finalUrlString = "https://" + finalUrlString
            } else {
                // Treat as search query
                let encoded = finalUrlString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? finalUrlString
                finalUrlString = "https://www.google.com/search?q=\(encoded)"
            }
        }

        guard let url = URL(string: finalUrlString) else { return }

        // Update tab state
        if let index = tabs.firstIndex(where: { $0.id == activeId }) {
            tabs[index].url = url
            tabs[index].isLoading = true
        }

        webView.load(URLRequest(url: url))
    }

    /// Update tab info from its WebView
    func updateTabFromWebView(tabId: UUID) {
        guard let webView = webViews[tabId],
              let index = tabs.firstIndex(where: { $0.id == tabId }) else { return }

        tabs[index].url = webView.url
        tabs[index].title = webView.title ?? webView.url?.host ?? "New Tab"
        tabs[index].canGoBack = webView.canGoBack
        tabs[index].canGoForward = webView.canGoForward
    }

    /// Set loading state for a tab
    func setLoading(_ isLoading: Bool, for tabId: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == tabId }) else { return }
        tabs[index].isLoading = isLoading
    }

    // MARK: - Navigation Actions

    func goBack() {
        activeWebView?.goBack()
    }

    func goForward() {
        activeWebView?.goForward()
    }

    func reload() {
        activeWebView?.reload()
    }

    func stopLoading() {
        activeWebView?.stopLoading()
        if let activeId = activeTabId {
            setLoading(false, for: activeId)
        }
    }

    // MARK: - Private Helpers

    private func createWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")

        // Enable link following and interaction
        config.suppressesIncrementalRendering = false

        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), configuration: config)
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

        // Ensure user interaction is enabled
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsLinkPreview = true

        if let delegate = navigationDelegate {
            webView.navigationDelegate = delegate
        }

        return webView
    }

    /// Ensure at least one tab exists (creates default if empty)
    func ensureAtLeastOneTab() {
        if tabs.isEmpty {
            createTab()
        }
    }

    /// Clean up all tabs and webviews
    func cleanup() {
        webViews.values.forEach { $0.stopLoading() }
        webViews.removeAll()
        tabs.removeAll()
        activeTabId = nil
    }
}

// MARK: - Array Safe Subscript Extension

extension Array {
    subscript(safe index: Int) -> Element? {
        guard index >= 0 && index < count else { return nil }
        return self[index]
    }
}
