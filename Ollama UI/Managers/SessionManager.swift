//
//  SessionManager.swift
//  Ollama UI
//
//  Manages agent session lifecycle, persistence, and recovery.
//  Sessions are stored in the workspace folder structure.
//

import Foundation
import AppKit

/// Manages the lifecycle and persistence of agent sessions
@MainActor
class SessionManager: ObservableObject {
    static let shared = SessionManager()

    // MARK: - Published Properties

    @Published private(set) var currentSession: AgentSession?
    @Published private(set) var recentSessions: [AgentSession] = []
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?

    // MARK: - Private Properties

    private let fileManager = FileManager.default
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    // MARK: - Initialization

    private init() {}

    // MARK: - Session Lifecycle

    /// Create a new session for a chat
    func createSession(chatId: UUID, projectId: UUID?, workspacePath: String) async throws -> AgentSession {
        let sessionId = UUID()
        let sessionPath = buildSessionPath(workspacePath: workspacePath, sessionId: sessionId)

        // Create session directory structure
        try createSessionDirectories(at: sessionPath)

        let session = AgentSession(
            id: sessionId,
            chatId: chatId,
            projectId: projectId,
            workspacePath: sessionPath
        )

        // Save initial session
        try await saveSession(session)

        currentSession = session

        print("[SessionManager] Created session: \(sessionId) at \(sessionPath)")
        return session
    }

    /// Resume a session that was interrupted
    func resumeSession(from path: String) async throws -> AgentSession? {
        let sessionPath = URL(fileURLWithPath: path).appendingPathComponent("session.json")

        guard fileManager.fileExists(atPath: sessionPath.path) else {
            print("[SessionManager] No session file found at \(sessionPath.path)")
            return nil
        }

        do {
            let data = try Data(contentsOf: sessionPath)
            var session = try decoder.decode(AgentSession.self, from: data)

            // Mark as interrupted if it was active
            if session.status == .active {
                session.status = .interrupted
            }

            currentSession = session
            print("[SessionManager] Resumed session: \(session.id)")
            return session
        } catch {
            print("[SessionManager] Error loading session: \(error)")
            throw error
        }
    }

    /// End the current session
    func endSession(status: SessionStatus = .completed, summary: String? = nil) async throws {
        guard var session = currentSession else {
            print("[SessionManager] No active session to end")
            return
        }

        session.status = status
        session.endedAt = Date()
        session.summary = summary

        try await saveSession(session)

        // Add to recent sessions
        recentSessions.insert(session, at: 0)
        if recentSessions.count > 20 {
            recentSessions = Array(recentSessions.prefix(20))
        }

        currentSession = nil
        print("[SessionManager] Ended session: \(session.id) with status: \(status)")
    }

    /// Pause the current session
    func pauseSession() async throws {
        guard var session = currentSession else { return }

        session.status = .paused
        try await saveSession(session)
        currentSession = session

        print("[SessionManager] Paused session: \(session.id)")
    }

    // MARK: - Session Updates

    /// Update session interactions
    func updateInteractions(_ updater: (inout SessionInteractions) -> Void) async throws {
        guard var session = currentSession else { return }

        updater(&session.interactions)
        currentSession = session
        try await saveSession(session)
    }

    /// Update session perceptions
    func updatePerceptions(_ updater: (inout SessionPerceptions) -> Void) async throws {
        guard var session = currentSession else { return }

        updater(&session.perceptions)
        currentSession = session
        try await saveSession(session)
    }

    /// Update session memory
    func updateMemory(_ updater: (inout SessionMemory) -> Void) async throws {
        guard var session = currentSession else { return }

        updater(&session.memory)
        currentSession = session
        try await saveSession(session)
    }

    /// Update session experiences
    func updateExperiences(_ updater: (inout SessionExperiences) -> Void) async throws {
        guard var session = currentSession else { return }

        updater(&session.experiences)
        currentSession = session
        try await saveSession(session)
    }

    /// Record a message in the session
    func recordMessage(id: UUID, role: MessageRole, tokensIn: Int? = nil, tokensOut: Int? = nil) async throws {
        try await updateInteractions { interactions in
            interactions.addMessage(id: id, role: role, tokensIn: tokensIn, tokensOut: tokensOut)
        }
    }

    /// Record a tool call in the session
    func recordToolCall(id: UUID, tool: String, success: Bool, executionTime: TimeInterval) async throws {
        try await updateExperiences { experiences in
            experiences.recordToolCall(id: id, tool: tool, success: success, executionTime: executionTime)
        }
    }

    /// Record an error in the session
    func recordError(toolName: String, toolCallId: UUID, message: String, recovery: String? = nil) async throws {
        try await updateExperiences { experiences in
            experiences.recordError(toolName: toolName, toolCallId: toolCallId, message: message, recovery: recovery)
        }

        // Also record as lesson learned
        try await updateMemory { memory in
            memory.recordLesson(error: message, resolution: recovery)
        }
    }

    // MARK: - Screenshot Management

