//
//  RulePacks.swift
//  Ollama UI
//
//  Predefined content blocking rule sets for different performance modes
//

import Foundation

/// Predefined content blocking rule sets
enum RulePacks {

    // MARK: - Fast Mode
    // Maximum speed: blocks images, media, ads, trackers
    // Text-first browsing with minimal breakage
    static let fast_v1: String = """
    [
      {
        "trigger": {
          "url-filter": ".*",
          "resource-type": ["image"],
          "if-domain": ["*"]
        },
        "action": { "type": "block" }
      },

      {
        "trigger": {
          "url-filter": ".*",
          "resource-type": ["media"]
        },
        "action": { "type": "block" }
      },

      {
        "trigger": {
          "url-filter": ".*(doubleclick|googlesyndication|adservice|adsystem|taboola|outbrain|scorecardresearch|quantserve|criteo|rubiconproject|openx|pubmatic|adnxs|facebook\\.com/tr|connect\\.facebook\\.net|analytics|gtag/js|google-analytics\\.com|hotjar|segment\\.com|mixpanel|amplitude).*",
          "resource-type": ["script", "image", "stylesheet", "raw", "document", "fetch", "xhr", "websocket"]
        },
        "action": { "type": "block" }
      },

      {
        "trigger": {
          "url-filter": ".*(doubleclick|googlesyndication|adservice|taboola|outbrain|scorecardresearch|quantserve|criteo|rubiconproject|openx|pubmatic|adnxs|google-analytics\\.com|segment\\.com|mixpanel|amplitude|hotjar).*"
        },
        "action": { "type": "block-cookies" }
      },

      {
        "trigger": { "url-filter": ".*" },
        "action": {
          "type": "css-display-none",
          "selector": ".cookie, #cookie, .cookie-banner, .cookie-consent, .consent, #consent, .gdpr, #gdpr, .newsletter, .signup-modal, .paywall, .overlay, .modal, .popup"
        }
      }
    ]
    """

    // MARK: - Balanced Mode
    // Normal browsing with ads/tracker blocking, keeps images
    // Best for general use with minimal breakage
    static let balanced_v1: String = """
    [
      {
        "trigger": {
          "url-filter": ".*(doubleclick|googlesyndication|adservice|adsystem|taboola|outbrain|scorecardresearch|quantserve|criteo|rubiconproject|openx|pubmatic|adnxs).*",
          "resource-type": ["script", "image", "stylesheet", "sub_frame"]
        },
        "action": { "type": "block" }
      },

      {
        "trigger": {
          "url-filter": ".*(facebook\\.com/tr|connect\\.facebook\\.net|fbcdn\\.net).*",
          "resource-type": ["script", "image", "sub_frame"]
        },
        "action": { "type": "block" }
      },

      {
        "trigger": {
          "url-filter": ".*(google-analytics\\.com|googletagmanager|gtag/js|gtm\\.js).*",
          "resource-type": ["script", "image", "stylesheet"]
        },
        "action": { "type": "block" }
      },

      {
        "trigger": {
          "url-filter": ".*(hotjar|segment\\.com|mixpanel|amplitude|fullstory|optimizely).*",
          "resource-type": ["script", "image", "xhr", "fetch"]
        },
        "action": { "type": "block" }
      },

      {
        "trigger": {
          "url-filter": ".*(doubleclick|googlesyndication|facebook\\.com|google-analytics\\.com|analytics).*"
        },
        "action": { "type": "block-cookies" }
      },

      {
        "trigger": { "url-filter": ".*" },
        "action": {
          "type": "css-display-none",
          "selector": ".cookie-banner, .cookie-consent-banner, #cookie-banner, .consent-banner, .gdpr-banner, .popup-ad, .advertisement, .sponsored-label"
        }
      }
    ]
    """

    // MARK: - Helper Methods

    /// Get rule pack JSON for a given blocking mode
    /// - Parameter mode: The blocking mode
    /// - Returns: JSON string of content blocking rules
    static func rulePack(for mode: BlockingMode) -> String? {
        switch mode {
        case .fast:
            return fast_v1
        case .balanced:
            return balanced_v1
        case .off:
            return nil
        }
    }

    /// Get identifier for rule pack
    /// - Parameter mode: The blocking mode
    /// - Returns: Unique identifier for caching
    static func identifier(for mode: BlockingMode) -> String {
        switch mode {
        case .fast:
            return "fast_v1"
        case .balanced:
            return "balanced_v1"
        case .off:
            return "off"
        }
    }

    /// Preload all rule packs into cache
    /// Called during app startup for faster initial page loads
    @MainActor
    static func preloadAll() async {
        let store = ContentBlockerStore.shared

        // Preload fast mode
        if let fastRules = rulePack(for: .fast) {
            do {
                _ = try await store.getRuleList(identifier: identifier(for: .fast), json: fastRules)
                print("[RulePacks] Preloaded fast_v1")
            } catch {
                print("[RulePacks] Failed to preload fast_v1: \(error.localizedDescription)")
            }
        }

        // Preload balanced mode
        if let balancedRules = rulePack(for: .balanced) {
            do {
                _ = try await store.getRuleList(identifier: identifier(for: .balanced), json: balancedRules)
                print("[RulePacks] Preloaded balanced_v1")
            } catch {
                print("[RulePacks] Failed to preload balanced_v1: \(error.localizedDescription)")
            }
        }
    }
}
