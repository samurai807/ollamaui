//
//  BrowserAutomationPageAdapter.swift
//  Ollama UI
//
//  Adapts BrowserAutomationProtocol to Stagehand's BrowserPage protocol.
//

import Foundation
import WebKit
import Stagehand

// MARK: - Browser Automation Page Adapter

/// Adapts BrowserAutomationProtocol to Stagehand's BrowserPage protocol
@MainActor
final class BrowserAutomationPageAdapter: BrowserPage, @unchecked Sendable {
    private let automation: any BrowserAutomationProtocol
    let pageID: String

    /// WKWebView is not directly accessible through BrowserAutomationProtocol
    var webView: WKWebView? {
        nil
    }

    init(automation: any BrowserAutomationProtocol, pageID: String) {
        self.automation = automation
        self.pageID = pageID
        
    }

    func navigate(to url: URL) async throws {
        
        do {
            try await automation.navigate(to: url.absoluteString, timeout: 30.0)
            
        } catch {
            
            throw error
        }
    }

    func executeJavaScript<T: Codable>(_ script: String) async throws -> T {
        let scriptPreview = String(script.prefix(100))
        pageAdapterLog("💻 [PageAdapter] executeJavaScript", [
            "type": String(describing: T.self),
            "script": scriptPreview + (script.count > 100 ? "..." : "")
        ])

        do {
            let (_, resultDict) = try await automation.executeJavaScript(script)

            // Extract the actual result from the wrapper dictionary
            // The wrapper format is: { success: true, result: <actual result> }
            guard let success = resultDict["success"] as? Bool, success else {
                let errorMsg = (resultDict["error"] as? String) ?? "Unknown error"
                
                throw BrowserError.scriptExecutionError("JavaScript execution failed: \(errorMsg)")
            }

            // Get the actual result value - it might already be the decoded type
            guard let actualResult = resultDict["result"] else {
                
                throw BrowserError.scriptExecutionError("No result returned from JavaScript")
            }

            // Handle NSNull (null in JavaScript)
            if actualResult is NSNull {
                
                throw BrowserError.scriptExecutionError("JavaScript returned null")
            }

            // Handle primitive types directly (Bool, String, numbers)
            if T.self == Bool.self {
                if let boolValue = actualResult as? Bool {
                    
                    return boolValue as! T
                } else if let boolString = actualResult as? String {
                    let result = (boolString.lowercased() == "true") as! T
                    
                    return result
                } else if let boolNumber = actualResult as? NSNumber {
                    let result = boolNumber.boolValue as! T
                    
                    return result
                }
                
                throw BrowserError.scriptExecutionError("Cannot convert \(actualResult) to Bool")
            }

            if T.self == String.self {
                let result = String(describing: actualResult) as! T
                
                return result
            }

            // Handle numbers (Int, Double)
            if T.self == Int.self {
                if let intValue = actualResult as? Int {
                    
                    return intValue as! T
                } else if let numberValue = actualResult as? NSNumber {
                    let result = numberValue.intValue as! T
                    
                    return result
                }
                
                throw BrowserError.scriptExecutionError("Cannot convert \(actualResult) to Int")
            }

            if T.self == Double.self {
                if let doubleValue = actualResult as? Double {
                    
                    return doubleValue as! T
                } else if let numberValue = actualResult as? NSNumber {
                    let result = numberValue.doubleValue as! T
                    
                    return result
                }
                
                throw BrowserError.scriptExecutionError("Cannot convert \(actualResult) to Double")
            }

            // For complex Codable types, try direct cast first (for already-decoded dicts)
            if let decoded = actualResult as? T {
                
                return decoded
            }

            // Try JSON encoding/decoding for complex types
            if let data = try? JSONSerialization.data(withJSONObject: actualResult, options: [.fragmentsAllowed]),
               let decoded = try? JSONDecoder().decode(T.self, from: data) {
                
                return decoded
            }

            
            throw BrowserError.scriptExecutionError("Failed to convert result to type \(String(describing: T.self)). Got: \(actualResult)")
        } catch let error as BrowserError {
            // Re-throw BrowserErrors as-is
            throw error
        } catch {
            
            throw error
        }
    }

