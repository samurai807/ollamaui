//
//  SessionConversationStore.swift
//  Ollama UI
//
//  Persists Claude Code conversation history per session.
//  Uses file-based JSON storage in Application Support directory.
//

import Foundation

/// Message model for Claude Code conversations (must match NativeAppsView.ClaudeMessage)
struct StoredClaudeMessage: Identifiable, Codable {
    let id: UUID
    let role: Role
    let content: String
    let timestamp: Date

    enum Role: String, Codable {
        case user
        case assistant
    }

    init(id: UUID = UUID(), role: Role, content: String, timestamp: Date) {
        self.id = id
        self.role = role
        self.content = content
        self.timestamp = timestamp
    }
}

@MainActor
class SessionConversationStore: ObservableObject {
    static let shared = SessionConversationStore()

    // In-memory cache
    @Published private(set) var conversations: [String: [StoredClaudeMessage]] = [:]

    // Configuration
    private let maxMessagesPerSession = 100  // Keep last N messages per session
    private let cleanupAgeDays = 30          // Auto-delete conversations older than N days

    // File storage
    private let storageDirectory: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    // Debouncing for saves
    private var pendingSaves: Set<String> = []
    private var saveTask: Task<Void, Never>?

    private init() {
        // Create storage directory in Application Support
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        storageDirectory = appSupport.appendingPathComponent("OllamaUI/SessionConversations", isDirectory: true)

        // Create directory if needed
        try? FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)

        // Configure encoder/decoder
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .prettyPrinted
        decoder.dateDecodingStrategy = .iso8601

        // Load all existing conversations
        loadAllConversations()

        // Auto-cleanup old conversations on startup
        cleanupOldConversations(olderThan: cleanupAgeDays)
    }

    // MARK: - Public API

    /// Get conversation for a session (loads from disk if not cached)
    func getConversation(for sessionId: String) -> [StoredClaudeMessage] {
        if let cached = conversations[sessionId] {
            return cached
        }

        // Try loading from disk
        if let loaded = loadConversation(sessionId: sessionId) {
            conversations[sessionId] = loaded
            return loaded
        }

        return []
    }

    /// Add a message to a session's conversation
    func addMessage(_ message: StoredClaudeMessage, to sessionId: String) {
        if conversations[sessionId] == nil {
            conversations[sessionId] = []
        }

        // Check for duplicate (same content as last message)
        if let lastMessage = conversations[sessionId]?.last,
           lastMessage.content == message.content,
           lastMessage.role == message.role {
            return // Skip duplicate
        }

        conversations[sessionId]?.append(message)

        // Enforce message limit - keep only last N messages
        if let count = conversations[sessionId]?.count, count > maxMessagesPerSession {
            conversations[sessionId] = Array(conversations[sessionId]!.suffix(maxMessagesPerSession))
        }

        // Debounced save - collect saves and batch after 500ms
        scheduleDebouncedSave(for: sessionId)
    }

    /// Schedule a debounced save (batches rapid writes)
    private func scheduleDebouncedSave(for sessionId: String) {
        pendingSaves.insert(sessionId)

        // Cancel existing save task
        saveTask?.cancel()

        // Schedule new save after 500ms
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 500_000_000) // 500ms

            guard !Task.isCancelled else { return }

            // Save all pending sessions
            let sessionsToSave = pendingSaves
            pendingSaves.removeAll()

            for id in sessionsToSave {
                saveConversation(sessionId: id)
            }
        }
    }

    /// Force immediate save (e.g., before app termination)
    func flushPendingSaves() {
        saveTask?.cancel()
        for sessionId in pendingSaves {
            saveConversation(sessionId: sessionId)
        }
        pendingSaves.removeAll()
    }

    /// Clear conversation for a session
    func clearConversation(for sessionId: String) {
        conversations[sessionId] = []
        saveConversation(sessionId: sessionId)
    }

    /// Delete all data for a session
    func deleteSession(_ sessionId: String) {
        conversations.removeValue(forKey: sessionId)
        let fileURL = storageDirectory.appendingPathComponent("\(sessionId).json")
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Get all session IDs with stored conversations
    func getAllSessionIds() -> [String] {
        return Array(conversations.keys)
    }

    /// Get message count for a session
    func messageCount(for sessionId: String) -> Int {
        return conversations[sessionId]?.count ?? 0
    }

    /// Get last message for a session (for preview)
    func lastMessage(for sessionId: String) -> StoredClaudeMessage? {
        return conversations[sessionId]?.last
    }

    /// Get conversation summary for display
    func getSummary(for sessionId: String) -> (messageCount: Int, lastActivity: Date?, preview: String?) {
        guard let messages = conversations[sessionId], !messages.isEmpty else {
            return (0, nil, nil)
        }

        let lastMsg = messages.last
        let preview = lastMsg?.content.prefix(80).replacingOccurrences(of: "\n", with: " ")

        return (
            messageCount: messages.count,
            lastActivity: lastMsg?.timestamp,
            preview: preview.map { String($0) }
        )
    }

    // MARK: - Persistence

    private func fileURL(for sessionId: String) -> URL {
        // Sanitize session ID for filename
        let sanitized = sessionId.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        return storageDirectory.appendingPathComponent("\(sanitized).json")
    }

    private func saveConversation(sessionId: String) {
        guard let messages = conversations[sessionId] else { return }

        let url = fileURL(for: sessionId)
        do {
            let data = try encoder.encode(messages)
            try data.write(to: url, options: .atomic)
        } catch {
            print("❌ Failed to save conversation for \(sessionId): \(error)")
        }
    }

    private func loadConversation(sessionId: String) -> [StoredClaudeMessage]? {
        let url = fileURL(for: sessionId)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }

        do {
            let data = try Data(contentsOf: url)
            return try decoder.decode([StoredClaudeMessage].self, from: data)
        } catch {
            print("❌ Failed to load conversation for \(sessionId): \(error)")
            return nil
        }
    }

    private func loadAllConversations() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: storageDirectory, includingPropertiesForKeys: nil) else {
            return
        }

        for fileURL in files where fileURL.pathExtension == "json" {
            let sessionId = fileURL.deletingPathExtension().lastPathComponent
            if let messages = loadConversation(sessionId: sessionId) {
                conversations[sessionId] = messages
            }
        }

        print("📂 Loaded \(conversations.count) session conversations from disk")
    }

    // MARK: - Cleanup

    /// Remove conversations older than specified days
    func cleanupOldConversations(olderThan days: Int = 30) {
        let cutoffDate = Calendar.current.date(byAdding: .day, value: -days, to: Date())!

        for (sessionId, messages) in conversations {
            if let lastMessage = messages.last, lastMessage.timestamp < cutoffDate {
                deleteSession(sessionId)
                print("🗑️ Cleaned up old conversation: \(sessionId)")
            }
        }
    }
}
