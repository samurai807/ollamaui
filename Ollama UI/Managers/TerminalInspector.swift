//
//  TerminalInspector.swift
//  Ollama UI
//
//  Created by Claude on 1/30/26.
//

import Foundation
import ApplicationServices
import AppKit

// MARK: - Constants from libproc.h

let PROC_PIDTBSDINFO: Int32 = 3
let PROC_PIDVNODEPATHINFO: Int32 = 9
let PROC_PIDTARGV2: Int32 = 7
let MAXPATHLEN: Int32 = 1024
let PATH_MAX: Int32 = 1024

@MainActor
class TerminalInspector: ObservableObject {
    static let shared = TerminalInspector()

    @Published var latestContent: TerminalContent?
    @Published var isInspecting: Bool = false

    private let terminalBundleId = "com.apple.Terminal"
    private let allowDirectTTYWrite = false

    private init() {}

    // MARK: - Main Inspection

    func inspectTerminal() async throws -> TerminalContent {
        isInspecting = true
        defer { isInspecting = false }

        // Check accessibility permission
        guard AccessibilityPermissionManager.shared.hasPermission else {
            throw TerminalInspectorError.noAccessibilityPermission
        }

        // Find Terminal.app
        guard let terminalApp = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == terminalBundleId
        }) else {
            throw TerminalInspectorError.terminalNotRunning
        }

        let pid = terminalApp.processIdentifier

        // Get terminal windows via Accessibility API
        let windows = try getTerminalWindows(for: pid)

        guard let window = windows.first else {
            throw TerminalInspectorError.noWindowFound
        }

        // Extract window title
        let windowTitle = getWindowTitle(window) ?? "Terminal"

        // Get current working directory via process inspection
        let cwd = try? getCurrentWorkingDirectory(pid)

        // Detect shell type
        let shellType = detectShellType(for: pid)

        // Read buffer content (this is the tricky part - AX API may not give full scrollback)
        let bufferContent = try readTerminalBuffer(window, pid: pid)

        // Try to get cursor position (may not be available)
        let cursorPosition = try? getCursorPosition(window)

        let content = TerminalContent(
            windowTitle: windowTitle,
            shellType: shellType,
            bufferContent: bufferContent,
            cursorPosition: cursorPosition,
            cwd: cwd,
            processId: pid
        )

        latestContent = content
        return content
    }

    // MARK: - Window Access

    private func getTerminalWindows(for pid: pid_t) throws -> [AXUIElement] {
        let appElement = AXUIElementCreateApplication(pid)
        var windowsRef: CFTypeRef?

        let result = AXUIElementCopyAttributeValue(
            appElement,
            kAXWindowsAttribute as CFString,
            &windowsRef
        )

        guard result == .success,
              let windows = windowsRef as? [AXUIElement] else {
            throw TerminalInspectorError.cannotAccessWindows
        }

        return windows
    }

    private func getWindowTitle(_ window: AXUIElement) -> String? {
        var titleRef: CFTypeRef?

        let result = AXUIElementCopyAttributeValue(
            window,
            kAXTitleAttribute as CFString,
            &titleRef
        )

        guard result == .success,
              let title = titleRef as? String else {
            return nil
        }

        return title
    }

    // MARK: - Buffer Reading

    private func readTerminalBuffer(_ window: AXUIElement, pid: pid_t) throws -> String {
        // Strategy 1: Try to get text from AXValue (visible area only)
        if let visibleText = try? getVisibleText(from: window) {
            return visibleText
        }

        // Strategy 2: Try to read from Terminal's saved state
        if let savedState = try? readTerminalSavedState(for: pid) {
            return savedState
        }

        // Strategy 3: Use process inspection to get command history
        let commandHistory = getCommandHistory(for: pid)

        // Strategy 4: Get current process info as fallback
        let processInfo = getCurrentProcessInfo(for: pid)

        return """
        \(commandHistory.isEmpty ? "" : commandHistory + "\n")

        \(processInfo)

        [Note: Full terminal buffer reading requires additional permissions or Terminal-specific approaches]
        """
    }

    private func getVisibleText(from window: AXUIElement) throws -> String {
        // Terminal.app uses a custom view hierarchy that may not expose full buffer via AX
        // This attempts to get any available text content

        var textParts: [String] = []

        // Try to get the text area
        var childrenRef: CFTypeRef?
        let childrenResult = AXUIElementCopyAttributeValue(
            window,
            kAXChildrenAttribute as CFString,
            &childrenRef
        )

        guard childrenResult == .success,
              let children = childrenRef as? [AXUIElement] else {
            throw TerminalInspectorError.cannotReadBuffer
        }

        // Recursively search for text content
        for child in children {
            if let text = extractTextFromElement(child) {
                textParts.append(text)
            }
        }

        if textParts.isEmpty {
            throw TerminalInspectorError.cannotReadBuffer
        }

        return textParts.joined(separator: "\n")
    }

    private func extractTextFromElement(_ element: AXUIElement) -> String? {
        // Check if element has a role that might contain text
        var roleRef: CFTypeRef?
        let roleResult = AXUIElementCopyAttributeValue(
            element,
            kAXRoleAttribute as CFString,
            &roleRef
        )

        guard roleResult == .success,
              let role = roleRef as? String else {
            return nil
        }

        // Try to get value (text content)
        var valueRef: CFTypeRef?
        let valueResult = AXUIElementCopyAttributeValue(
            element,
            kAXValueAttribute as CFString,
            &valueRef
        )

        if valueResult == .success, let value = valueRef as? String, !value.isEmpty {
            return value
        }

        // Recursively check children
        var childrenRef: CFTypeRef?
        let childrenResult = AXUIElementCopyAttributeValue(
            element,
            kAXChildrenAttribute as CFString,
            &childrenRef
        )

        guard childrenResult == .success,
              let children = childrenRef as? [AXUIElement] else {
            return nil
        }

        var childTexts: [String] = []
        for child in children {
            if let text = extractTextFromElement(child) {
                childTexts.append(text)
            }
        }

        return childTexts.isEmpty ? nil : childTexts.joined(separator: "\n")
    }

    // MARK: - Terminal Saved State

    private func readTerminalSavedState(for pid: pid_t) throws -> String {
        // Terminal.app saves state in ~/Library/Containers/com.apple.Terminal/Data/Library/SavedState
        // The saved state contains window contents including scrollback

        let fileManager = FileManager.default
        guard let homeDir = fileManager.homeDirectoryForCurrentUser as URL? else {
            throw TerminalInspectorError.cannotReadBuffer
        }

        let savedStatePath = homeDir
            .appendingPathComponent("Library")
            .appendingPathComponent("Containers")
            .appendingPathComponent("com.apple.Terminal")
            .appendingPathComponent("Data")
            .appendingPathComponent("Library")
            .appendingPathComponent("SavedState")

        // List saved state files
        guard let savedStateFiles = try? fileManager.contentsOfDirectory(
            at: savedStatePath,
            includingPropertiesForKeys: nil
        ) else {
            throw TerminalInspectorError.cannotReadBuffer
        }

        // Find the most recent saved state file
        let sortedFiles = savedStateFiles.sorted { (urlA, urlB) -> Bool in
            let dateA = (try? urlA.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            let dateB = (try? urlB.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            return dateA > dateB
        }

        guard let latestFile = sortedFiles.first else {
            throw TerminalInspectorError.cannotReadBuffer
        }

        // Read the saved state (it's a binary plist, may need special parsing)
        // For now, return a placeholder
        return """
        [Saved state file: \(latestFile.lastPathComponent)]
        [Note: Full saved state parsing requires additional implementation]
        """
    }

    // MARK: - Process Inspection

    private func getCurrentWorkingDirectory(_ pid: pid_t) throws -> String {
        // Use proc_pidinfo with a raw buffer instead of trying to define complex structs
        var buffer = Data(count: Int(MAXPATHLEN))
        let bufferSize = Int32(buffer.count)

        // Try vnode path info for current working directory
        let result = buffer.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, bytes.baseAddress?.assumingMemoryBound(to: Int32.self), bufferSize)
        }

        if result > 0 {
            // Create a copy of the buffer data to avoid overlapping access
            let bufferCopy = buffer
            // The vnode path info structure has the path at a specific offset
            // For proc_vnodepathinfo, pvi_cdir.vip_path starts at offset 16 (after vnode_info)
            // and vip_path starts at offset 16 (after vnode_info which is 16 bytes)
            // So path starts at byte 32 in the structure
            let pathOffset = 32  // Skip vnode_info (16 bytes) to get to vip_path

            if pathOffset < bufferCopy.count {
                let pathData = bufferCopy.subdata(in: pathOffset..<min(pathOffset + Int(MAXPATHLEN), bufferCopy.count))
                if let cwd = String(data: pathData, encoding: .utf8)?.trimmingZeroCharacters() {
                    return cwd.isEmpty ? "Unknown" : cwd
                }
            }
        }

        return "Unknown"
    }

    private func detectShellType(for pid: pid_t) -> String {
        // Get process info using raw buffer
        var buffer = Data(count: 128)  // Enough for proc_bsdinfo
        let bufferSize = Int32(buffer.count / MemoryLayout<Int32>.size)

        let result = buffer.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, bytes.baseAddress?.assumingMemoryBound(to: Int32.self), bufferSize)
        }

        guard result > 0 else {
            return "unknown"
        }

        // Get the full command including arguments
        var args = [String]()
        let maxArgs = 32

        for i in 0..<maxArgs {
            var arg = [Int8](repeating: 0, count: Int(MAXPATHLEN))
            let argResult = proc_pidinfo(pid, PROC_PIDTARGV2, 0, &arg, Int32(MemoryLayout.stride(ofValue: arg)))

            if argResult <= 0 {
                break
            }

            let argString = String(cString: &arg)
            if !argString.isEmpty && !argString.starts(with: "-") {
                args.append(argString)
            }
        }

        // Check shell type from executable name
        if let execName = args.first.map({ URL(fileURLWithPath: $0).lastPathComponent }) {
            if execName.contains("zsh") { return "zsh" }
            if execName.contains("bash") { return "bash" }
            if execName.contains("fish") { return "fish" }
            if execName.contains("tcsh") { return "tcsh" }
            if execName.contains("nu") { return "nushell" }
        }

        // Check default shell from environment
        if let shellEnv = ProcessInfo.processInfo.environment["SHELL"] {
            return URL(fileURLWithPath: shellEnv).lastPathComponent
        }

        return "unknown"
    }

    private func getCommandHistory(for pid: pid_t) -> String {
        // Try to read shell history files
        let homeDir = FileManager.default.homeDirectoryForCurrentUser
        let shellType = detectShellType(for: pid)

        var historyPaths: [URL] = []

        switch shellType {
        case "zsh":
            historyPaths = [
                homeDir.appendingPathComponent(".zsh_history"),
                homeDir.appendingPathComponent(".zhistory")
            ]
        case "bash":
            historyPaths = [
                homeDir.appendingPathComponent(".bash_history"),
                homeDir.appendingPathComponent(".history")
            ]
        case "fish":
            historyPaths = [
                homeDir.appendingPathComponent(".local/share/fish/fish_history")
            ]
        default:
            break
        }

        for path in historyPaths {
            if let historyContent = try? String(contentsOf: path, encoding: .utf8) {
                // Return last 10 commands as preview
                let lines = historyContent.components(separatedBy: .newlines)
                let recentCommands = lines.suffix(10)
                    .filter { !$0.isEmpty && !$0.hasPrefix("#") }
                    .joined(separator: "\n")
                return "Recent commands:\n\(recentCommands)"
            }
        }

        return ""
    }

    private func getCurrentProcessInfo(for pid: pid_t) -> String {
        // Get process name using NSRunningApplication
        let runningApps = NSWorkspace.shared.runningApplications
        if let app = runningApps.first(where: { $0.processIdentifier == pid }),
           let name = app.localizedName {
            return """
            Process: \(name)
            PID: \(pid)
            """
        }

        return """
        PID: \(pid)
        """
    }

    // MARK: - Cursor Position

    private func getCursorPosition(_ window: AXUIElement) throws -> CursorPosition {
        // Terminal.app doesn't expose cursor position via AX API
        // This is a placeholder for potential future implementation
        // via custom Terminal integration or screen scraping
        throw TerminalInspectorError.cursorPositionNotAvailable
    }

    // MARK: - Active Terminal Detection

    func isTerminalRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == terminalBundleId
        }
    }

    func getRunningTerminals() -> [pid_t] {
        NSWorkspace.shared.runningApplications
            .filter { $0.bundleIdentifier == terminalBundleId }
            .map { $0.processIdentifier }
    }

    // MARK: - Command Execution

    /// Check if we have Apple Events permission for Terminal
    func checkAppleEventsPermission() async -> Bool {
        let script = """
        tell application "System Events"
            get name of every process
        end tell
        """

        var error: NSDictionary?
        guard let appleScript = NSAppleScript(source: script) else {
            return false
        }

        let result = appleScript.executeAndReturnError(&error)

        // If we get an error about "not authorised", we don't have permission
        if let error = error {
            let errorMessage = error[NSAppleScript.errorBriefMessage] as? String ?? ""
            if errorMessage.contains("not authorised") || errorMessage.contains("not allowed") {
                print("❌ No Apple Events permission")
                return false
            }
        }

        print("✅ Apple Events permission granted")
        return true
    }

    /// Request Apple Events permission for Terminal
    /// This will trigger a system prompt if permission hasn't been granted
    func requestAppleEventsPermission() async {
        // Try to execute a simple Terminal command - this should trigger the permission prompt
        let script = """
        tell application "Terminal"
            activate
        end tell
        """

        var error: NSDictionary?
        guard let appleScript = NSAppleScript(source: script) else {
            print("❌ Failed to create permission request script")
            return
        }

        print("🔐 Requesting Apple Events permission...")
        _ = appleScript.executeAndReturnError(&error)

        if let error = error {
            let errorMessage = error[NSAppleScript.errorBriefMessage] as? String ?? "Unknown error"
            print("Permission request result: \(errorMessage)")
        } else {
            print("✅ Permission request successful (or already granted)")
        }
    }

    /// Check if a TTY device is still valid and open
    /// - Parameter tty: The TTY device path (e.g., "/dev/ttys001" or "ttys001")
    /// - Returns: True if the TTY exists and has an active Terminal tab, false otherwise
    func isTTYValid(_ tty: String?) async -> Bool {
        guard let tty = tty, !tty.isEmpty else {
            return false
        }

        // Check if TTY device file exists
        let ttyPath = normalizeTTYPath(tty)
        guard FileManager.default.fileExists(atPath: ttyPath) else {
            print("⚠️ TTY device not found: \(ttyPath)")
            return false
        }

        // Check if Terminal.app is running
        guard isTerminalRunning() else {
            print("⚠️ Terminal.app is not running")
            return false
        }

        // Check if Terminal has a tab with this TTY
        let ttyVariants = normalizeTTYVariants(tty)
        let script = """
        tell application "Terminal"
            set targetTtyFull to "\(ttyVariants.full)"
            set targetTtyShort to "\(ttyVariants.short)"

            -- Search through all windows and tabs for matching TTY
            repeat with w in windows
                repeat with t in tabs of w
                    try
                        if tty of t is targetTtyFull or tty of t is targetTtyShort then
                            return "valid"
                        end if
                    end try
                end repeat
            end repeat

            return "not_found"
        end tell
        """

        do {
            let result = try await executeViaOSAScript(script)
            let isValid = result.trimmingCharacters(in: .whitespacesAndNewlines) == "valid"

            if !isValid {
                print("⚠️ TTY not found in any Terminal tab: \(tty)")
            }

            return isValid
        } catch {
            print("❌ Failed to validate TTY: \(error)")
            return false
        }
    }

    /// Validate multiple TTYs at once
    /// - Parameter ttys: Array of TTY device paths
    /// - Returns: Dictionary mapping TTY to validation status
    func validateTTYs(_ ttys: [String]) async -> [String: Bool] {
        var results: [String: Bool] = [:]

        for tty in ttys {
            results[tty] = await isTTYValid(tty)
        }

        return results
    }

    /// Enumerate all Terminal windows and tabs
    /// - Returns: Array of tuples containing window ID, tab ID, TTY, title, and optional working directory
    func enumerateTerminalTabs() async throws -> [(windowId: Int, tabId: Int, tty: String, title: String, cwd: String?)] {
        guard isTerminalRunning() else {
            throw TerminalInspectorError.terminalNotRunning
        }

        // AppleScript to enumerate all Terminal windows and tabs
        let script = """
        set output to ""
        tell application "Terminal"
            set windowIndex to 1
            repeat with w in windows
                set tabIndex to 1
                repeat with t in tabs of w
                    try
                        set ttyName to tty of t
                        set tabTitle to ""
                        try
                            set tabTitle to custom title of t
                            if tabTitle is "" then
                                set tabTitle to name of w
                            end if
                        on error
                            set tabTitle to name of w
                        end try

                        -- Get working directory via lsof (non-blocking)
                        set cwdPath to ""
                        try
                            set cwdPath to do shell script "lsof -a -d cwd -c '^lsof' -t " & ttyName & " 2>/dev/null | head -1 | xargs -I{} lsof -a -d cwd -p {} -Fn 2>/dev/null | grep '^n' | cut -c2- | head -1" as text
                        end try

                        set output to output & windowIndex & "|" & tabIndex & "|" & ttyName & "|" & tabTitle & "|" & cwdPath & "\\n"
                    end try
                    set tabIndex to tabIndex + 1
                end repeat
                set windowIndex to windowIndex + 1
            end repeat
        end tell
        return output
        """

        let result = try await executeViaOSAScript(script)
        let lines = result.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "\\n")
            .filter { !$0.isEmpty }

        var tabs: [(windowId: Int, tabId: Int, tty: String, title: String, cwd: String?)] = []

        for line in lines {
            let parts = line.components(separatedBy: "|")
            guard parts.count >= 4,
                  let windowId = Int(parts[0]),
                  let tabId = Int(parts[1]) else {
                continue
            }

            let tty = parts[2]
            let title = parts[3]
            let cwd: String? = parts.count > 4 && !parts[4].isEmpty ? parts[4] : nil

            tabs.append((windowId: windowId, tabId: tabId, tty: tty, title: title, cwd: cwd))
        }

        print("📋 Enumerated \(tabs.count) terminal tabs")
        return tabs
    }

    /// Discover the TTY for a Terminal tab with a given working directory
    /// - Parameter cwd: The working directory path
    /// - Returns: The TTY device path (e.g., "/dev/ttys001") if found, nil otherwise
    func discoverTTY(forCwd cwd: String?) async -> String? {
        guard let cwd = cwd, !cwd.isEmpty else {
            return nil
        }

        guard isTerminalRunning() else {
            print("⚠️ Terminal.app is not running - cannot discover TTY")
            return nil
        }

        let escapedCwd = cwd
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        // Find the TTY of the Terminal tab with this working directory
        let script = """
        tell application "Terminal"
            set targetCwd to "\(escapedCwd)"

            -- Search through all windows and tabs for matching directory
            repeat with w in windows
                repeat with t in tabs of w
                    try
                        set ttyName to tty of t
                        set cwdResult to do shell script "lsof -a -d cwd -c '^lsof' -t " & ttyName & " 2>/dev/null | head -1 | xargs -I{} lsof -a -d cwd -p {} -Fn 2>/dev/null | grep '^n' | cut -c2- | head -1" as text

                        if cwdResult contains targetCwd or targetCwd contains cwdResult then
                            return ttyName
                        end if
                    end try
                end repeat
            end repeat

            return "NOT_FOUND"
        end tell
        """

        do {
            let result = try await executeViaOSAScript(script)
            let tty = result.trimmingCharacters(in: .whitespacesAndNewlines)

            if tty != "NOT_FOUND" && !tty.isEmpty {
                print("🔍 Discovered TTY for cwd \(cwd): \(tty)")
                return tty
            } else {
                print("⚠️ Could not discover TTY for cwd: \(cwd)")
                return nil
            }
        } catch {
            print("❌ Failed to discover TTY: \(error)")
            return nil
        }
    }

    /// Check if a terminal exists for a given working directory (non-invasive, doesn't focus)
    /// - Parameter cwd: The working directory path
    /// - Returns: True if a Terminal tab exists with this working directory
    func isTerminalValid(forCwd cwd: String?) async -> Bool {
        guard let cwd = cwd, !cwd.isEmpty else {
            return false
        }

        guard isTerminalRunning() else {
            print("⚠️ Terminal.app is not running")
            return false
        }

        let escapedCwd = cwd
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        // Check if any Terminal tab has this working directory (without focusing)
        let script = """
        tell application "Terminal"
            set targetCwd to "\(escapedCwd)"

            -- Search through all windows and tabs for matching directory
            repeat with w in windows
                repeat with t in tabs of w
                    try
                        set ttyName to tty of t
                        set cwdResult to do shell script "lsof -a -d cwd -c '^lsof' -t " & ttyName & " 2>/dev/null | head -1 | xargs -I{} lsof -a -d cwd -p {} -Fn 2>/dev/null | grep '^n' | cut -c2- | head -1" as text

                        if cwdResult contains targetCwd or targetCwd contains cwdResult then
                            return "valid"
                        end if
                    end try
                end repeat
            end repeat

            -- Also try matching by window name
            repeat with w in windows
                try
                    set winName to name of w
                    set targetDirName to do shell script "basename " & quoted form of targetCwd
                    if winName contains targetDirName then
                        return "valid"
                    end if
                end try
            end repeat

            return "not_found"
        end tell
        """

        do {
            let result = try await executeViaOSAScript(script)
            let isValid = result.trimmingCharacters(in: .whitespacesAndNewlines) == "valid"
            return isValid
        } catch {
            print("❌ Failed to validate terminal by CWD: \(error)")
            return false
        }
    }

    /// Execute a command in the current Terminal window
    /// - Parameter command: The command string to execute (e.g., "ls -la", "cd /path")
    /// - Returns: The command output (if available) or an error
    func executeCommand(_ command: String) async throws -> String {
        guard AccessibilityPermissionManager.shared.hasPermission else {
            throw TerminalInspectorError.noAccessibilityPermission
        }

        guard isTerminalRunning() else {
            throw TerminalInspectorError.terminalNotRunning
        }

        // Use AppleScript to execute command in Terminal
        return try await executeAppleScriptCommand(command)
    }

    /// Execute a command block (multiple commands in sequence)
    /// - Parameter commands: Array of commands to execute sequentially
    /// - Returns: Combined output or error
    func executeCommands(_ commands: [String]) async throws -> String {
        guard !commands.isEmpty else { return "" }

        let commandBlock = commands.joined(separator: "; ")
        return try await executeCommand(commandBlock)
    }

    /// Execute a command and wait for it to complete, then get output
    /// - Parameter command: The command to execute
    /// - Parameter timeout: Maximum time to wait (default 30 seconds)
    /// - Returns: Command output
    func executeCommandAndWait(_ command: String, timeout: TimeInterval = 30) async throws -> String {
        // executeAppleScriptCommand already handles waiting and output capture
        // Just call executeCommand which delegates to it
        return try await executeCommand(command)
    }

    /// Focus a Terminal tab by TTY (most reliable), window/tab ID, or cwd
    /// - Parameter tty: The TTY device of the target Terminal tab (e.g., /dev/ttys001) - PRIMARY (immutable)
    /// - Parameter terminalId: Terminal window number (e.g., "1", "2") - SECONDARY (can change if tabs reordered)
    /// - Parameter tabId: Tab index within window (e.g., "1", "2", "3") - SECONDARY (can change if tabs reordered)
    /// - Parameter fallbackCwd: Fallback working directory - LAST RESORT
    /// - Returns: Success message describing which tab was focused
    func focusTerminalTab(terminalId: String? = nil, tabId: String? = nil, tty: String? = nil, fallbackCwd: String? = nil) async throws -> String {
        guard isTerminalRunning() else {
            throw TerminalInspectorError.terminalNotRunning
        }

        // Strategy 1: Use TTY device (PRIMARY - immutable, most reliable)
        // TTY doesn't change when tabs are reordered, making it the best identifier
        if let tty = tty, !tty.isEmpty {
            print("🔍 Focusing Terminal tab: \(tty)")

            let ttyVariants = normalizeTTYVariants(tty)
            let script = """
            tell application "Terminal"
                set targetWindow to missing value
                set targetTab to missing value
                set targetTtyFull to "\(ttyVariants.full)"
                set targetTtyShort to "\(ttyVariants.short)"

                -- Search through all windows and tabs for matching TTY
                repeat with w in windows
                    repeat with t in tabs of w
                        try
                            if tty of t is targetTtyFull or tty of t is targetTtyShort then
                                set targetWindow to w
                                set targetTab to t
                                exit repeat
                            end if
                        end try
                    end repeat
                    if targetWindow is not missing value then exit repeat
                end repeat

                -- If found, focus that window and tab
                if targetWindow is not missing value then
                    activate
                    set index of targetWindow to 1
                    set selected of targetTab to true
                    return "Focused TTY: " & targetTtyFull
                else
                    return "ERROR: No Terminal tab found with TTY: " & targetTtyFull
                end if
            end tell
            """

            let result = try await executeViaOSAScript(script)
            if result.hasPrefix("ERROR:") {
                throw TerminalInspectorError.commandExecutionFailed(result)
            }
            print("✅ \(result)")
            return result
        }

        // Strategy 2: Use terminal window and tab IDs (SECONDARY - can change if tabs reordered)
        // Only use if both are available and TTY failed/unavailable
        if let terminalId = terminalId, let tabId = tabId,
           !terminalId.isEmpty, !tabId.isEmpty,
           terminalId != "0", tabId != "0" {
            print("🔍 Focusing Terminal window \(terminalId), tab \(tabId) (Note: may be stale if tabs were reordered)")

            let script = """
            tell application "Terminal"
                try
                    set targetWindow to window \(terminalId)
                    set targetTab to tab \(tabId) of targetWindow

                    activate
                    set index of targetWindow to 1
                    set selected of targetTab to true

                    return "Focused Terminal Window \(terminalId), Tab \(tabId)"
                on error errMsg
                    return "ERROR: " & errMsg
                end try
            end tell
            """

            do {
                let result = try await executeViaOSAScript(script)
                if !result.hasPrefix("ERROR:") {
                    print("✅ \(result)")
                    return result
                }
                print("⚠️ Window/Tab ID focus failed: \(result), trying cwd fallback...")
            } catch {
                print("⚠️ Window/Tab ID focus failed: \(error), trying cwd fallback...")
            }
        }

        // Strategy 3: Fallback to cwd (LAST RESORT - slowest and least reliable)
        guard let cwd = fallbackCwd, !cwd.isEmpty else {
            throw TerminalInspectorError.commandExecutionFailed("No TTY, window/tab ID, or cwd available to identify Terminal tab")
        }

        print("🔍 Focusing Terminal tab by cwd: \(cwd)")

        let escapedCwd = cwd
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        let script = """
        tell application "Terminal"
            set targetWindow to missing value
            set targetTab to missing value
            set targetCwd to "\(escapedCwd)"

            -- Search through all windows and tabs for matching directory
            repeat with w in windows
                repeat with t in tabs of w
                    try
                        set ttyName to tty of t
                        set cwdResult to do shell script "lsof -a -d cwd -c '^lsof' -t " & ttyName & " 2>/dev/null | head -1 | xargs -I{} lsof -a -d cwd -p {} -Fn 2>/dev/null | grep '^n' | cut -c2- | head -1" as text

                        if cwdResult contains targetCwd or targetCwd contains cwdResult then
                            set targetWindow to w
                            set targetTab to t
                            exit repeat
                        end if
                    end try
                end repeat
                if targetWindow is not missing value then exit repeat
            end repeat

            -- If not found by cwd, try matching by window name
            if targetWindow is missing value then
                repeat with w in windows
                    try
                        set winName to name of w
                        set targetDirName to do shell script "basename " & quoted form of targetCwd
                        if winName contains targetDirName then
                            set targetWindow to w
                            exit repeat
                        end if
                    end try
                end repeat
            end if

            -- Focus the window if found
            if targetWindow is not missing value then
                activate
                set index of targetWindow to 1
                if targetTab is not missing value then
                    set selected of targetTab to true
                end if
                return "Focused Terminal for: " & targetCwd
            else
                return "ERROR: No Terminal window found for directory: " & targetCwd
            end if
        end tell
        """

        let result = try await executeViaOSAScript(script)
        if result.hasPrefix("ERROR:") {
            throw TerminalInspectorError.commandExecutionFailed(result)
        }
        print("✅ \(result)")
        return result
    }

    /// Execute a command in a specific Terminal tab identified by TTY (most reliable), window/tab ID, or cwd
    /// - Parameter command: The command to execute
    /// - Parameter terminalId: Terminal window number (e.g., "1", "2") - SECONDARY (can change if tabs reordered)
    /// - Parameter tabId: Tab index within window (e.g., "1", "2", "3") - SECONDARY (can change if tabs reordered)
    /// - Parameter targetTty: The TTY device of the target Terminal tab (e.g., /dev/ttys001) - PRIMARY (immutable)
    /// - Parameter fallbackCwd: Fallback working directory - LAST RESORT
    /// - Returns: Success message or error
    func executeCommandInSession(_ command: String, terminalId: String? = nil, tabId: String? = nil, targetTty: String? = nil, fallbackCwd: String? = nil) async throws -> String {
        print("📥 [TerminalInspector.executeCommandInSession] Called")
        print("   Command: \(command.prefix(80))...")
        print("   terminalId: \(terminalId ?? "nil"), tabId: \(tabId ?? "nil")")
        print("   targetTty: \(targetTty ?? "nil"), fallbackCwd: \(fallbackCwd ?? "nil")")

        guard isTerminalRunning() else {
            print("❌ [TerminalInspector] Terminal not running!")
            throw TerminalInspectorError.terminalNotRunning
        }

        // Strategy 1: Use TTY device (PRIMARY - immutable, most reliable)
        // TTY doesn't change when tabs are reordered
        if let tty = targetTty, !tty.isEmpty {
            do {
                return try await executeCommandInTab(command: command, tty: tty)
            } catch {
                print("⚠️ AppleScript do script failed: \(error)")
            }
        }

        // Strategy 2: Direct TTY write (opt-in only, can stall interactive shells)
        if allowDirectTTYWrite, let tty = targetTty, !tty.isEmpty {
            print("📤 Attempting direct TTY write to: \(tty)")
            print("   Command: \(command)")

            do {
                let result = try await writeToTTY(command: command, tty: tty)
                return result
            } catch {
                print("⚠️ Direct TTY write failed: \(error), trying window/tab ID fallback...")
            }
        }

        // Strategy 3: Use terminal window and tab IDs (SECONDARY - can change if tabs reordered)
        // Only use if TTY failed/unavailable
        if let terminalId = terminalId, let tabId = tabId,
           !terminalId.isEmpty, !tabId.isEmpty,
           terminalId != "0", tabId != "0" {
            print("📤 Executing in Terminal window \(terminalId), tab \(tabId) (Note: may be stale if tabs were reordered)")

            do {
                let result = try await executeCommandInTab(command: command, terminalId: terminalId, tabId: tabId)
                return result
            } catch {
                print("⚠️ Window/Tab ID execution failed: \(error), trying cwd fallback...")
            }
        }

        // Strategy 4: Fallback using cwd to find the right Terminal (LAST RESORT)
        guard let cwd = fallbackCwd, !cwd.isEmpty else {
            throw TerminalInspectorError.commandExecutionFailed("No TTY, window/tab ID, or cwd available to identify Terminal tab")
        }

        print("📤 Fallback: Executing command by cwd: \(cwd)")
        print("   Command: \(command)")

        // Escape the command for AppleScript
        let escapedCommand = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        let escapedCwd = cwd
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        // Calculate adaptive delay based on command length
        // Assume typing speed ~50 chars/sec + 20% buffer for processing
        // Formula: 0.3s base + (chars / 50) * 1.2, max 3s
        let commandLength = Double(command.count)
        let typingTime = commandLength / 50.0 * 1.2  // typing + 20% buffer
        let adaptiveDelay = min(0.3 + typingTime, 3.0)
        let delayString = String(format: "%.2f", adaptiveDelay)

        // Find tab by cwd and use System Events to send keystrokes
        let script = """
        tell application "Terminal"
            set targetWindow to missing value
            set targetTab to missing value
            set targetCwd to "\(escapedCwd)"

            -- Search through all windows and tabs for matching directory
            repeat with w in windows
                repeat with t in tabs of w
                    try
                        set ttyName to tty of t
                        set cwdResult to do shell script "lsof -a -d cwd -c '^lsof' -t " & ttyName & " 2>/dev/null | head -1 | xargs -I{} lsof -a -d cwd -p {} -Fn 2>/dev/null | grep '^n' | cut -c2- | head -1" as text

                        if cwdResult contains targetCwd or targetCwd contains cwdResult then
                            set targetWindow to w
                            set targetTab to t
                            exit repeat
                        end if
                    end try
                end repeat
                if targetWindow is not missing value then exit repeat
            end repeat

            -- If not found by cwd, try matching by window name/title
            if targetWindow is missing value then
                repeat with w in windows
                    try
                        set winName to name of w
                        set targetDirName to do shell script "basename " & quoted form of targetCwd
                        if winName contains targetDirName then
                            set targetWindow to w
                            set targetTab to first tab of w
                            exit repeat
                        end if
                    end try
                end repeat
            end if

            -- Focus and use System Events to send keystrokes
            if targetWindow is not missing value then
                activate
                set index of targetWindow to 1
                if targetTab is not missing value then
                    set selected of targetTab to true
                    delay 0.2

                    -- Use System Events to send actual keystrokes (works for interactive apps)
                    tell application "System Events"
                        keystroke "\(escapedCommand)"
                        delay \(delayString)
                        keystroke return
                    end tell
                end if
                return "Command sent to session at: " & targetCwd
            else
                return "ERROR: No Terminal window found for directory: " & targetCwd
            end if
        end tell
        """

        print("📏 Command length: \(command.count) chars → delay: \(delayString)s")

        do {
            let result = try await executeViaOSAScript(script)
            if result.hasPrefix("ERROR:") {
                throw TerminalInspectorError.commandExecutionFailed(result)
            }
            print("✅ Command sent to target session")
            return result
        } catch {
            print("❌ Failed to execute in target session: \(error)")
            throw error
        }
    }

    // MARK: - Direct TTY Write

    /// Write a command directly to a TTY device
    /// This bypasses AppleScript and sends input directly to the terminal's foreground process
    private func writeToTTY(command: String, tty: String) async throws -> String {
        // Validate TTY path
        let ttyPath = normalizeTTYPath(tty)
        guard ttyPath.hasPrefix("/dev/tty") else {
            throw TerminalInspectorError.commandExecutionFailed("Invalid TTY path: \(tty)")
        }

        // Check if TTY exists
        guard FileManager.default.fileExists(atPath: ttyPath) else {
            throw TerminalInspectorError.commandExecutionFailed("TTY not found: \(ttyPath)")
        }

        // Focus the Terminal window first (using AppleScript without keystrokes)
        let ttyVariants = normalizeTTYVariants(ttyPath)
        let focusScript = """
        tell application "Terminal"
            set targetWindow to missing value
            set targetTab to missing value
            set targetTtyFull to "\(ttyVariants.full)"
            set targetTtyShort to "\(ttyVariants.short)"

            repeat with w in windows
                repeat with t in tabs of w
                    try
                        if tty of t is targetTtyFull or tty of t is targetTtyShort then
                            set targetWindow to w
                            set targetTab to t
                            exit repeat
                        end if
                    end try
                end repeat
                if targetWindow is not missing value then exit repeat
            end repeat

            if targetWindow is not missing value then
                activate
                set index of targetWindow to 1
                set selected of targetTab to true
                return "focused"
            else
                return "not_found"
            end if
        end tell
        """

        let focusResult = try await executeViaOSAScript(focusScript)
        if focusResult.trimmingCharacters(in: .whitespacesAndNewlines) == "not_found" {
            throw TerminalInspectorError.commandExecutionFailed("TTY not found in any Terminal tab: \(tty)")
        }

        // Small delay to ensure focus
        try await Task.sleep(nanoseconds: 100_000_000) // 100ms

        // Write directly to TTY using Swift's FileHandle for precise control
        // This writes the command bytes followed by a newline character (ASCII 10)
        print("🔧 Writing to TTY via FileHandle: \(command) > \(ttyPath)")

        do {
            let fileHandle = try FileHandle(forWritingTo: URL(fileURLWithPath: ttyPath))
            defer { try? fileHandle.close() }

            // Convert command to bytes and append newline (ASCII 10 = Enter key)
            let commandWithNewline = command + "\n"
            guard let data = commandWithNewline.data(using: .utf8) else {
                throw TerminalInspectorError.commandExecutionFailed("Failed to encode command")
            }

            try fileHandle.write(contentsOf: data)
            print("✅ Command written directly to TTY via FileHandle (with newline byte)")
            return "Command sent to TTY: \(ttyPath)"
        } catch {
            print("⚠️ FileHandle write failed: \(error), trying shell fallback...")
        }

        // Fallback: Use shell with multiple methods
        // Method 1: Try printf with $'...' syntax for literal newline
        var process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        // Use $'...\n' which bash interprets as a literal newline
        let escapedCmd = command.replacingOccurrences(of: "'", with: "'\\''")
        process.arguments = ["-c", "printf '%s' $'\(escapedCmd)\\n' > \(ttyPath)"]

        var outputPipe = Pipe()
        var errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        print("🔧 Fallback: printf with $'...\\n' > \(tty)")

        try process.run()
        process.waitUntilExit()

        if process.terminationStatus == 0 {
            print("✅ Command written via printf fallback")
            return "Command sent to TTY: \(ttyPath)"
        }

        // Method 2: Try echo which adds newline by default
        process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", "echo \(command.shellEscaped) > \(ttyPath)"]

        outputPipe = Pipe()
        errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        print("🔧 Fallback 2: echo > \(tty)")

        try process.run()
        process.waitUntilExit()

        if process.terminationStatus != 0 {
            let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            let errorString = String(data: errorData, encoding: .utf8) ?? "Unknown error"
            throw TerminalInspectorError.commandExecutionFailed("TTY write failed: \(errorString)")
        }

        print("✅ Command written via echo fallback")
        return "Command sent to TTY: \(ttyPath)"
    }

    /// Execute command using terminal window and tab IDs (most reliable method)
    private func executeCommandInTab(command: String, terminalId: String, tabId: String) async throws -> String {
        print("📤 Executing in Terminal window \(terminalId), tab \(tabId) using direct tab selection")

        // Escape the command for AppleScript
        let escapedCommand = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        // Calculate adaptive delay based on command length
        let commandLength = Double(command.count)
        let typingTime = commandLength / 50.0 * 1.2  // typing + 20% buffer
        let adaptiveDelay = min(0.3 + typingTime, 3.0)
        let delayString = String(format: "%.2f", adaptiveDelay)

        // Use System Events to send keystrokes to the specific window and tab
        let script = """
        tell application "Terminal"
            try
                set targetWindow to window \(terminalId)
                set targetTab to tab \(tabId) of targetWindow

                -- Focus the window and tab
                activate
                set index of targetWindow to 1
                set selected of targetTab to true
                delay 0.2

                -- Use System Events to send keystrokes
                tell application "System Events"
                    keystroke "\(escapedCommand)"
                    delay \(delayString)
                    keystroke return
                end tell

                return "Command sent to Terminal Window \(terminalId), Tab \(tabId)"
            on error errMsg
                return "ERROR: " & errMsg
            end try
        end tell
        """

        print("📏 Command length: \(command.count) chars → delay: \(delayString)s")
        let result = try await executeViaOSAScript(script)
        if result.hasPrefix("ERROR:") {
            throw TerminalInspectorError.commandExecutionFailed(result)
        }
        print("✅ Command sent via System Events keystroke (with return)")
        return result
    }

    private func executeCommandInTab(command: String, tty: String) async throws -> String {
        print("📤 Trying AppleScript keystroke simulation for TTY: \(tty)")

        // Escape the command for AppleScript
        let escapedCommand = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        let ttyVariants = normalizeTTYVariants(tty)

        // Calculate adaptive delay based on command length
        // Assume typing speed ~50 chars/sec + 20% buffer for processing
        // Formula: 0.3s base + (chars / 50) * 1.2, max 3s
        let commandLength = Double(command.count)
        let typingTime = commandLength / 50.0 * 1.2  // typing + 20% buffer
        let adaptiveDelay = min(0.3 + typingTime, 3.0)
        let delayString = String(format: "%.2f", adaptiveDelay)

        // Use System Events to send actual keystrokes (works for interactive apps like Claude Code)
        let script = """
        tell application "Terminal"
            set targetWindow to missing value
            set targetTab to missing value
            set targetTtyFull to "\(ttyVariants.full)"
            set targetTtyShort to "\(ttyVariants.short)"

            -- Search through all windows and tabs for matching TTY
            repeat with w in windows
                repeat with t in tabs of w
                    try
                        if tty of t is targetTtyFull or tty of t is targetTtyShort then
                            set targetWindow to w
                            set targetTab to t
                            exit repeat
                        end if
                    end try
                end repeat
                if targetWindow is not missing value then exit repeat
            end repeat

            -- If found, focus that window and tab
            if targetWindow is not missing value then
                activate
                set index of targetWindow to 1
                set selected of targetTab to true
                delay 0.2

                -- Use System Events to send keystrokes (works for interactive apps)
                tell application "System Events"
                    keystroke "\(escapedCommand)"
                    delay \(delayString)
                    keystroke return
                end tell

                return "Command sent to TTY: " & targetTtyFull
            else
                return "ERROR: No Terminal tab found with TTY: " & targetTtyFull
            end if
        end tell
        """

        print("📏 Command length: \(command.count) chars → delay: \(delayString)s")
        let result = try await executeViaOSAScript(script)
        if result.hasPrefix("ERROR:") {
            throw TerminalInspectorError.commandExecutionFailed(result)
        }
        print("✅ Command sent via System Events keystroke (with return)")
        return result
    }

    private func normalizeTTYPath(_ tty: String) -> String {
        if tty.hasPrefix("/dev/") {
            return tty
        }
        return "/dev/" + tty
    }

    private func normalizeTTYVariants(_ tty: String) -> (full: String, short: String) {
        let full = normalizeTTYPath(tty)
        let short = full.replacingOccurrences(of: "/dev/", with: "")
        return (full: full, short: short)
    }

    private func executeAppleScriptCommand(_ command: String) async throws -> String {
        print("📤 Executing command in Terminal: \(command)")

        // Check if Terminal is running first
        guard isTerminalRunning() else {
            print("❌ Terminal.app is not running")
            throw TerminalInspectorError.terminalNotRunning
        }

        // Capture Terminal content BEFORE running command
        let contentBefore = (try? readTerminalBuffer()) ?? ""
        let lineCountBefore = contentBefore.components(separatedBy: "\n").count

        // Escape special characters for AppleScript
        let escapedCommand = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        // Use Terminal's native "do script" - this doesn't require keystroke permission
        // "do script in front window" sends command to the current tab
        let script = """
        tell application "Terminal"
            activate
            delay 0.2
            -- Send command to the front window's selected tab
            do script "\(escapedCommand)" in selected tab of front window
        end tell
        """

        print("📜 Executing via Terminal's do script...")

        do {
            _ = try await executeViaOSAScript(script)
            print("✅ Command sent via do script")

            // Wait for command to complete by detecting new output
            let output = try await waitForNewOutput(lineCountBefore: lineCountBefore, command: command, timeout: 30)
            return output
        } catch {
            print("❌ Failed: \(error)")
            throw error
        }
    }

    /// Wait for new output to appear in Terminal after command execution
    private func waitForNewOutput(lineCountBefore: Int, command: String, timeout: TimeInterval) async throws -> String {
        let maxLines = 500

        // Simple approach: wait a short time for command to execute, then read output
        // This works better with interactive apps like Claude Code
        try await Task.sleep(nanoseconds: 2_000_000_000)  // Wait 2 seconds

        print("⏳ Reading terminal output...")

        guard let content = try? readTerminalBuffer() else {
            throw TerminalInspectorError.commandExecutionFailed("Could not read terminal buffer")
        }

        let lines = content.components(separatedBy: "\n")
        let currentLineCount = lines.count

        // If we have new lines, extract them
        if currentLineCount > lineCountBefore {
            print("✅ Command output captured (\(currentLineCount - lineCountBefore) new lines)")

            // Extract new output (lines added after command)
            let newLines = Array(lines.suffix(currentLineCount - lineCountBefore))

            // Filter: skip first line (the command itself) and last line (prompt)
            let outputLines = newLines
                .dropFirst()  // Skip the command line
                .dropLast()   // Skip the new prompt
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }

            // Limit output
            let limitedLines = Array(outputLines.suffix(maxLines))
            return limitedLines.joined(separator: "\n")
        }

        // No new output - return last 50 lines as context
        print("ℹ️ No new lines detected, returning recent output")
        let recentLines = Array(lines.suffix(50))
        return recentLines.joined(separator: "\n")
    }

    /// Read current Terminal buffer content via AppleScript (more reliable than Accessibility API)
    private func readTerminalBuffer() throws -> String {
        let script = """
        tell application "Terminal"
            if (count of windows) > 0 then
                set currentTab to selected tab of front window
                return contents of currentTab
            else
                return ""
            end if
        end tell
        """

        var error: NSDictionary?
        if let appleScript = NSAppleScript(source: script) {
            let result = appleScript.executeAndReturnError(&error)
            if let error = error {
                print("❌ AppleScript error reading Terminal: \(error)")
                return ""
            }
            return result.stringValue ?? ""
        }

        return ""
    }

    private func executeViaOSAScript(_ script: String) async throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")

        // Write script to stdin
        let pipe = Pipe()
        process.standardInput = pipe

        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = outputPipe

        process.arguments = ["-e", script]

        print("🔧 Running: /usr/bin/osascript -e '\(script.prefix(100))...'")

        do {
            try process.run()
            process.waitUntilExit()

            let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: outputData, encoding: .utf8) ?? ""

            if process.terminationStatus != 0 {
                print("❌ osascript failed with status: \(process.terminationStatus)")
                print("   Output: \(output)")
                throw TerminalInspectorError.commandExecutionFailed(output.isEmpty ? "Command failed" : output)
            }

            print("✅ Command executed successfully")
            return output
        } catch {
            print("❌ Failed to run osascript: \(error)")
            throw TerminalInspectorError.commandExecutionFailed(error.localizedDescription)
        }
    }
}

