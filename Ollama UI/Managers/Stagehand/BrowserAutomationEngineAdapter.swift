//
//  BrowserAutomationEngineAdapter.swift
//  Ollama UI
//
//  Adapts BrowserAutomationProtocol to Stagehand's BrowserEngine protocol.
//

import Foundation
import WebKit
import Stagehand

// MARK: - Browser Automation Engine Adapter

/// Adapts BrowserAutomationProtocol to Stagehand's BrowserEngine protocol
@MainActor
final class BrowserAutomationEngineAdapter: BrowserEngine, @unchecked Sendable {
    private let automation: any BrowserAutomationProtocol
    private var pages: [BrowserAutomationPageAdapter] = []
    private var _state: BrowserState = .idle

    var state: BrowserState {
        _state
    }

    init(automation: any BrowserAutomationProtocol) {
        self.automation = automation
    }

    func initialize() async throws {
        _state = .initializing
        do {
            try await automation.ensureConnected()
            _state = .ready

            // Create initial page
            let initialPage = BrowserAutomationPageAdapter(
                automation: automation,
                pageID: "main-\(UUID().uuidString.prefix(8))"
            )
            pages.append(initialPage)
        } catch {
            _state = .error(error)
            throw error
        }
    }

    func navigate(to url: URL, timeout: TimeInterval) async throws {
        _state = .navigating
        do {
            try await automation.navigate(to: url.absoluteString, timeout: timeout)
            _state = .ready
        } catch {
            _state = .error(error)
            throw error
        }
    }

    func executeJavaScript<T: Codable>(_ script: String) async throws -> T {
        let (result, _) = try await automation.executeJavaScript(script)

        // Parse the result string as JSON
        guard let data = result.data(using: .utf8) else {
            throw BrowserError.scriptExecutionError("Could not encode result as UTF-8")
        }

        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            // If direct decode fails, try wrapping primitive types
            if T.self == String.self {
                return result as! T
            }
            throw BrowserError.scriptExecutionError("Failed to decode result: \(error.localizedDescription)")
        }
    }

    func captureScreenshot() async throws -> Data {
        guard let data = try await automation.captureScreenshotOnly() else {
            throw BrowserError.screenshotFailed
        }
        return data
    }

    func getCurrentURL() async throws -> URL {
        let snapshot = try await automation.captureSnapshot()
        guard let url = URL(string: snapshot.url) else {
            throw StagehandError.navigationFailed("Invalid URL: \(snapshot.url)")
        }
        return url
    }

    func getPageTitle() async throws -> String {
        let snapshot = try await automation.captureSnapshot()
        return snapshot.title
    }

    func waitForDOMSettle(timeout: TimeInterval) async throws {
        // Use waitForNavigation as proxy for DOM settle
        try await automation.waitForNavigation(timeout: timeout)
    }

    func createPage() async throws -> BrowserPage {
        // Create a new tab in the browser
        _ = try await automation.newTab(url: nil)
        let page = BrowserAutomationPageAdapter(
            automation: automation,
            pageID: "page-\(UUID().uuidString.prefix(8))"
        )
        pages.append(page)
        return page
    }

    func getPages() -> [BrowserPage] {
        return pages
    }

    func closeAllPages() async throws {
        // Close all tabs except the first
        let tabs = try await automation.getTabs()
        for tab in tabs.reversed() where tab.index > 0 {
            try await automation.closeTab(tabIndex: tab.index)
        }
        pages.removeAll(keepingCapacity: true)
    }
}