    func captureSnapshot(options: SnapshotOptions) async throws -> PageSnapshot {
        pageAdapterLog("📸 [PageAdapter] captureSnapshot", [
            "maxElements": options.maxElements,
            "contentLimit": options.contentLimit
        ])

        let snapshot = try await automation.captureSnapshot(
            limitElements: options.maxElements,
            contentLimit: options.contentLimit
        )

        pageAdapterLog("  → Snapshot captured", [
            "url": snapshot.url,
            "title": snapshot.title,
            "elementCount": snapshot.elements.count
        ])

        // Convert BrowserSnapshot elements to PageSnapshot.DOMElement
        // BrowserSnapshot.Element only has: index, tag, label, x, y, width, height
        // PageSnapshot.DOMElement needs: tag, id?, classes?, text?, attributes?, xpath
        let domElements = snapshot.elements.enumerated().map { index, element in
            PageSnapshot.DOMElement(
                tag: element.tag,
                id: nil,  // Not available in BrowserSnapshot.Element
                classes: nil,  // Not available
                text: element.label,  // Use label as text
                attributes: nil,  // Not available
                xpath: "//\(element.tag)[\(index + 1)]"  // Generate synthetic xpath
            )
        }

        return PageSnapshot(
            url: snapshot.url,
            title: snapshot.title,
            elements: domElements,
            accessibilityTree: options.includeAccessibilityTree ? buildAccessibilityTree(from: snapshot) : nil,
            timestamp: Date()
        )
    }

    func click(element: ElementLocator) async throws {
        

        // Use JSON encoding to safely pass XPath to JavaScript
        let xpathJSON = String(data: try JSONEncoder().encode(element.xpath), encoding: .utf8)!

        // Use direct JavaScript to find and click the element by xpath
        let clickScript = """
        (function() {
            try {
                var xpath = \(xpathJSON);
                var result = document.evaluate(xpath, document, null, XPathResult.FIRST_ORDERED_NODE_TYPE, null);
                if (result.singleNodeValue) {
                    result.singleNodeValue.click();
                    return { success: true };
                }
                return { success: false, error: 'Element not found', xpath: xpath };
            } catch (e) {
                return { success: false, error: String(e), xpath: xpath };
            }
        })()
        """

        do {
            let (_, resultDict) = try await automation.executeJavaScript(clickScript)

            // The executeJavaScript wraps our result, so we need to extract it
            guard let wrappedResult = resultDict["result"] as? [String: Any],
                  let success = wrappedResult["success"] as? Bool, success else {
                // Try to get error info from either the wrapped result or outer result
                var errorMsg = "Unknown error"
                var xpathStr = element.xpath
                if let inner = resultDict["result"] as? [String: Any] {
                    if let err = inner["error"] as? String { errorMsg = err }
                    if let xp = inner["xpath"] as? String { xpathStr = xp }
                } else if let err = resultDict["error"] as? String {
                    errorMsg = err
                }
                
                throw StagehandError.elementNotFound("Element not found with xpath: \(xpathStr). Error: \(errorMsg)")
            }
            
        } catch {
            
            throw error
        }
    }

    func type(text: String, into element: ElementLocator?) async throws {
        let textPreview = String(text.prefix(30))
        pageAdapterLog("⌨️ [PageAdapter] type", [
            "text": textPreview + (text.count > 30 ? "..." : ""),
            "element": element?.xpath ?? "focused"
        ])

        guard let element = element else {
            // Type into currently focused element using pressKey
            
            _ = try await automation.pressKey(text)
            
            return
        }

        // Use JSON encoding to safely pass values to JavaScript
        let xpathJSON = String(data: try JSONEncoder().encode(element.xpath), encoding: .utf8)!
        let textJSON = String(data: try JSONEncoder().encode(text), encoding: .utf8)!

        let typeScript = """
        (function() {
            try {
                var xpath = \(xpathJSON);
                var text = \(textJSON);
                var result = document.evaluate(xpath, document, null, XPathResult.FIRST_ORDERED_NODE_TYPE, null);
                if (!result.singleNodeValue) {
                    return { success: false, error: 'Element not found', xpath: xpath };
                }

                var el = result.singleNodeValue;
                el.focus();

                // Clear existing value and set new text
                if (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA') {
                    el.value = text;
                } else {
                    // For contenteditable or other elements
                    el.textContent = text;
                }

                // Dispatch events to trigger any listeners
                el.dispatchEvent(new Event('input', { bubbles: true, cancelable: true }));
                el.dispatchEvent(new Event('change', { bubbles: true, cancelable: true }));
                return { success: true };
            } catch (e) {
                return { success: false, error: String(e), xpath: xpath };
            }
        })()
        """

        do {
            let (_, resultDict) = try await automation.executeJavaScript(typeScript)

            // The executeJavaScript wraps our result, so we need to extract it
            guard let wrappedResult = resultDict["result"] as? [String: Any],
                  let success = wrappedResult["success"] as? Bool, success else {
                // Try to get error info from either the wrapped result or outer result
                var errorMsg = "Unknown error"
                var xpathStr = element.xpath
                if let inner = resultDict["result"] as? [String: Any] {
                    if let err = inner["error"] as? String { errorMsg = err }
                    if let xp = inner["xpath"] as? String { xpathStr = xp }
                } else if let err = resultDict["error"] as? String {
                    errorMsg = err
                }
                
                throw StagehandError.elementNotFound("Element not found with xpath: \(xpathStr). Error: \(errorMsg)")
            }
            
        } catch {
            
            throw error
        }
    }

