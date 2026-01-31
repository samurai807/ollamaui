//
//  BrowserContextProvider.swift
//  Ollama UI
//
//  Manages browser state caching and context generation for voice control
//

import Foundation

/// Error types for browser context operations
enum BrowserContextError: LocalizedError {
    case browserUnavailable
    case snapshotFailed
    case annotationFailed

    var errorDescription: String? {
        switch self {
        case .browserUnavailable:
            return "Browser automation is not available"
        case .snapshotFailed:
            return "Failed to capture browser snapshot"
        case .annotationFailed:
            return "Failed to annotate screenshot"
        }
    }
}

/// Cached browser state with annotated screenshot
struct BrowserContext {
    let snapshot: BrowserSnapshot
    let annotatedScreenshot: Data?
    let elementList: String
    let capturedAt: Date
    let url: String

    /// Check if context is stale (older than TTL)
    func isStale(ttl: TimeInterval = 30.0) -> Bool {
        return Date().timeIntervalSince(capturedAt) > ttl
    }
}

/// Provides browser context with caching and annotation for voice control
@MainActor
final class BrowserContextProvider: ObservableObject {

    // MARK: - Published Properties

    @Published private(set) var currentContext: BrowserContext?
    @Published private(set) var isCapturing: Bool = false

    // MARK: - Private Properties

    private var browserAutomation: (any BrowserAutomationProtocol)?
    private var lastCapturedURL: String?
    private let annotationRenderer = ElementAnnotationRenderer()
    private let cacheTTL: TimeInterval = 30.0  // 30 seconds

    // MARK: - Initialization

    init() {}

    /// Set the browser automation manager
    func setBrowserAutomation(_ automation: any BrowserAutomationProtocol) {
        self.browserAutomation = automation
    }

    // MARK: - Public Methods

    /// Capture fresh browser context (snapshot + annotated screenshot)
    func captureContext() async throws -> BrowserContext {
        guard let automation = browserAutomation else {
            throw BrowserContextError.browserUnavailable
        }

        // Ensure browser is connected
        try await automation.ensureConnected()

        isCapturing = true
        defer { isCapturing = false }

        // Capture snapshot with elements (limit to 30 elements)
        let snapshot: BrowserSnapshot
        do {
            snapshot = try await automation.captureSnapshot(limitElements: 30)
        } catch {
            throw BrowserContextError.snapshotFailed
        }

        // Generate annotated screenshot
        var annotatedScreenshot: Data? = nil
        if let rawScreenshot = snapshot.screenshotData {
            annotatedScreenshot = annotationRenderer.annotate(
                screenshot: rawScreenshot,
                elements: snapshot.elements,
                maxElements: 30
            )
        }

        // Format element list for LLM
        let elementList = annotationRenderer.formatElementList(snapshot.elements, maxElements: 30)

        let context = BrowserContext(
            snapshot: snapshot,
            annotatedScreenshot: annotatedScreenshot,
            elementList: elementList,
            capturedAt: Date(),
            url: snapshot.url
        )

        currentContext = context
        lastCapturedURL = snapshot.url

        return context
    }

    /// Get cached context or capture fresh if stale/missing
    func getContext(forceRefresh: Bool = false) async throws -> BrowserContext {
        // Return cached if valid and not forced refresh
        if !forceRefresh,
           let cached = currentContext,
           !cached.isStale(ttl: cacheTTL),
           cached.url == lastCapturedURL {
            return cached
        }

        return try await captureContext()
    }

    /// Invalidate cache (call after browser actions like click/scroll/navigate)
    func invalidateCache() {
        currentContext = nil
    }

    /// Check if URL changed and invalidate if needed
    func checkURLChange(_ newURL: String) {
        if newURL != lastCapturedURL {
            invalidateCache()
            lastCapturedURL = newURL
        }
    }

    /// Check if browser is currently available
    var isBrowserAvailable: Bool {
        guard let automation = browserAutomation else { return false }

        switch automation.state {
        case .connected:
            return true
        default:
            return false
        }
    }

    /// Get the current cached URL (if any)
    var cachedURL: String? {
        return currentContext?.url
    }
}
