//
//  SessionOrganizer.swift
//  Ollama UI
//
//  Manages hierarchical organization of Claude Code sessions:
//  Domain → Workspace → Session
//

import Foundation
import Combine
import os.lock

// MARK: - TTY Management Types

/// Information about a Terminal tab for TTY selection
struct TerminalTabInfo: Identifiable, Equatable {
    let id: String  // TTY path as unique identifier
    let tty: String
    let windowId: String?
    let tabId: String?
    let cwd: String?
    let title: String?
    let isClaudeSession: Bool
    let lastSeen: Date

    var displayName: String {
        if let title = title, !title.isEmpty {
            // Extract project name from title (e.g., "claude — ~/projects/OllamaUI" -> "OllamaUI")
            if let lastComponent = title.split(separator: "/").last {
                return String(lastComponent)
            }
            return title
        }
        if let cwd = cwd, !cwd.isEmpty {
            return URL(fileURLWithPath: cwd).lastPathComponent
        }
        return shortTTY
    }

    var shortTTY: String {
        tty.replacingOccurrences(of: "/dev/", with: "")
    }
}

/// Validation status for a TTY device
enum TTYValidationStatus: Equatable {
    case unknown
    case validating
    case valid
    case invalid
    case stale  // TTY exists but no active process
}

// MARK: - Data Models (prefixed with Claude to avoid conflicts)

struct ClaudeDomain: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var icon: String  // SF Symbol name
    var color: String  // Hex color
    var workspaces: [ClaudeWorkspace]
    var sortOrder: Int

    init(id: UUID = UUID(), name: String, icon: String = "folder", color: String = "#007AFF", workspaces: [ClaudeWorkspace] = [], sortOrder: Int = 0) {
        self.id = id
        self.name = name
        self.icon = icon
        self.color = color
        self.workspaces = workspaces
        self.sortOrder = sortOrder
    }

    static let defaultDomains: [ClaudeDomain] = [
        ClaudeDomain(name: "Work", icon: "briefcase", color: "#007AFF", sortOrder: 0),
        ClaudeDomain(name: "Personal", icon: "person", color: "#34C759", sortOrder: 1),
        ClaudeDomain(name: "Household", icon: "house", color: "#FF9500", sortOrder: 2)
    ]
}

struct ClaudeWorkspace: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var icon: String
    var description: String
    var sessions: [ClaudeSessionInfo]
    var sortOrder: Int
    var personaId: UUID?  // Per-project persona (nil = use global default)
    var autoEnabled: Bool  // Per-workspace auto-send mode

    init(id: UUID = UUID(), name: String, icon: String = "folder", description: String = "", sessions: [ClaudeSessionInfo] = [], sortOrder: Int = 0, personaId: UUID? = nil, autoEnabled: Bool = false) {
        self.id = id
        self.name = name
        self.icon = icon
        self.description = description
        self.sessions = sessions
        self.sortOrder = sortOrder
        self.personaId = personaId
        self.autoEnabled = autoEnabled
    }
}

struct ClaudeSessionInfo: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var sessionId: String  // Claude Code session ID
    var cwd: String?  // Working directory
    var tty: String?  // Terminal tab identifier (e.g., /dev/ttys001)
    var terminalId: String?  // Terminal window number (e.g., "1", "2")
    var tabId: String?  // Tab index within window (e.g., "1", "2", "3")
    var lastActive: Date
    var status: SessionStatus
    var notes: String

    enum SessionStatus: String, Codable {
        case active = "active"
        case idle = "idle"
        case completed = "completed"
    }

    init(id: UUID = UUID(), name: String, sessionId: String, cwd: String? = nil, tty: String? = nil, terminalId: String? = nil, tabId: String? = nil, lastActive: Date = Date(), status: SessionStatus = .idle, notes: String = "") {
        self.id = id
        self.name = name
        self.sessionId = sessionId
        self.cwd = cwd
        self.tty = tty
        self.terminalId = terminalId
        self.tabId = tabId
        self.lastActive = lastActive
        self.status = status
        self.notes = notes
    }
}

// MARK: - Session Organizer Manager

@MainActor
class SessionOrganizer: ObservableObject {
    static let shared = SessionOrganizer()

    // MARK: - Published State

