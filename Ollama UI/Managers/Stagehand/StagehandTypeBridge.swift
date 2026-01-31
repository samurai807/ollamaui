//
//  StagehandTypeBridge.swift
//  Ollama UI
//
//  Type conversion utilities between Stagehand and Ollama UI types.
//

import Foundation
import Stagehand

// MARK: - Type Bridge

/// Utilities for converting between Stagehand and Ollama UI types
enum StagehandTypeBridge {

    // MARK: - Browser State Conversion

    /// Convert Stagehand BrowserState to Ollama UI BrowserAutomationState
    static func convert(_ state: Stagehand.BrowserState) -> BrowserAutomationState {
        switch state {
        case .idle:
            return .idle
        case .initializing:
            return .connecting
        case .ready:
            return .connected
        case .navigating:
            return .connected
        case .error(let error):
            return .error(error.localizedDescription)
        }
    }

    /// Convert Ollama UI BrowserAutomationState to Stagehand BrowserState
    static func convert(_ state: BrowserAutomationState) -> Stagehand.BrowserState {
        switch state {
        case .idle:
            return .idle
        case .connecting:
            return .initializing
        case .connected:
            return .ready
        case .error(let message):
            return .error(NSError(domain: "BrowserAutomation", code: -1, userInfo: [NSLocalizedDescriptionKey: message]))
        }
    }

    // MARK: - Scroll Direction Conversion

    /// Convert Stagehand ScrollDirection to string
    static func convert(_ direction: Stagehand.ScrollDirection) -> String {
        switch direction {
        case .up: return "up"
        case .down: return "down"
        case .left: return "left"
        case .right: return "right"
        }
    }

    /// Convert string to Stagehand ScrollDirection
    static func scrollDirection(from string: String) -> Stagehand.ScrollDirection {
        switch string.lowercased() {
        case "up": return .up
        case "down": return .down
        case "left": return .left
        case "right": return .right
        default: return .down
        }
    }

    // MARK: - Snapshot Conversion

    /// Convert BrowserSnapshot to Stagehand PageSnapshot
    /// Note: BrowserSnapshot.Element only has: index, tag, label, x, y, width, height
    /// so we create PageSnapshot.DOMElement with available data and synthetic xpath
    static func convert(_ snapshot: BrowserSnapshot) -> PageSnapshot {
        let elements = snapshot.elements.enumerated().map { index, element in
            PageSnapshot.DOMElement(
                tag: element.tag,
                id: nil,  // Not available in BrowserSnapshot.Element
                classes: nil,  // Not available
                text: element.label,
                attributes: nil,  // Not available
                xpath: "//\(element.tag)[\(index + 1)]"  // Synthetic xpath
            )
        }

        return PageSnapshot(
            url: snapshot.url,
            title: snapshot.title,
            elements: elements,
            accessibilityTree: nil,
            timestamp: Date()
        )
    }

    // MARK: - Action Result Conversion

    /// Convert Stagehand ActResult to legacy ActResult format
    static func convertToLegacy(_ result: Stagehand.ActResult) -> StagehandActResult {
        StagehandActResult(
            success: result.success,
            message: result.message,
            action: result.actionDescription,
            toolUsed: result.actions.first?.method,
            selector: result.actions.first?.selector,
            retryCount: 0,
            fromCache: false
        )
    }

    // MARK: - Error Conversion

    /// Convert Stagehand errors to localized messages
    static func errorMessage(from error: Error) -> String {
        error.localizedDescription
    }

    // MARK: - Configuration Conversion

    /// Create StagehandConfig from simple parameters
    static func createConfig(
        model: String,
        ollamaURL: URL = URL(string: "http://127.0.0.1:11434")!,
        verbose: Bool = false,
        cacheEnabled: Bool = true,
        timeout: TimeInterval = 30.0
    ) -> StagehandConfig {
        StagehandConfig(
            modelConfiguration: ModelConfiguration(
                provider: "ollama",
                model: model,
                baseURL: ollamaURL
            ),
            cacheEnabled: cacheEnabled,
            verbose: verbose,
            timeout: timeout
        )
    }

    // MARK: - Snapshot Options

    /// Create default SnapshotOptions
    static func defaultSnapshotOptions(
        maxElements: Int = 50,
        contentLimit: Int = 5000
    ) -> SnapshotOptions {
        SnapshotOptions(
            maxElements: maxElements,
            contentLimit: contentLimit,
            includeAccessibilityTree: true,
            includeStyles: false,
            includeShadowDOM: true
        )
    }
}

// MARK: - Action Extension

extension Stagehand.Action {
    /// Convert to dictionary for tool results
    var asDictionary: [String: Any] {
        var dict: [String: Any] = [
            "selector": selector,
            "description": description
        ]
        if let method = method {
            dict["method"] = method
        }
        if let args = arguments {
            dict["arguments"] = args
        }
        return dict
    }
}
