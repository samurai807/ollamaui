//
//  WebViewFactory.swift
//  Ollama UI
//
//  Fast WKWebView configuration factory with content blocking support
//

import Foundation
import WebKit
import AppKit

/// Content blocking modes with different performance/privacy tradeoffs
enum BlockingMode: String, CaseIterable, Identifiable {
    case off
    case balanced
    case fast

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: return "Off"
        case .balanced: return "Balanced"
        case .fast: return "Fast"
        }
    }

    var description: String {
        switch self {
        case .off: return "No blocking - standard browsing"
        case .balanced: return "Block trackers & ads, keep images"
        case .fast: return "Block ads, trackers, images, media - fastest"
        }
    }
}

/// Factory for creating optimized WKWebView instances with content blocking
final class WebViewFactory {

    /// Create a WKWebView with the specified blocking mode
    /// - Parameters:
    ///   - mode: Content blocking mode (off, balanced, fast)
    ///   - ruleList: Optional pre-compiled content rule list
    ///   - frame: Initial frame for the webview (defaults to 1440x900)
    /// - Returns: Configured WKWebView instance
    static func makeWebView(mode: BlockingMode,
                            ruleList: WKContentRuleList? = nil,
                            frame: NSRect = NSRect(x: 0, y: 0, width: 1440, height: 900)) -> WKWebView {
        let config = WKWebViewConfiguration()

        // 1) Data store: nonpersistent == best privacy + less cookie baggage
        switch mode {
        case .fast:
            config.websiteDataStore = .nonPersistent()
        case .balanced:
            config.websiteDataStore = .default()
        case .off:
            config.websiteDataStore = .default()
        }

        // 2) Preferences / policies for perf + annoyance reduction
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.defaultWebpagePreferences.preferredContentMode = .recommended

        // Enable developer extras for debugging
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")

        // Autoplay kills perf; stop it unless user taps
        config.mediaTypesRequiringUserActionForPlayback = [.audio, .video]

        // Turn off things that can add overhead or surface area
        // NOTE: Availability differs by macOS version; keep guarded
        if #available(macOS 13.3, *) {
            config.preferences.isElementFullscreenEnabled = false
        }

        // 3) Attach content blocking list (compiled by WebKit)
        if let ruleList = ruleList {
            config.userContentController.add(ruleList)
        }

        let webView = WKWebView(frame: frame, configuration: config)

        // Helps perceived speed on first load
        webView.allowsMagnification = true

        // Set a reasonable user agent for better compatibility
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

        // Enable Web Inspector (macOS 13.3+)
        if #available(macOS 13.3, *) {
            webView.isInspectable = true
        }

        return webView
    }

    /// Create a WebView configuration for automation use
    /// - Parameters:
    ///   - mode: Content blocking mode
    ///   - ruleList: Optional pre-compiled content rule list
    /// - Returns: Configured WKWebViewConfiguration
    static func makeConfiguration(mode: BlockingMode,
                                   ruleList: WKContentRuleList? = nil) -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()

        // Data store selection
        switch mode {
        case .fast:
            config.websiteDataStore = .nonPersistent()
        case .balanced, .off:
            config.websiteDataStore = .default()
        }

        // Preferences
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")

        // Media autoplay
        config.mediaTypesRequiringUserActionForPlayback = [.audio, .video]

        // Fullscreen
        if #available(macOS 13.3, *) {
            config.preferences.isElementFullscreenEnabled = mode == .off
        }

        // Content blocking
        if let ruleList = ruleList {
            config.userContentController.add(ruleList)
        }

        return config
    }
}
