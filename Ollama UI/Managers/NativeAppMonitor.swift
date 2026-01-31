//
//  NativeAppMonitor.swift
//  Ollama UI
//
//  Created by Claude on 1/30/26.
//

import Foundation
import AppKit
import Combine

@MainActor
class NativeAppMonitor: ObservableObject {
    static let shared = NativeAppMonitor()

    // MARK: - Published State

    @Published var detectedApps: [NativeAppState] = []
    @Published var terminalContent: TerminalContent?
    @Published var isMonitoring: Bool = false
    @Published var selectedAppId: String?

    // MARK: - Dependencies

    private let accessibilityManager = AccessibilityPermissionManager.shared
    private let terminalInspector = TerminalInspector.shared

    // MARK: - Observation

    private var launchObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?
    private var refreshTimer: Timer?

    private init() {
        // Start with currently running apps
        loadInitialApps()

        // Start monitoring if we have permission
        if accessibilityManager.hasPermission {
            startMonitoring()
        }
    }

    // MARK: - Lifecycle

    func startMonitoring() {
        guard !isMonitoring else { return }

        // Ensure we have permission
        guard accessibilityManager.hasPermission else {
            accessibilityManager.requestPermission()
            return
        }

        isMonitoring = true

        // Observe app launch
        launchObserver = NotificationCenter.default.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor in
                await self?.handleAppLaunch(notification)
            }
        }

        // Observe app termination
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor in
                await self?.handleAppTerminate(notification)
            }
        }

        // Periodic refresh to catch any missed changes
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshDetectedApps()
            }
        }
    }

    func stopMonitoring() {
        isMonitoring = false

        if let observer = launchObserver {
            NotificationCenter.default.removeObserver(observer)
            launchObserver = nil
        }

        if let observer = terminateObserver {
            NotificationCenter.default.removeObserver(observer)
            terminateObserver = nil
        }

        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    // MARK: - App Detection

    private func loadInitialApps() {
        Task { @MainActor in
            await refreshDetectedApps()
        }
    }

    private func handleAppLaunch(_ notification: Notification) async {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
            return
        }

        await handleAppLaunched(app)
    }

    private func handleAppTerminate(_ notification: Notification) async {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
            return
        }

        await handleAppTerminated(app)
    }

    private func handleAppLaunched(_ app: NSRunningApplication) async {
        // Check if this is an app we care about
        guard shouldMonitor(app) else { return }

        // Check if already in our list
        if let existingIndex = detectedApps.firstIndex(where: { $0.bundleIdentifier == app.bundleIdentifier }) {
            // Update the existing entry
            detectedApps[existingIndex].isRunning = true
            detectedApps[existingIndex].lastDetected = Date()
        } else {
            // Create new entry
            if let appState = NativeAppState.from(app) {
                detectedApps.append(appState)
            }
        }

        // Auto-inspect if it's a terminal
        if app.bundleIdentifier == "com.apple.Terminal" {
            await inspectCurrentTerminal()
        }
    }

    private func handleAppTerminated(_ app: NSRunningApplication) async {
        // Mark as not running instead of removing
        if let index = detectedApps.firstIndex(where: { $0.pid == app.processIdentifier }) {
            detectedApps[index].isRunning = false
        }
    }

    func refreshDetectedApps() async {
        let runningApps = NSWorkspace.shared.runningApplications

        // Get current pids
        let currentPids = Set(runningApps.map { $0.processIdentifier })

        // Update detected apps
        for i in detectedApps.indices {
            let isStillRunning = currentPids.contains(detectedApps[i].pid)
            detectedApps[i].isRunning = isStillRunning

            if isStillRunning {
                detectedApps[i].lastDetected = Date()
            }
        }

        // Add newly launched apps that we should monitor
        for app in runningApps {
            guard shouldMonitor(app) else { continue }

            let pid = app.processIdentifier
            let alreadyTracked = detectedApps.contains { $0.pid == pid }

            if !alreadyTracked, let appState = NativeAppState.from(app) {
                detectedApps.append(appState)
            }
        }

        // Clean up apps not running for more than 5 minutes
        let now = Date()
        detectedApps.removeAll { app in
            !app.isRunning && now.timeIntervalSince(app.lastDetected) > 300
        }
    }

    private func shouldMonitor(_ app: NSRunningApplication) -> Bool {
        // Monitor apps that are:
        // 1. Not the current app
        // 2. Have a bundle identifier (filter out system processes)
        // 3. Are of a type we're interested in

        guard let bundleId = app.bundleIdentifier else { return false }
        guard bundleId != Bundle.main.bundleIdentifier else { return false }

        // Check if it's a type we care about
        let appType = NativeAppType.type(for: bundleId)
        return appType != .other || bundleId.contains("terminal") || bundleId.contains("iterm")
    }

    // MARK: - Terminal Inspection

    func inspectTerminal() async throws -> TerminalContent {
        return try await terminalInspector.inspectTerminal()
    }

    func inspectCurrentTerminal() async {
        do {
            let content = try await inspectTerminal()
            terminalContent = content

            // Update the corresponding app's content snapshot
            if let index = detectedApps.firstIndex(where: { $0.bundleIdentifier == "com.apple.Terminal" }) {
                detectedApps[index].contentSnapshot = String(content.bufferContent.prefix(500))
            }
        } catch {
            print("Failed to inspect terminal: \(error.localizedDescription)")
        }
    }

    func refreshSelectedAppContent() async {
        guard let appId = selectedAppId,
              let app = detectedApps.first(where: { $0.id == appId }) else {
            return
        }

        if app.bundleIdentifier == "com.apple.Terminal" {
            await inspectCurrentTerminal()
        }
        // Could add more specific inspectors for other app types here
    }

    // MARK: - App Management

    func removeApp(_ app: NativeAppState) {
        detectedApps.removeAll { $0.id == app.id }
        if selectedAppId == app.id {
            selectedAppId = nil
        }
    }

    func clearAllApps() {
        detectedApps.removeAll()
        selectedAppId = nil
        terminalContent = nil
    }

    func getApp(for id: String) -> NativeAppState? {
        detectedApps.first { $0.id == id }
    }

    // MARK: - Command Execution

    /// Execute a command in Terminal.app
    /// - Parameter command: The command string to execute
    /// - Returns: Result of execution or error
    func executeCommand(_ command: String) async throws {
        guard isTerminalRunning else {
            throw TerminalInspectorError.terminalNotRunning
        }

        let output = try await terminalInspector.executeCommand(command)

        // Refresh terminal content after command execution
        try? await Task.sleep(nanoseconds: 500_000_000) // 0.5 second delay
        await inspectCurrentTerminal()
    }

    /// Execute a command and return its output
    /// - Parameter command: The command to execute
    /// - Parameter timeout: Maximum time to wait (default 30 seconds)
    /// - Returns: Command output
    func executeCommandAndWait(_ command: String, timeout: TimeInterval = 30) async throws -> String {
        guard isTerminalRunning else {
            throw TerminalInspectorError.terminalNotRunning
        }

        return try await terminalInspector.executeCommandAndWait(command, timeout: timeout)
    }

    /// Execute a command in a specific Terminal session identified by its TTY or working directory
    /// - Parameter command: The command to execute
    /// - Parameter targetTty: The TTY device of the target session (e.g., /dev/ttys001)
    /// - Parameter fallbackCwd: Fallback working directory if TTY is not available
    /// - Returns: Success message
    func executeCommandInSession(_ command: String, terminalId: String? = nil, tabId: String? = nil, targetTty: String? = nil, fallbackCwd: String? = nil) async throws -> String {
        guard isTerminalRunning else {
            throw TerminalInspectorError.terminalNotRunning
        }

        return try await terminalInspector.executeCommandInSession(command, terminalId: terminalId, tabId: tabId, targetTty: targetTty, fallbackCwd: fallbackCwd)
    }

    /// Execute multiple commands sequentially
    /// - Parameter commands: Array of commands to execute
    /// - Returns: Combined output
    func executeCommands(_ commands: [String]) async throws -> String {
        guard isTerminalRunning else {
            throw TerminalInspectorError.terminalNotRunning
        }

        return try await terminalInspector.executeCommands(commands)
    }

    // MARK: - State Queries

    var isTerminalRunning: Bool {
        detectedApps.contains { $0.bundleIdentifier == "com.apple.Terminal" && $0.isRunning }
    }

    var runningTerminals: [NativeAppState] {
        detectedApps.filter { $0.appType == .terminal && $0.isRunning }
    }

    var monitoredAppsCount: Int {
        detectedApps.filter { $0.isRunning }.count
    }
}