    @Published var domains: [ClaudeDomain] = []
    @Published var activeDomainId: UUID?
    @Published var activeWorkspaceId: UUID?
    @Published var activeSessionId: String?  // Claude session ID (not UUID)

    // Unassigned sessions (detected but not yet organized)
    @Published var unassignedSessions: [ClaudeSessionInfo] = []

    // MARK: - TTY Selection State

    /// Manual TTY override for command execution (nil = use session's default TTY)
    @Published var selectedTargetTTY: String?

    /// Available terminal tabs discovered from Terminal.app
    @Published var availableTerminalTabs: [TerminalTabInfo] = []

    /// Whether we're currently refreshing the TTY list
    @Published var isRefreshingTTYs: Bool = false

    /// Validation status for each TTY
    @Published var ttyValidationStatus: [String: TTYValidationStatus] = [:]

    // MARK: - Thread-Safe Session Cache

    /// Thread-safe cache for flattened sessions list
    /// Uses lock for concurrent access protection and debouncing for rapid updates
    private let _cacheLock = NSLock()
    private var _cachedAllSessions: [ClaudeSessionInfo]?
    private var _cacheVersion: Int = 0
    private var _cacheInvalidationTask: Task<Void, Never>?

    /// Debounce interval for cache invalidation (coalesces rapid updates)
    private let cacheInvalidationDebounceMs: UInt64 = 50

    // MARK: - Computed Properties

    var activeDomain: ClaudeDomain? {
        domains.first { $0.id == activeDomainId }
    }

    var activeWorkspace: ClaudeWorkspace? {
        activeDomain?.workspaces.first { $0.id == activeWorkspaceId }
    }

    var activeSession: ClaudeSessionInfo? {
        guard let sessionId = activeSessionId else { return nil }
        return findSession(bySessionId: sessionId)
    }

    /// Get all sessions across all domains and workspaces (including unassigned)
    /// Thread-safe with caching to avoid O(n) traversal on repeated access
    var allSessions: [ClaudeSessionInfo] {
        _cacheLock.lock()
        defer { _cacheLock.unlock() }

        // Return cached version if available
        if let cached = _cachedAllSessions {
            return cached
        }

        // Build flattened list
        var sessions: [ClaudeSessionInfo] = []
        sessions.reserveCapacity(estimatedSessionCountUnsafe)

        for domain in domains {
            for workspace in domain.workspaces {
                sessions.append(contentsOf: workspace.sessions)
            }
        }
        sessions.append(contentsOf: unassignedSessions)

        // Cache the result
        _cachedAllSessions = sessions
        return sessions
    }

    /// Estimated total session count (for capacity reservation)
    /// Must be called within lock
    private var estimatedSessionCountUnsafe: Int {
        var count = unassignedSessions.count
        for domain in domains {
            for workspace in domain.workspaces {
                count += workspace.sessions.count
            }
        }
        return count
    }

    /// Invalidate the cached sessions list with debouncing
    /// Coalesces rapid successive invalidations to avoid unnecessary re-allocations
    private func invalidateSessionCache() {
        // Cancel any pending invalidation
        _cacheInvalidationTask?.cancel()

        // Increment version immediately to mark cache as stale
        _cacheVersion += 1
        let currentVersion = _cacheVersion

        // Debounce: actual cache clear happens after delay
        // This coalesces rapid successive updates (e.g., bulk session changes)
        _cacheInvalidationTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: self?.cacheInvalidationDebounceMs ?? 50 * 1_000_000)

            guard !Task.isCancelled else { return }