    /// Save a screenshot to the session
    func saveScreenshot(
        image: NSImage,
        url: String? = nil,
        toolCallId: UUID? = nil,
        trigger: ScreenshotTrigger = .toolCall,
        annotation: String? = nil
    ) async throws -> SessionScreenshot? {
        guard let session = currentSession else {
            print("[SessionManager] No active session for screenshot")
            return nil
        }

        let screenshotDir = URL(fileURLWithPath: session.workspacePath)
            .appendingPathComponent("screenshots")

        // Create filename with timestamp
        let timestamp = Int(Date().timeIntervalSince1970 * 1000)
        let screenshotCount = session.perceptions.screenshots.count + 1
        let filename = String(format: "%03d_%d.png", screenshotCount, timestamp)
        let filePath = screenshotDir.appendingPathComponent(filename)

        // Convert NSImage to PNG data
        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            print("[SessionManager] Failed to convert image to PNG")
            return nil
        }

        // Write to file
        do {
            try pngData.write(to: filePath)
        } catch {
            print("[SessionManager] Failed to write screenshot: \(error)")
            throw error
        }

        // Create screenshot record
        let screenshot = SessionScreenshot(
            timestamp: Date(),
            filename: "screenshots/\(filename)",
            url: url,
            toolCallId: toolCallId,
            width: Int(image.size.width),
            height: Int(image.size.height),
            annotation: annotation,
            trigger: trigger
        )

        // Update session
        try await updatePerceptions { perceptions in
            perceptions.addScreenshot(screenshot)
        }

