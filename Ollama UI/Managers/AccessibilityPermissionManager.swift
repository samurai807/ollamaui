//
//  AccessibilityPermissionManager.swift
//  Ollama UI
//
//  Created by Claude on 1/30/26.
//

import Foundation
import ApplicationServices
import AppKit
import Combine

@MainActor
class AccessibilityPermissionManager: ObservableObject {
    static let shared = AccessibilityPermissionManager()

    @Published var hasPermission: Bool = false
    @Published var isCheckingPermission: Bool = false
    @Published var showPermissionAlert: Bool = false

    private var monitoringTimer: Timer?

    private init() {
        _ = checkPermission()
        startPeriodicCheck()
    }

    // MARK: - Permission Checking

    func checkPermission(silent: Bool = false) -> Bool {
        isCheckingPermission = true
        defer { isCheckingPermission = false }

        // Use the simpler API that doesn't prompt
        let trusted = AXIsProcessTrusted()

        // Only log when status changes or not silent
        if !silent || trusted != hasPermission {
            print("🔍 Accessibility Permission: \(trusted ? "GRANTED" : "DENIED")")
        }

        // Update the published property
        let statusChanged = trusted != hasPermission
        hasPermission = trusted

        // Stop periodic checking once granted (user unlikely to revoke while app runs)
        if trusted && statusChanged {
            monitoringTimer?.invalidate()
            monitoringTimer = nil
        }

        return trusted
    }

    func requestPermission() {
        // Trigger the system prompt by calling with prompt option
        let promptOption = kAXTrustedCheckOptionPrompt.takeRetainedValue()
        let options = [promptOption: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)

        // Update the published property
        hasPermission = trusted

        if !trusted {
            // Show our custom alert with instructions
            showPermissionAlert = true
        }
    }

    // MARK: - Alert Configuration

    var permissionAlertTitle: String {
        "Accessibility Permission Required"
    }

    var permissionAlertMessage: String {
        """
        To monitor native applications and read their content, Ollama UI needs Accessibility permission.

        This allows the app to:
        • Detect when applications launch or quit
        • Read terminal contents and scrollback history
        • Monitor app activity in the background

        Your privacy is important: content is read locally and never transmitted externally.
        """
    }

    var permissionAlertPrimaryButton: String {
        "Open System Settings"
    }

    var permissionAlertSecondaryButton: String {
        "Not Now"
    }

    func openSystemSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)

        // Show instructions for navigating to the setting
        showPermissionInstructions()
    }

    func showPermissionInstructions() {
        let alert = NSAlert()
        alert.messageText = "Grant Accessibility Permission"
        alert.informativeText = """
        1. In System Settings, find "Ollama UI" in the list
        2. Click the toggle to enable Accessibility permission
        3. Return to the app when done

        If you don't see "Ollama UI" in the list, click the + button and add it from your Applications folder.
        """
        alert.alertStyle = .informational
        alert.addButton(withTitle: "I've Enabled It")
        alert.addButton(withTitle: "Cancel")

        let response = alert.runModal()

        if response == .OK {
            // Re-check permission
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                if !self.checkPermission() {
                    // Still no permission, show alert again
                    let retryAlert = NSAlert()
                    retryAlert.messageText = "Permission Not Yet Granted"
                    retryAlert.informativeText = "The app still doesn't have Accessibility permission. Please make sure the toggle is enabled in System Settings."
                    retryAlert.alertStyle = .warning
                    retryAlert.addButton(withTitle: "Retry")
                    retryAlert.addButton(withTitle: "Cancel")

                    let retryResponse = retryAlert.runModal()
                    if retryResponse == .OK {
                        self.openSystemSettings()
                    }
                }
            }
        }
    }

    // MARK: - Periodic Monitoring

    private func startPeriodicCheck() {
        // Only start periodic check if permission not yet granted
        guard !hasPermission else { return }

        // Check every 5 seconds in case user grants permission while app is running
        monitoringTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                _ = self?.checkPermission(silent: true)
            }
        }
    }

    deinit {
        monitoringTimer?.invalidate()
    }

    // MARK: - Convenience Methods

    func ensurePermission(completion: @escaping (Bool) -> Void) {
        if hasPermission {
            completion(true)
        } else {
            requestPermission()

            // Monitor for permission grant
            let monitor = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
                Task { @MainActor in
                    if self?.checkPermission() == true {
                        timer.invalidate()
                        completion(true)
                    }
                }
            }

            // Timeout after 30 seconds
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
                monitor.invalidate()
                if !self.hasPermission {
                    completion(false)
                }
            }
        }
    }
}