// MARK: - Errors

enum TerminalInspectorError: LocalizedError {
    case noAccessibilityPermission
    case terminalNotRunning
    case noWindowFound
    case cannotAccessWindows
    case cannotReadBuffer
    case cannotAccessProcess
    case cursorPositionNotAvailable
    case commandExecutionFailed(String)

    var errorDescription: String? {
        switch self {
        case .noAccessibilityPermission:
            return "Accessibility permission is required to read terminal content"
        case .terminalNotRunning:
            return "Terminal.app is not currently running"
        case .noWindowFound:
            return "No Terminal window found"
        case .cannotAccessWindows:
            return "Cannot access Terminal windows"
        case .cannotReadBuffer:
            return "Cannot read terminal buffer"
        case .cannotAccessProcess:
            return "Cannot access process information"
        case .cursorPositionNotAvailable:
            return "Cursor position not available"
        case .commandExecutionFailed(let message):
            return "Command execution failed: \(message)"
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .noAccessibilityPermission:
            return "Grant Accessibility permission in System Settings > Privacy & Security"
        case .terminalNotRunning:
            return "Launch Terminal.app to inspect its content"
        case .commandExecutionFailed:
            return "Check that the command is valid and Terminal is accessible"
        default:
            return nil
        }
    }
}

// MARK: - Helper Extension

extension String {
    /// Trims null characters from a string (common when reading C strings)
    func trimmingZeroCharacters() -> String {
        return self.filter { $0 != "\0" }
    }

    /// Creates a string by trimming null characters
    init?(trimmingZeros data: Data, encoding: String.Encoding) {
        guard let str = String(data: data, encoding: encoding) else { return nil }
        self = str.trimmingZeroCharacters()
    }

    /// Escape string for safe use in shell commands
    var shellEscaped: String {
        // Use single quotes and escape any existing single quotes
        let escaped = self.replacingOccurrences(of: "'", with: "'\"'\"'")
        return "'\(escaped)'"
    }
}