    func scroll(direction: ScrollDirection, amount: Double) async throws {
        let directionString: String
        switch direction {
        case .up:
            directionString = "up"
        case .down:
            directionString = "down"
        case .left, .right:
            let horizontalDirection = direction == .left ? "left" : "right"
            _ = try await automation.scrollHorizontal(direction: horizontalDirection, jumpToEdge: false)
            return
        }

        _ = try await automation.scroll(direction: directionString, jumpToEdge: false)
    }

    func getCurrentURL() async throws -> URL {
        let snapshot = try await automation.captureSnapshot()
        guard let url = URL(string: snapshot.url) else {
            throw StagehandError.navigationFailed("Invalid URL: \(snapshot.url)")
        }
        return url
    }

    func close() async throws {
        try await automation.closeTab(tabIndex: nil)
    }

    func elementExists(_ selector: String) async throws -> Bool {
        // Use JSON encoding to safely pass selector to JavaScript
        let selectorJSON = String(data: try JSONEncoder().encode(selector), encoding: .utf8)!

        let script = """
        (function() {
            try {
                var selector = \(selectorJSON);
                var result = document.evaluate(selector, document, null, XPathResult.FIRST_ORDERED_NODE_TYPE, null);
                return { exists: result.singleNodeValue !== null };
            } catch (e) {
                return { exists: false };
            }
        })()
        """

        let (_, resultDict) = try await automation.executeJavaScript(script)
        return (resultDict["exists"] as? Bool) ?? false
    }

    func waitForDOMSettle(timeout: TimeInterval) async throws {
        // Use JavaScript to wait for DOM to settle
        // Return a simple string which is reliably serializable
        let script = """
        (function() {
            return new Promise(function(resolve) {
                var timeoutMs = \(timeout * 1000);
                var startTime = Date.now();
                var lastMutationTime = startTime;

                var observer = new MutationObserver(function() {
                    lastMutationTime = Date.now();
                });

                observer.observe(document.body || document.documentElement, {
                    childList: true,
                    subtree: true,
                    attributes: true,
                    characterData: true
                });

                function checkSettled() {
                    var timeSinceLastMutation = Date.now() - lastMutationTime;
                    var elapsedTime = Date.now() - startTime;

                    if (timeSinceLastMutation >= 100) {
                        observer.disconnect();
                        resolve("settled");
                        return;
                    }

                    if (elapsedTime >= timeoutMs) {
                        observer.disconnect();
                        resolve("settled");
                        return;
                    }

                    setTimeout(checkSettled, 50);
                }

                checkSettled();
            });
        })();
        """

        // Try to execute and ignore the result - DOM settle is optional
        do {
            let _: String = try await executeJavaScript(script)
        } catch {
            // Log but don't throw - DOM settle is optional
            pageAdapterLog("  ⚠ DOM settle check failed (continuing anyway)")
        }
    }

    // MARK: - Private Helpers

    private func buildAccessibilityTree(from snapshot: BrowserSnapshot) -> PageSnapshot.AccessibilityNode? {
        guard !snapshot.elements.isEmpty else { return nil }

        return PageSnapshot.AccessibilityNode(
            role: "WebArea",
            label: snapshot.title,
            description: snapshot.url,
            children: snapshot.elements.prefix(10).map { element in
                PageSnapshot.AccessibilityNode(
                    role: element.tag,
                    label: element.label,
                    description: nil
                )
            }
        )
    }

    // MARK: - Logging Helper

    private func pageAdapterLog(_ message: String, _ details: [String: Any] = [:]) {
        let timestamp = ISO8601DateFormatter().string(from: Date())
        var output = "[\(timestamp)] \(message)"
        if !details.isEmpty {
            let detailsStr = details.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
            output += " | \(detailsStr)"
        }
        print(output)
    }
}
