//
//  VoiceBrowserController.swift
//  Ollama UI
//
//  Main orchestrator for voice-controlled browser interaction
//  Connects voice input -> intent detection -> browser context -> LLM
//

import Foundation

/// Result of processing a voice command
struct VoiceCommandResult {
    let content: String
    let images: [Data]?
    let hasBrowserContext: Bool
}

/// Orchestrates voice input -> browser intent detection -> context injection -> LLM
@MainActor
final class VoiceBrowserController: ObservableObject {

    // MARK: - Published Properties

    @Published var isProcessingVoice: Bool = false
    @Published var lastDetectedIntent: VoiceIntent?
    @Published var lastError: String?

    // MARK: - Private Properties

    private let intentDetector = VoiceIntentDetector()
    private let contextProvider = BrowserContextProvider()

    // MARK: - Initialization

    init() {}

    /// Set browser automation dependency
    func setBrowserAutomation(_ automation: any BrowserAutomationProtocol) {
        contextProvider.setBrowserAutomation(automation)
    }

    // MARK: - Main Processing Method

    /// Process voice transcript and inject browser context if needed
    /// - Parameters:
    ///   - transcript: Voice transcription text
    /// - Returns: Enhanced message with browser context (if browser intent detected)
    func processVoiceCommand(transcript: String) async throws -> VoiceCommandResult {
        isProcessingVoice = true
        lastError = nil
        defer { isProcessingVoice = false }

        print("[VoiceBrowserController] Processing transcript: '\(transcript)'")

        let intent = intentDetector.detectIntent(from: transcript)
        lastDetectedIntent = intent

        print("[VoiceBrowserController] Detected intent: \(intent)")

        switch intent {
        case .browserAction(let actionType):
            // Browser intent detected - inject context
            print("[VoiceBrowserController] Browser action detected: \(actionType)")
            do {
                let context = try await contextProvider.getContext()
                print("[VoiceBrowserController] Got context - URL: \(context.url), elements: \(context.snapshot.elements.count)")

                let enhancedContent = buildEnhancedPrompt(
                    transcript: transcript,
                    actionType: actionType,
                    context: context
                )

                // Include annotated screenshot as image if available
                let images: [Data]? = context.annotatedScreenshot.map { [$0] }

                print("[VoiceBrowserController] Returning content length: \(enhancedContent.count), hasImage: \(images != nil)")

                return VoiceCommandResult(
                    content: enhancedContent,
                    images: images,
                    hasBrowserContext: true
                )
            } catch {
                // Browser context failed, but still try to process as browser intent
                // The LLM will use browser_view tool to get context itself
                print("[VoiceBrowserController] Context capture failed: \(error.localizedDescription)")
                lastError = error.localizedDescription
                let fallbackContent = buildFallbackPrompt(transcript: transcript, actionType: actionType)

                return VoiceCommandResult(
                    content: fallbackContent,
                    images: nil,
                    hasBrowserContext: false
                )
            }

        case .generalQuery:
            // No browser context needed - pass through unchanged
            print("[VoiceBrowserController] General query - no browser context")
            return VoiceCommandResult(
                content: transcript,
                images: nil,
                hasBrowserContext: false
            )
        }
    }

    // MARK: - Cache Management

    /// Called after browser action completes to invalidate cache
    func onBrowserActionCompleted() {
        contextProvider.invalidateCache()
    }

    /// Called when URL changes to invalidate cache
    func onURLChanged(_ newURL: String) {
        contextProvider.checkURLChange(newURL)
    }

    /// Force refresh browser context
    func refreshContext() async throws {
        _ = try await contextProvider.captureContext()
    }

    // MARK: - Status

    /// Check if browser context is available
    var isBrowserAvailable: Bool {
        contextProvider.isBrowserAvailable
    }

    /// Get current cached URL
    var currentURL: String? {
        contextProvider.cachedURL
    }

    // MARK: - Private Methods

    private func buildEnhancedPrompt(
        transcript: String,
        actionType: BrowserActionType,
        context: BrowserContext
    ) -> String {
        let actionHint = describeActionHint(actionType)

        return """
        [Voice Command]: \(transcript)

        [Current Browser State]
        URL: \(context.snapshot.url)
        Title: \(context.snapshot.title)

        [Clickable Elements - use the index number with browser_click tool]
        \(context.elementList)

        [Action Hint]: \(actionHint)

        Based on the voice command and browser state above, execute the appropriate browser tool.
        - Use browser_click with the element index to click on links/buttons
        - Use browser_scroll_down or browser_scroll_up to scroll
        - Use browser_input to type text
        - Use browser_back or browser_forward to navigate history
        """
    }

    private func buildFallbackPrompt(transcript: String, actionType: BrowserActionType) -> String {
        let actionHint = describeActionHint(actionType)

        return """
        [Voice Command]: \(transcript)

        [Action Hint]: \(actionHint)

        I detected a browser-related voice command but couldn't capture the current browser state.
        Please use browser_view first to see the current page, then execute the appropriate browser action.
        """
    }

    private func describeActionHint(_ actionType: BrowserActionType) -> String {
        switch actionType {
        case .click(let target):
            if let target = target {
                return "User wants to click on '\(target)'. Find the matching element and use browser_click."
            }
            return "User wants to click on something. Use browser_click with the correct element index."

        case .scroll(let direction):
            let dir = direction ?? "down"
            return "User wants to scroll \(dir). Use browser_scroll_\(dir)."

        case .navigate(let url):
            if let url = url {
                return "User wants to navigate to '\(url)'. Use browser_navigate."
            }
            return "User wants to navigate somewhere. Ask for clarification or use browser_navigate."

        case .back:
            return "User wants to go back to the previous page. Use browser_back."

        case .forward:
            return "User wants to go forward to the next page. Use browser_forward."

        case .refresh:
            return "User wants to refresh the page. Use browser_navigate with the current URL."

        case .input(let text):
            if let text = text {
                return "User wants to type '\(text)'. Find an input field and use browser_input."
            }
            return "User wants to type something. Find an input field and use browser_input."
        }
    }
}
