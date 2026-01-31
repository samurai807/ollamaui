//
//  ContentBlockerStore.swift
//  Ollama UI
//
//  Fast content blocker with compile caching and disk persistence
//

import Foundation
import WebKit

/// Manages compilation, caching, and retrieval of content blocking rule lists
@MainActor
final class ContentBlockerStore {

    static let shared = ContentBlockerStore()

    private let store: WKContentRuleListStore
    private var cache: [String: WKContentRuleList] = [:]

    private init() {
        // WKContentRuleListStore.default() is not optional on macOS
        self.store = WKContentRuleListStore.default()
    }

    /// Loads a compiled ruleset by identifier if available; otherwise compiles from JSON.
    /// - Parameters:
    ///   - identifier: Unique identifier for this rule list (e.g., "fast_v1", "balanced_v1")
    ///   - json: JSON-formatted content blocking rules
    /// - Returns: Compiled WKContentRuleList ready for use with WKWebViewConfiguration
    func getRuleList(identifier: String, json: String) async throws -> WKContentRuleList {
        // In-memory cache first (fast path)
        if let cached = cache[identifier] {
            return cached
        }

        // Try disk cache (WebKit store)
        if let existing = try? await lookup(identifier: identifier) {
            saveToMemory(identifier: identifier, list: existing)
            return existing
        }

        // Compile (one-time cost)
        let compiled = try await compile(identifier: identifier, json: json)
        saveToMemory(identifier: identifier, list: compiled)
        return compiled
    }

    /// Remove a rule list from cache (useful when switching modes)
    func clearCache(identifier: String? = nil) {
        if let id = identifier {
            cache.removeValue(forKey: id)
        } else {
            cache.removeAll()
        }
    }

    /// Preload rule lists in background for faster initial load
    func preloadRulesets(identifiers: [String: String]) async {
        for (identifier, json) in identifiers {
            do {
                _ = try await getRuleList(identifier: identifier, json: json)
                print("[ContentBlocker] Preloaded: \(identifier)")
            } catch {
                print("[ContentBlocker] Failed to preload \(identifier): \(error.localizedDescription)")
            }
        }
    }

    private func saveToMemory(identifier: String, list: WKContentRuleList) {
        cache[identifier] = list
    }

    private func lookup(identifier: String) async throws -> WKContentRuleList {
        try await withCheckedThrowingContinuation { cont in
            store.lookUpContentRuleList(forIdentifier: identifier) { list, error in
                if let error { cont.resume(throwing: error) }
                else if let list { cont.resume(returning: list) }
                else { cont.resume(throwing: NSError(domain: "ContentBlockerStore",
                                                     code: 404,
                                                     userInfo: [NSLocalizedDescriptionKey: "Rule list not found"])) }
            }
        }
    }

    private func compile(identifier: String, json: String) async throws -> WKContentRuleList {
        try await withCheckedThrowingContinuation { cont in
            store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) { list, error in
                if let error { cont.resume(throwing: error) }
                else if let list { cont.resume(returning: list) }
                else { cont.resume(throwing: NSError(domain: "ContentBlockerStore",
                                                     code: 500,
                                                     userInfo: [NSLocalizedDescriptionKey: "Compilation returned nil"])) }
            }
        }
    }
}