        print("[SessionManager] Saved screenshot: \(filename)")
        return screenshot
    }

    /// Load a screenshot image from the session
    func loadScreenshot(_ screenshot: SessionScreenshot) -> NSImage? {
        guard let session = currentSession else { return nil }

        let path = URL(fileURLWithPath: session.workspacePath)
            .appendingPathComponent(screenshot.filename)

        guard fileManager.fileExists(atPath: path.path),
              let image = NSImage(contentsOf: path) else {
            print("[SessionManager] Failed to load screenshot: \(screenshot.filename)")
            return nil
        }

        return image
    }

    // MARK: - Timeline Generation

    /// Generate a timeline of all session activity
    func generateTimeline() -> [SessionTimelineEntry] {
        guard let session = currentSession else { return [] }

        var entries: [SessionTimelineEntry] = []

        // Add screenshots
        for screenshot in session.perceptions.screenshots {
            entries.append(.screenshot(screenshot))
        }

        // Add errors
        for error in session.experiences.errors {
            entries.append(.error(error))
        }

        // Add insights
        for insight in session.memory.insights {
            entries.append(.insight(insight))
        }

        // Add file views
        for fileView in session.perceptions.filesViewed {
            entries.append(.fileView(fileView))
        }

        // Add browser navigations
        for browserState in session.perceptions.browserStates {
            entries.append(.browserNavigation(
                url: browserState.url,
                title: browserState.title,
                timestamp: browserState.timestamp
            ))
        }

        // Sort by timestamp
        entries.sort { $0.timestamp < $1.timestamp }

        return entries
    }

    // MARK: - Session Listing

    /// Load recent sessions from workspace
    func loadRecentSessions(workspacePath: String) async throws {
        isLoading = true
        defer { isLoading = false }

        let sessionsDir = URL(fileURLWithPath: workspacePath)
            .appendingPathComponent("sessions")

        guard fileManager.fileExists(atPath: sessionsDir.path) else {
            recentSessions = []
            return
        }

        do {
            let contents = try fileManager.contentsOfDirectory(
                at: sessionsDir,
                includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey]
            )

            var sessions: [AgentSession] = []

            for sessionDir in contents {
                let sessionFile = sessionDir.appendingPathComponent("session.json")
                if fileManager.fileExists(atPath: sessionFile.path) {
                    let data = try Data(contentsOf: sessionFile)
                    let session = try decoder.decode(AgentSession.self, from: data)
                    sessions.append(session)
                }
            }

            // Sort by start date, most recent first
            recentSessions = sessions.sorted { $0.startedAt > $1.startedAt }

            print("[SessionManager] Loaded \(recentSessions.count) recent sessions")
        } catch {
            print("[SessionManager] Error loading recent sessions: \(error)")
            throw error
        }
    }

    /// Get a specific session by ID
    func getSession(id: UUID, workspacePath: String) async throws -> AgentSession? {
        let sessionPath = buildSessionPath(workspacePath: workspacePath, sessionId: id)
        let sessionFile = URL(fileURLWithPath: sessionPath).appendingPathComponent("session.json")

        guard fileManager.fileExists(atPath: sessionFile.path) else {
            return nil
        }

        let data = try Data(contentsOf: sessionFile)
        return try decoder.decode(AgentSession.self, from: data)
    }

    // MARK: - Session Export

    /// Export session as JSON
    func exportAsJSON() throws -> String {
        guard let session = currentSession else {
            throw SessionError.noActiveSession
        }

        let data = try encoder.encode(session)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    /// Export session timeline as Markdown
    func exportTimelineAsMarkdown() -> String {
        guard let session = currentSession else {
            return "# No Active Session\n"
        }

        var md = "# Agent Session Timeline\n\n"
        md += "**Session ID:** \(session.id)\n"
        md += "**Started:** \(session.startedAt.ISO8601Format())\n"
        if let ended = session.endedAt {
            md += "**Ended:** \(ended.ISO8601Format())\n"
        }
        md += "**Status:** \(session.status.displayName)\n"
        md += "**Duration:** \(session.formattedDuration)\n\n"

        md += "---\n\n"

        // Statistics
        md += "## Statistics\n\n"
        md += "- **Messages:** \(session.interactions.totalMessageCount)\n"
        md += "- **Tool Calls:** \(session.experiences.stats.totalToolCalls)\n"
        md += "- **Success Rate:** \(String(format: "%.1f%%", session.experiences.stats.successRate * 100))\n"
        md += "- **Screenshots:** \(session.perceptions.screenshots.count)\n"
        md += "- **Insights:** \(session.memory.insights.count)\n"
        md += "- **Errors:** \(session.experiences.errors.count)\n\n"

        md += "---\n\n"

        // Timeline
        md += "## Timeline\n\n"

        let timeline = generateTimeline()
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"

        for entry in timeline {
            let time = formatter.string(from: entry.timestamp)

            switch entry {
            case .screenshot(let s):
                md += "### \(time) - Screenshot\n"
                md += "- **Trigger:** \(s.trigger.displayName)\n"
                if let url = s.url {
                    md += "- **URL:** \(url)\n"
                }
                if let annotation = s.annotation {
                    md += "- **Note:** \(annotation)\n"
                }
                md += "\n"

            case .toolCall(_, let tool, let success, _, let duration):
                let status = success == true ? "✓" : (success == false ? "✗" : "?")
                md += "### \(time) - Tool: \(tool) \(status)\n"
                if let d = duration {
                    md += "- **Duration:** \(String(format: "%.2fms", d * 1000))\n"
                }
                md += "\n"

            case .error(let e):
                md += "### \(time) - Error: \(e.toolName)\n"
                md += "- **Message:** \(e.errorMessage)\n"
                if let recovery = e.recoveryAction {
                    md += "- **Recovery:** \(recovery)\n"
                }
                md += "- **Resolved:** \(e.resolved ? "Yes" : "No")\n\n"

            case .insight(let i):
                md += "### \(time) - Insight: \(i.title)\n"
                md += "- **Category:** \(i.category.displayName)\n"
                md += "- **Content:** \(i.content)\n\n"

            case .browserNavigation(let url, let title, _):
                md += "### \(time) - Navigation\n"
                if let t = title {
                    md += "- **Title:** \(t)\n"
                }
                md += "- **URL:** \(url)\n\n"

            case .fileView(let f):
                md += "### \(time) - File View\n"
                md += "- **Path:** \(f.path)\n"
                if let purpose = f.purpose {
                    md += "- **Purpose:** \(purpose)\n"
                }
                md += "\n"

            case .message, .planStep:
                break
            }
        }

        // Summary
        if let summary = session.summary {
            md += "---\n\n"
            md += "## Session Summary\n\n"
            md += summary
        }

        return md
    }

    // MARK: - Private Helpers

    private func buildSessionPath(workspacePath: String, sessionId: UUID) -> String {
        return URL(fileURLWithPath: workspacePath)
            .appendingPathComponent("sessions")
            .appendingPathComponent(sessionId.uuidString)
            .path
    }

    private func createSessionDirectories(at path: String) throws {
        let sessionURL = URL(fileURLWithPath: path)

        // Create main session directory and subdirectories
        let directories = [
            sessionURL,
            sessionURL.appendingPathComponent("screenshots"),
            sessionURL.appendingPathComponent("artifacts"),
            sessionURL.appendingPathComponent("artifacts/generated_code"),
            sessionURL.appendingPathComponent("artifacts/downloaded_files"),
            sessionURL.appendingPathComponent("artifacts/exports"),
            sessionURL.appendingPathComponent("files")
        ]

        for dir in directories {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        print("[SessionManager] Created session directories at \(path)")
    }

    private func saveSession(_ session: AgentSession) async throws {
        let sessionFile = URL(fileURLWithPath: session.workspacePath)
            .appendingPathComponent("session.json")

        let data = try encoder.encode(session)
        try data.write(to: sessionFile, options: .atomic)

        print("[SessionManager] Saved session to \(sessionFile.path)")
    }
}

// MARK: - Errors

enum SessionError: LocalizedError {
    case noActiveSession
    case sessionNotFound(UUID)
    case invalidSessionPath(String)
    case saveFailed(String)

    var errorDescription: String? {
        switch self {
        case .noActiveSession:
            return "No active session"
        case .sessionNotFound(let id):
            return "Session not found: \(id)"
        case .invalidSessionPath(let path):
            return "Invalid session path: \(path)"
        case .saveFailed(let reason):
            return "Failed to save session: \(reason)"
        }
    }
}
