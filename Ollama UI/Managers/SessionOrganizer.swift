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

    init(id: UUID = UUID(), name: String, icon: String = "folder", description: String = "", sessions: [ClaudeSessionInfo] = [], sortOrder: Int = 0, personaId: UUID? = nil) {
        self.id = id
        self.name = name
        self.icon = icon
        self.description = description
        self.sessions = sessions
        self.sortOrder = sortOrder
        self.personaId = personaId
    }
}

struct ClaudeSessionInfo: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var sessionId: String  // Claude Code session ID
    var cwd: String?  // Working directory
    var tty: String?  // Terminal tab identifier (e.g., /dev/ttys001)
    var lastActive: Date
    var status: SessionStatus
    var notes: String

    enum SessionStatus: String, Codable {
        case active = "active"
        case idle = "idle"
        case completed = "completed"
    }

    init(id: UUID = UUID(), name: String, sessionId: String, cwd: String? = nil, tty: String? = nil, lastActive: Date = Date(), status: SessionStatus = .idle, notes: String = "") {
        self.id = id
        self.name = name
        self.sessionId = sessionId
        self.cwd = cwd
        self.tty = tty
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
        for (di, domain) in domains.enumerated() {
            for (wi, workspace) in domain.workspaces.enumerated() {
                if let si = workspace.sessions.firstIndex(where: { $0.id == session.id }) {
                    domains[di].workspaces[wi].sessions.remove(at: si)
                    if activeSessionId == session.sessionId {
                        activeSessionId = nil
                    }
                    invalidateSessionCache()
                    saveState()
                    return
                }
            }
        }
    }

    func selectSession(_ sessionId: String?) {
        activeSessionId = sessionId
        saveState()
    }

    // MARK: - Session Discovery

    /// Called when a new Claude Code session is detected
    /// Auto-assigns to Work domain based on project path
    func registerSession(sessionId: String, cwd: String?, tty: String? = nil) {
        // Check if already exists in hierarchy
        if findSession(bySessionId: sessionId) != nil {
            // Update last active time and tty (tty may change if Terminal tab is reopened)
            updateSessionActivity(sessionId: sessionId, tty: tty)
            return
        }

        // Check if in unassigned
        if unassignedSessions.contains(where: { $0.sessionId == sessionId }) {
            // Update the tty for unassigned session
            if let index = unassignedSessions.firstIndex(where: { $0.sessionId == sessionId }) {
                unassignedSessions[index].tty = tty
                unassignedSessions[index].lastActive = Date()
            }
            return
        }

        // Extract project name from path
        let projectName = cwd?.components(separatedBy: "/").last ?? "Unknown Project"

        // Create the session with tty
        let session = ClaudeSessionInfo(
            name: projectName,
            sessionId: sessionId,
            cwd: cwd,
            tty: tty,
            status: .active
        )

        print("📁 Registering session \(sessionId.prefix(8))..., tty=\(tty ?? "nil")")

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

    func updateSessionActivity(sessionId: String, tty: String? = nil) {
        for (di, domain) in domains.enumerated() {
            for (wi, workspace) in domain.workspaces.enumerated() {
                if let si = workspace.sessions.firstIndex(where: { $0.sessionId == sessionId }) {
                    domains[di].workspaces[wi].sessions[si].lastActive = Date()
                    domains[di].workspaces[wi].sessions[si].status = .active
                    // Update tty if provided (it may change if Terminal is reopened)
                    if let tty = tty {
                        domains[di].workspaces[wi].sessions[si].tty = tty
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