            await MainActor.run { [weak self] in
                guard let self = self else { return }
                // Only clear if no newer invalidation occurred
                if self._cacheVersion == currentVersion {
                    self._cacheLock.lock()
                    self._cachedAllSessions = nil
                    self._cacheLock.unlock()
                }
            }
        }
    }

    /// Force immediate cache invalidation (no debounce)
    /// Use when you need the cache cleared synchronously
    private func invalidateSessionCacheImmediately() {
        _cacheInvalidationTask?.cancel()
        _cacheVersion += 1
        _cacheLock.lock()
        _cachedAllSessions = nil
        _cacheLock.unlock()
    }

    /// Check if a session ID matches the active selection
    func isActiveSession(_ sessionId: String) -> Bool {
        // If no active session selected, accept all
        guard let active = activeSessionId else { return true }
        return sessionId == active
    }

    /// Check if a session belongs to the active workspace
    func isInActiveWorkspace(_ sessionId: String) -> Bool {
        guard let workspace = activeWorkspace else { return true }
        return workspace.sessions.contains { $0.sessionId == sessionId }
    }

    // MARK: - Persistence

    private let domainsKey = "sessionOrganizer.domains"
    private let activeDomainKey = "sessionOrganizer.activeDomain"
    private let activeWorkspaceKey = "sessionOrganizer.activeWorkspace"
    private let activeSessionKey = "sessionOrganizer.activeSession"

    private init() {
        loadState()
    }

    func loadState() {
        // Load domains
        if let data = UserDefaults.standard.data(forKey: domainsKey),
           let decoded = try? JSONDecoder().decode([ClaudeDomain].self, from: data) {
            domains = decoded
        } else {
            domains = ClaudeDomain.defaultDomains
            saveState()
        }

        // Load active selections
        if let idString = UserDefaults.standard.string(forKey: activeDomainKey),
           let id = UUID(uuidString: idString) {
            activeDomainId = id
        }
        if let idString = UserDefaults.standard.string(forKey: activeWorkspaceKey),
           let id = UUID(uuidString: idString) {
            activeWorkspaceId = id
        }
        activeSessionId = UserDefaults.standard.string(forKey: activeSessionKey)

        // Invalidate cache immediately after loading new data (no debounce needed here)
        invalidateSessionCacheImmediately()

        // Auto-cleanup old completed sessions on startup
        Task {
            let deletedCount = await autoCleanupOldSessions(olderThanDays: 7)
            if deletedCount > 0 {
                print("🧹 Startup cleanup: Removed \(deletedCount) old sessions")
            }
        }
    }

    func saveState() {
        if let encoded = try? JSONEncoder().encode(domains) {
            UserDefaults.standard.set(encoded, forKey: domainsKey)
        }
        if let id = activeDomainId {
            UserDefaults.standard.set(id.uuidString, forKey: activeDomainKey)
        }
        if let id = activeWorkspaceId {
            UserDefaults.standard.set(id.uuidString, forKey: activeWorkspaceKey)
        }
        if let id = activeSessionId {
            UserDefaults.standard.set(id, forKey: activeSessionKey)
        }
    }

    // MARK: - TTY Validation & Cleanup

    /// Validate all sessions and clean up those with invalid TTYs or unreachable terminals
    /// - Parameter action: What to do with invalid sessions (.markCompleted, .clearTTY, or .remove)
    /// - Returns: Number of sessions cleaned up
    @discardableResult
    func cleanupInvalidTTYs(action: TTYCleanupAction = .clearTTY) async -> Int {
        let terminal = TerminalInspector.shared
        var cleanedCount = 0

        // Only validate active or idle sessions, skip completed ones
        let activeSessions = allSessions.filter { $0.status != .completed }

        guard !activeSessions.isEmpty else {
            print("✅ No active sessions to validate")
            return 0
        }

        print("🔍 Validating \(activeSessions.count) active sessions...")

        // Step 1: Validate sessions with TTY
        let sessionsWithTTY = activeSessions.filter { $0.tty != nil && !$0.tty!.isEmpty }

        if !sessionsWithTTY.isEmpty {
            print("🔍 Checking \(sessionsWithTTY.count) sessions with TTY...")
            let ttys = sessionsWithTTY.compactMap { $0.tty }
            let validationResults = await terminal.validateTTYs(ttys)

            for session in sessionsWithTTY {
                guard let tty = session.tty,
                      let isValid = validationResults[tty],
                      !isValid else {
                    continue
                }

                print("⚠️ Cleaning up session with invalid TTY: \(session.name) (\(tty))")
                await cleanupSession(session, action: action)
                cleanedCount += 1
            }
        }

        // Step 2: Clean up sessions without valid TTY
        // Sessions without TTY or with "not a tty" are considered invalid
        let sessionsWithoutTTY = activeSessions.filter {
            $0.tty == nil || $0.tty!.isEmpty || $0.tty == "not a tty"
        }

        if !sessionsWithoutTTY.isEmpty {
            print("🔍 Cleaning up \(sessionsWithoutTTY.count) sessions without valid TTY...")

            for session in sessionsWithoutTTY {
                print("⚠️ Cleaning up session without TTY: \(session.name) (tty: \(session.tty ?? "nil"))")
                await cleanupSession(session, action: action)
                cleanedCount += 1
            }
        }

        if cleanedCount > 0 {
            print("✅ Cleaned up \(cleanedCount) sessions without active terminals")
            saveState()
        } else {
            print("✅ All active sessions have valid terminals")
        }

        return cleanedCount
    }

    /// Clean up a single session (helper method)
    private func cleanupSession(_ session: ClaudeSessionInfo, action: TTYCleanupAction) async {
        switch action {
        case .markCompleted:
            updateSessionStatus(session.sessionId, status: .completed)
            // Archive conversation with size limits
            SessionConversationStore.shared.archiveSession(session.sessionId)
        case .clearTTY:
            clearSessionTTY(session.sessionId)
        case .remove:
            deleteSession(sessionId: session.sessionId)
        }
    }

    /// Clear the TTY from a session (keeps the session but removes TTY reference)
    private func clearSessionTTY(_ sessionId: String) {
        for domainIndex in domains.indices {
            for workspaceIndex in domains[domainIndex].workspaces.indices {
                if let sessionIndex = domains[domainIndex].workspaces[workspaceIndex].sessions.firstIndex(where: { $0.sessionId == sessionId }) {
                    domains[domainIndex].workspaces[workspaceIndex].sessions[sessionIndex].tty = nil
                    print("🧹 Cleared TTY from session: \(sessionId)")
                    invalidateSessionCache()
                    return
                }
            }
        }
    }

    /// Update session status
    private func updateSessionStatus(_ sessionId: String, status: ClaudeSessionInfo.SessionStatus) {
        for domainIndex in domains.indices {
            for workspaceIndex in domains[domainIndex].workspaces.indices {
                if let sessionIndex = domains[domainIndex].workspaces[workspaceIndex].sessions.firstIndex(where: { $0.sessionId == sessionId }) {
                    domains[domainIndex].workspaces[workspaceIndex].sessions[sessionIndex].status = status
                    print("📝 Updated session status to \(status): \(sessionId)")
                    invalidateSessionCache()
                    return
                }
            }
        }
    }

    enum TTYCleanupAction {
        case markCompleted  // Mark session as completed
        case clearTTY      // Remove TTY reference but keep session
        case remove        // Delete the session entirely
    }

    /// Delete all completed sessions and their conversation data
    /// - Returns: Number of sessions deleted
    @discardableResult
    func deleteCompletedSessions() -> Int {
        let completedSessions = allSessions.filter { $0.status == .completed }

        guard !completedSessions.isEmpty else {
            print("✅ No completed sessions to delete")
            return 0
        }

        print("🗑️ Deleting \(completedSessions.count) completed sessions...")

        for session in completedSessions {
            print("🗑️ Deleting session: \(session.name) (\(session.sessionId.prefix(8)))")
            deleteSession(sessionId: session.sessionId)
        }

        print("✅ Deleted \(completedSessions.count) completed sessions")
        return completedSessions.count
    }

    /// Auto-cleanup sessions older than specified days
    /// - Parameter days: Age threshold in days (default: 7)
    /// - Returns: Number of sessions deleted
    @discardableResult
    func autoCleanupOldSessions(olderThanDays days: Int = 7) -> Int {
        let cutoffDate = Calendar.current.date(byAdding: .day, value: -days, to: Date())!
        let oldSessions = allSessions.filter { session in
            session.status == .completed && session.lastActive < cutoffDate
        }

        guard !oldSessions.isEmpty else {
            print("✅ No old sessions to clean up (age: \(days) days)")
            return 0
        }

        print("🧹 Auto-cleanup: Deleting \(oldSessions.count) sessions older than \(days) days...")

        for session in oldSessions {
            let age = Calendar.current.dateComponents([.day], from: session.lastActive, to: Date()).day ?? 0
            print("🗑️ Deleting old session: \(session.name) (\(age) days old)")
            deleteSession(sessionId: session.sessionId)
        }

        print("✅ Auto-cleanup complete: Deleted \(oldSessions.count) old sessions")
        return oldSessions.count
    }

    // MARK: - TTY Discovery & Selection

    /// The effective TTY to use for command execution
    /// Returns selected override if set, otherwise the active session's TTY
    var effectiveTargetTTY: String? {
        if let selected = selectedTargetTTY {
            return selected
        }
        return activeSession?.tty
    }

    /// Discover all active Terminal tabs and their TTYs
    /// - Returns: Array of TerminalTabInfo representing each terminal tab
    func discoverActiveTerminalTabs() async -> [TerminalTabInfo] {
        isRefreshingTTYs = true
        defer { isRefreshingTTYs = false }

        do {
            let terminal = TerminalInspector.shared
            let tabs = try await terminal.enumerateTerminalTabs()

            // Get set of Claude session TTYs for marking
            let claudeSessionTTYs = Set(allSessions.compactMap { $0.tty })

            // Convert to TerminalTabInfo
            let terminalTabs = tabs.map { tab in
                let ttyPath = tab.tty.hasPrefix("/dev/") ? tab.tty : "/dev/\(tab.tty)"
                let isClaudeSession = claudeSessionTTYs.contains(ttyPath) || claudeSessionTTYs.contains(tab.tty)

                return TerminalTabInfo(
                    id: ttyPath,
                    tty: ttyPath,
                    windowId: String(tab.windowId),
                    tabId: String(tab.tabId),
                    cwd: tab.cwd,
                    title: tab.title,
                    isClaudeSession: isClaudeSession,
                    lastSeen: Date()
                )
            }

            // Update available tabs
            availableTerminalTabs = terminalTabs

            // Initialize validation status for new TTYs
            for tab in terminalTabs {
                if ttyValidationStatus[tab.tty] == nil {
                    ttyValidationStatus[tab.tty] = .unknown
                }
            }

            print("🔍 Discovered \(terminalTabs.count) terminal tabs")
            return terminalTabs
        } catch {
            print("❌ Failed to discover terminal tabs: \(error)")
            return []
        }
    }

    /// Validate a specific TTY
    /// - Parameter tty: The TTY device path to validate
    func validateTTY(_ tty: String) async {
        ttyValidationStatus[tty] = .validating

        let isValid = await TerminalInspector.shared.isTTYValid(tty)

        ttyValidationStatus[tty] = isValid ? .valid : .invalid

        // If the selected TTY is now invalid, clear the selection
        if !isValid && selectedTargetTTY == tty {
            print("⚠️ Selected TTY \(tty) is no longer valid, clearing selection")
            selectedTargetTTY = nil
        }
    }

    /// Validate all discovered TTYs
    func validateAllTTYs() async {
        for tab in availableTerminalTabs {
            await validateTTY(tab.tty)
        }
    }

    /// Select a TTY for command execution
    /// - Parameter tty: The TTY to select, or nil to use session default
    func selectTargetTTY(_ tty: String?) {
        selectedTargetTTY = tty
        if let tty = tty {
            print("🎯 Selected target TTY: \(tty)")
        } else {
            print("🎯 Cleared TTY selection, using session default")
        }
    }

    // MARK: - Domain Management

    func addDomain(_ domain: ClaudeDomain) {
        var newDomain = domain
        newDomain.sortOrder = domains.count
        domains.append(newDomain)
        saveState()
    }

    func updateDomain(_ domain: ClaudeDomain) {
        if let index = domains.firstIndex(where: { $0.id == domain.id }) {
            domains[index] = domain
            saveState()
        }
    }

    func deleteDomain(_ domain: ClaudeDomain) {
        domains.removeAll { $0.id == domain.id }
        if activeDomainId == domain.id {
            activeDomainId = nil
            activeWorkspaceId = nil
        }
        saveState()
    }

    func selectDomain(_ domain: ClaudeDomain?) {
        activeDomainId = domain?.id
        activeWorkspaceId = nil
        activeSessionId = nil
        saveState()
    }

    // MARK: - Workspace Management

    func addWorkspace(_ workspace: ClaudeWorkspace, toDomain domainId: UUID) {
        guard let index = domains.firstIndex(where: { $0.id == domainId }) else { return }
        var newWorkspace = workspace
        newWorkspace.sortOrder = domains[index].workspaces.count
        domains[index].workspaces.append(newWorkspace)
        saveState()
    }

    func updateWorkspace(_ workspace: ClaudeWorkspace, inDomain domainId: UUID) {
        guard let domainIndex = domains.firstIndex(where: { $0.id == domainId }),
              let workspaceIndex = domains[domainIndex].workspaces.firstIndex(where: { $0.id == workspace.id }) else { return }
        domains[domainIndex].workspaces[workspaceIndex] = workspace
        saveState()
    }

    func deleteWorkspace(_ workspace: ClaudeWorkspace, fromDomain domainId: UUID) {
        guard let domainIndex = domains.firstIndex(where: { $0.id == domainId }) else { return }
        domains[domainIndex].workspaces.removeAll { $0.id == workspace.id }
        if activeWorkspaceId == workspace.id {
            activeWorkspaceId = nil
        }
        saveState()
    }

    func selectWorkspace(_ workspace: ClaudeWorkspace?) {
        activeWorkspaceId = workspace?.id
        activeSessionId = nil
        saveState()
    }

    /// Set persona for a workspace (project)
    func setWorkspacePersona(_ personaId: UUID?, forWorkspace workspaceId: UUID) {
        for (di, domain) in domains.enumerated() {
            if let wi = domain.workspaces.firstIndex(where: { $0.id == workspaceId }) {
                domains[di].workspaces[wi].personaId = personaId
                saveState()
                return
            }
        }
    }

    /// Get persona for a session (looks up workspace persona)
    func getPersonaId(forSessionId sessionId: String) -> UUID? {
        guard let location = findLocation(forSessionId: sessionId) else {
            return nil
        }
        return location.workspace.personaId
    }

    /// Get auto-send mode for a session (looks up workspace autoEnabled)
    func isAutoEnabled(forSessionId sessionId: String) -> Bool {
        guard let location = findLocation(forSessionId: sessionId) else {
            return false  // Default to off for unassigned sessions
        }
        return location.workspace.autoEnabled
    }

    /// Set auto-send mode for a workspace
    func setAutoEnabled(_ enabled: Bool, forWorkspace workspaceId: UUID) {
        for (di, domain) in domains.enumerated() {
            if let wi = domain.workspaces.firstIndex(where: { $0.id == workspaceId }) {
                domains[di].workspaces[wi].autoEnabled = enabled
                saveState()
                return
            }
        }
    }

    /// Set auto-send mode for a session's workspace
    func setAutoEnabled(_ enabled: Bool, forSessionId sessionId: String) {
        guard let location = findLocation(forSessionId: sessionId) else {
            return
        }
        setAutoEnabled(enabled, forWorkspace: location.workspace.id)
    }

    // MARK: - Session Management

    func addSession(_ session: ClaudeSessionInfo, toWorkspace workspaceId: UUID, inDomain domainId: UUID) {
        guard let domainIndex = domains.firstIndex(where: { $0.id == domainId }),
              let workspaceIndex = domains[domainIndex].workspaces.firstIndex(where: { $0.id == workspaceId }) else { return }
        domains[domainIndex].workspaces[workspaceIndex].sessions.append(session)

        // Remove from unassigned if present
        unassignedSessions.removeAll { $0.sessionId == session.sessionId }

        invalidateSessionCache()
        saveState()
    }

    func updateSession(_ session: ClaudeSessionInfo) {
        for (di, domain) in domains.enumerated() {
            for (wi, workspace) in domain.workspaces.enumerated() {
                if let si = workspace.sessions.firstIndex(where: { $0.id == session.id }) {
                    domains[di].workspaces[wi].sessions[si] = session
                    invalidateSessionCache()
                    saveState()
                    return
                }
            }
        }
    }

    func deleteSession(_ session: ClaudeSessionInfo) {
        deleteSession(sessionId: session.sessionId)
    }

    func deleteSession(sessionId: String) {
        // Delete conversation data first
        SessionConversationStore.shared.deleteSession(sessionId)

        for (di, domain) in domains.enumerated() {
            for (wi, workspace) in domain.workspaces.enumerated() {
                if let si = workspace.sessions.firstIndex(where: { $0.sessionId == sessionId }) {
                    domains[di].workspaces[wi].sessions.remove(at: si)
                    if activeSessionId == sessionId {
                        activeSessionId = nil
                    }
                    invalidateSessionCache()
                    saveState()
                    print("🗑️ Deleted session and conversation data: \(sessionId)")
                    return
                }
            }
        }

        // Also check unassigned sessions
        if let index = unassignedSessions.firstIndex(where: { $0.sessionId == sessionId }) {
            unassignedSessions.remove(at: index)
            if activeSessionId == sessionId {
                activeSessionId = nil
            }
            invalidateSessionCache()
            saveState()
            print("🗑️ Deleted unassigned session: \(sessionId)")
        }
    }

    func selectSession(_ sessionId: String?) {
        activeSessionId = sessionId
        saveState()
    }

    // MARK: - Session Discovery

    /// Called when a new Claude Code session is detected
    /// Auto-assigns to Work domain based on project path
    func registerSession(sessionId: String, cwd: String?, tty: String? = nil, terminalId: String? = nil, tabId: String? = nil) {
        // Validate and sanitize TTY value
        // Only accept valid TTY paths, reject invalid values like "not a tty"
        let validTty: String? = {
            guard let ttyValue = tty, !ttyValue.isEmpty else { return nil }
            // Reject invalid TTY values
            let invalidValues = ["not a tty", "??", "undefined", "null"]
            if invalidValues.contains(ttyValue) || ttyValue.contains("not a tty") {
                print("⚠️ Rejecting invalid TTY value: \(ttyValue)")
                return nil
            }
            return ttyValue
        }()

        // Check if a session with same (cwd + tty) already exists
        // This allows reusing the same session entry when restarting Claude in the same terminal
        if let existingSession = findSessionByTerminal(cwd: cwd, tty: validTty) {
            print("📁 Reusing existing session \(existingSession.sessionId.prefix(8)) for terminal \(validTty ?? "nil")")
            // Update the session ID and last active time
            updateSessionId(oldId: existingSession.sessionId, newId: sessionId, tty: validTty)
            return
        }

        // Check if already exists in hierarchy by session ID
        if findSession(bySessionId: sessionId) != nil {
            // Update last active time and tty (tty may change if Terminal tab is reopened)
            updateSessionActivity(sessionId: sessionId, tty: validTty, terminalId: terminalId, tabId: tabId)
            return
        }

        // Check if in unassigned
        if unassignedSessions.contains(where: { $0.sessionId == sessionId }) {
            // Update the tty for unassigned session
            if let index = unassignedSessions.firstIndex(where: { $0.sessionId == sessionId }) {
                unassignedSessions[index].tty = validTty
                unassignedSessions[index].lastActive = Date()
            }
            return
        }

        // Extract project name from path
        let projectName = cwd?.components(separatedBy: "/").last ?? "Unknown Project"

        // Create the session with validated tty
        let session = ClaudeSessionInfo(
            name: projectName,
            sessionId: sessionId,
            cwd: cwd,
            tty: validTty,
            terminalId: terminalId,
            tabId: tabId,
            status: .active
        )

        print("📁 Registering session \(sessionId.prefix(8))..., tty=\(validTty ?? "nil")")

        // Auto-assign to Work domain if we have a valid project path
        if let cwd = cwd, !cwd.isEmpty {
            // Find or create Work domain
            let workDomain = findOrCreateWorkDomain()

            // Find or create workspace for this project
            let workspace = findOrCreateWorkspace(named: projectName, inDomain: workDomain.id)

            // Add session to workspace (this also invalidates cache)
            addSession(session, toWorkspace: workspace.id, inDomain: workDomain.id)
            print("📁 Auto-assigned session \(sessionId.prefix(8)) to Work/\(projectName)")
        } else {
            // No cwd - add to unassigned
            unassignedSessions.append(session)
            invalidateSessionCache()
        }
    }

    /// Find the Work domain or create it if it doesn't exist
    private func findOrCreateWorkDomain() -> ClaudeDomain {
        if let workDomain = domains.first(where: { $0.name == "Work" }) {
            return workDomain
        }

        // Create Work domain
        let workDomain = ClaudeDomain(
            name: "Work",
            icon: "briefcase",
            color: "#007AFF",
            sortOrder: 0
        )
        addDomain(workDomain)
        return workDomain
    }

    /// Find a workspace by name in a domain, or create it
    private func findOrCreateWorkspace(named name: String, inDomain domainId: UUID) -> ClaudeWorkspace {
        guard let domainIndex = domains.firstIndex(where: { $0.id == domainId }) else {
            // Shouldn't happen, but create a new workspace anyway
            let workspace = ClaudeWorkspace(name: name, icon: "folder.fill")
            return workspace
        }

        // Look for existing workspace with this name
        if let workspace = domains[domainIndex].workspaces.first(where: { $0.name == name }) {
            return workspace
        }

        // Create new workspace for this project
        let workspace = ClaudeWorkspace(
            name: name,
            icon: "folder.fill",
            description: "Sessions for \(name) project"
        )
        addWorkspace(workspace, toDomain: domainId)

        // Return the newly added workspace (need to fetch it again since addWorkspace modifies it)
        return domains[domainIndex].workspaces.first(where: { $0.name == name }) ?? workspace
    }

    func updateSessionActivity(sessionId: String, tty: String? = nil, terminalId: String? = nil, tabId: String? = nil) {
        for (di, domain) in domains.enumerated() {
            for (wi, workspace) in domain.workspaces.enumerated() {
                if let si = workspace.sessions.firstIndex(where: { $0.sessionId == sessionId }) {
                    domains[di].workspaces[wi].sessions[si].lastActive = Date()
                    domains[di].workspaces[wi].sessions[si].status = .active
                    // Update tty if provided (it may change if Terminal is reopened)
                    if let tty = tty {
                        domains[di].workspaces[wi].sessions[si].tty = tty
                    }
                    // Update terminal and tab IDs if provided
                    if let terminalId = terminalId {
                        domains[di].workspaces[wi].sessions[si].terminalId = terminalId
                    }
                    if let tabId = tabId {
                        domains[di].workspaces[wi].sessions[si].tabId = tabId
                    }
                    saveState()
                    return
                }
            }
        }
    }

    func findSession(bySessionId sessionId: String) -> ClaudeSessionInfo? {
        for domain in domains {
            for workspace in domain.workspaces {
                if let session = workspace.sessions.first(where: { $0.sessionId == sessionId }) {
                    return session
                }
            }
        }
        return nil
    }

    /// Find existing session by terminal (cwd + tty combo)
    func findSessionByTerminal(cwd: String?, tty: String?) -> ClaudeSessionInfo? {
        guard let cwd = cwd, !cwd.isEmpty,
              let tty = tty, !tty.isEmpty, tty != "not a tty" else {
            return nil
        }

        for domain in domains {
            for workspace in domain.workspaces {
                if let session = workspace.sessions.first(where: {
                    $0.cwd == cwd && $0.tty == tty
                }) {
                    return session
                }
            }
        }
        return nil
    }

    /// Update session ID when reusing a session for a new Claude Code instance
    func updateSessionId(oldId: String, newId: String, tty: String?) {
        for (domainIndex, domain) in domains.enumerated() {
            for (workspaceIndex, workspace) in domain.workspaces.enumerated() {
                if let sessionIndex = workspace.sessions.firstIndex(where: { $0.sessionId == oldId }) {
                    domains[domainIndex].workspaces[workspaceIndex].sessions[sessionIndex].sessionId = newId
                    domains[domainIndex].workspaces[workspaceIndex].sessions[sessionIndex].lastActive = Date()
                    if let tty = tty {
                        domains[domainIndex].workspaces[workspaceIndex].sessions[sessionIndex].tty = tty
                    }
                    invalidateSessionCache()
                    saveState()
                    return
                }
            }
        }
    }

    /// Get the domain and workspace for a session
    func findLocation(forSessionId sessionId: String) -> (domain: ClaudeDomain, workspace: ClaudeWorkspace)? {
        for domain in domains {
            for workspace in domain.workspaces {
                if workspace.sessions.contains(where: { $0.sessionId == sessionId }) {
                    return (domain, workspace)
                }
            }
        }
        return nil
    }

    // MARK: - Quick Actions

    /// Assign an unassigned session to a workspace
    func assignSession(_ sessionId: String, toWorkspace workspaceId: UUID, inDomain domainId: UUID, name: String? = nil) {
        guard let unassignedIndex = unassignedSessions.firstIndex(where: { $0.sessionId == sessionId }) else { return }

        var session = unassignedSessions[unassignedIndex]
        if let newName = name {
            session.name = newName
        }

        addSession(session, toWorkspace: workspaceId, inDomain: domainId)
    }

    /// Move a session to a different workspace
    func moveSession(_ session: ClaudeSessionInfo, toWorkspace workspaceId: UUID, inDomain domainId: UUID) {
        // Remove from current location
        deleteSession(session)

        // Add to new location
        addSession(session, toWorkspace: workspaceId, inDomain: domainId)
    }
}
