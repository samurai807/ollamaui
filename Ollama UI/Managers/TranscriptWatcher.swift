//
//  TranscriptWatcher.swift
//  Ollama UI
//
//  Efficiently watches Claude Code transcript files for real-time streaming.
//  Uses kernel-level file monitoring with incremental parsing and debouncing.
//
//  Performance optimizations:
//  - DispatchSource for efficient file change detection (no polling)
//  - Incremental parsing - only reads new bytes from last position
//  - Debounced updates - batches rapid changes (300ms default)
//  - Background parsing with main thread UI updates
//

import Foundation
import Combine

/// Parsed transcript entry from JSONL
struct TranscriptEntry: Identifiable, Equatable {
    let id: UUID
    let type: EntryType
    let role: String?
    let content: String
    let toolName: String?
    let toolInput: [String: Any]?
    let timestamp: Date

    enum EntryType: String {
        case user
        case assistant
        case toolUse = "tool_use"
        case toolResult = "tool_result"
        case system
        case unknown
    }

    static func == (lhs: TranscriptEntry, rhs: TranscriptEntry) -> Bool {
        lhs.id == rhs.id
    }

    init(id: UUID = UUID(), type: EntryType, role: String? = nil, content: String, toolName: String? = nil, toolInput: [String: Any]? = nil, timestamp: Date = Date()) {
        self.id = id
        self.type = type
        self.role = role
        self.content = content
        self.toolName = toolName
        self.toolInput = toolInput
        self.timestamp = timestamp
    }
}

/// Real-time transcript watcher with efficient streaming
@MainActor
class TranscriptWatcher: ObservableObject {
    static let shared = TranscriptWatcher()

    // MARK: - Published State

    @Published private(set) var entries: [TranscriptEntry] = []
    @Published private(set) var isWatching: Bool = false
    @Published private(set) var currentTranscriptPath: String?
    @Published private(set) var lastUpdateTime: Date?

    /// Aggregated assistant content (text + tool calls) for display
    @Published private(set) var latestAssistantContent: String = ""

    /// Recent tool calls for quick access
    @Published private(set) var recentToolCalls: [TranscriptEntry] = []

    // MARK: - Configuration

    /// Debounce interval for batching rapid updates
    var debounceInterval: TimeInterval = 0.3

    /// Maximum entries to keep in memory
    var maxEntries: Int = 500

    // MARK: - Private Properties

    private var fileHandle: FileHandle?
    private var dispatchSource: DispatchSourceFileSystemObject?
    private var lastReadOffset: UInt64 = 0
    private var debounceTask: Task<Void, Never>?
    private var pendingData: Data = Data()

    // MARK: - Initialization

    private init() {}

    // Note: As a singleton, deinit is never called. Cleanup happens in stopWatching().

    // MARK: - Public API

    /// Start watching a transcript file
    func startWatching(transcriptPath: String) {
        // Stop any existing watcher
        stopWatching()

        guard FileManager.default.fileExists(atPath: transcriptPath) else {
            print("⚠️ [TranscriptWatcher] File does not exist: \(transcriptPath)")
            return
        }

        currentTranscriptPath = transcriptPath

        // Open file handle
        guard let handle = FileHandle(forReadingAtPath: transcriptPath) else {
            print("❌ [TranscriptWatcher] Failed to open file: \(transcriptPath)")
            return
        }

        fileHandle = handle

        // Read existing content first
        readExistingContent()

        // Set up file system watcher
        let fd = handle.fileDescriptor
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend],
            queue: DispatchQueue.global(qos: .userInitiated)
        )

        source.setEventHandler { [weak self] in
            self?.handleFileChange()
        }

        source.setCancelHandler { [weak self] in
            try? self?.fileHandle?.close()
            self?.fileHandle = nil
        }

        dispatchSource = source
        source.resume()

        isWatching = true
        print("👁️ [TranscriptWatcher] Started watching: \(transcriptPath)")
    }

    /// Stop watching the current file
    func stopWatching() {
        debounceTask?.cancel()
        dispatchSource?.cancel()
        dispatchSource = nil

        try? fileHandle?.close()
        fileHandle = nil

        lastReadOffset = 0
        pendingData = Data()
        isWatching = false
        currentTranscriptPath = nil

        print("⏹️ [TranscriptWatcher] Stopped watching")
    }

    /// Clear all entries
    func clearEntries() {
        entries.removeAll()
        recentToolCalls.removeAll()
        latestAssistantContent = ""
    }

    /// Force refresh from file
    func refresh() {
        guard let path = currentTranscriptPath else { return }
        lastReadOffset = 0
        entries.removeAll()
        startWatching(transcriptPath: path)
    }

    // MARK: - Private Methods

    private func readExistingContent() {
        guard let handle = fileHandle else { return }

        // Seek to beginning
        try? handle.seek(toOffset: 0)

        // Read all existing data
        if let data = try? handle.readToEnd() {
            lastReadOffset = UInt64(data.count)
            parseData(data, isInitialLoad: true)
        }
    }

    private func handleFileChange() {
        // Cancel any pending debounce
        debounceTask?.cancel()

        // Debounce rapid changes
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((self?.debounceInterval ?? 0.3) * 1_000_000_000))

            guard !Task.isCancelled else { return }

            await self?.readNewContent()
        }
    }

    private func readNewContent() async {
        guard let handle = fileHandle else { return }

        do {
            // Seek to last position
            try handle.seek(toOffset: lastReadOffset)

            // Read new data
            guard let newData = try handle.readToEnd(), !newData.isEmpty else {
                return
            }

            lastReadOffset += UInt64(newData.count)

            // Parse on background, update on main
            await MainActor.run {
                self.parseData(newData, isInitialLoad: false)
            }

        } catch {
            print("❌ [TranscriptWatcher] Read error: \(error)")
        }
    }

    private func parseData(_ data: Data, isInitialLoad: Bool) {
        // Combine with any pending incomplete line
        pendingData.append(data)

        guard let text = String(data: pendingData, encoding: .utf8) else {
            return
        }

        var lines = text.components(separatedBy: .newlines)

        // Keep last incomplete line for next batch
        if !text.hasSuffix("\n") && lines.count > 0 {
            let incomplete = lines.removeLast()
            pendingData = incomplete.data(using: .utf8) ?? Data()
        } else {
            pendingData = Data()
        }

        var newEntries: [TranscriptEntry] = []
        var newToolCalls: [TranscriptEntry] = []
        var assistantTexts: [String] = []

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            if let entry = parseLine(trimmed) {
                newEntries.append(entry)

                // Track tool calls
                if entry.type == .toolUse {
                    newToolCalls.append(entry)
                }

                // Collect assistant text
                if entry.type == .assistant && !entry.content.isEmpty {
                    assistantTexts.append(entry.content)
                }
            }
        }

        guard !newEntries.isEmpty else { return }

        // Update state
        entries.append(contentsOf: newEntries)

        // Trim if over limit
        if entries.count > maxEntries {
            entries = Array(entries.suffix(maxEntries))
        }

        // Update tool calls (keep last 20)
        recentToolCalls.append(contentsOf: newToolCalls)
        if recentToolCalls.count > 20 {
            recentToolCalls = Array(recentToolCalls.suffix(20))
        }

        // Update latest assistant content
        if !assistantTexts.isEmpty {
            latestAssistantContent = assistantTexts.joined(separator: "\n")
        }

        lastUpdateTime = Date()

        // Post notification for other components
        NotificationCenter.default.post(
            name: .transcriptUpdated,
            object: nil,
            userInfo: [
                "entries": newEntries,
                "isInitialLoad": isInitialLoad,
                "entryCount": entries.count
            ]
        )

        if !isInitialLoad {
            print("📝 [TranscriptWatcher] Parsed \(newEntries.count) new entries (total: \(entries.count))")
        }
    }

    private func parseLine(_ line: String) -> TranscriptEntry? {
        guard let data = line.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let entryType = json["type"] as? String ?? "unknown"

        // Parse based on entry type
        switch entryType {
        case "user", "assistant":
            return parseMessageEntry(json, type: entryType)
        case "tool_use":
            return parseToolUseEntry(json)
        case "tool_result":
            return parseToolResultEntry(json)
        default:
            return nil // Skip system/progress entries
        }
    }

    private func parseMessageEntry(_ json: [String: Any], type: String) -> TranscriptEntry? {
        guard let message = json["message"] as? [String: Any],
              let role = message["role"] as? String else {
            return nil
        }

        var content = ""
        var toolCalls: [(name: String, input: [String: Any])] = []

        if let textContent = message["content"] as? String {
            content = textContent
        } else if let contentArray = message["content"] as? [[String: Any]] {
            for item in contentArray {
                if let text = item["text"] as? String {
                    content += text
                } else if item["type"] as? String == "tool_use" {
                    let toolName = item["name"] as? String ?? "unknown"
                    let toolInput = item["input"] as? [String: Any] ?? [:]
                    toolCalls.append((toolName, toolInput))

                    // Format tool call for display
                    content += formatToolCall(name: toolName, input: toolInput)
                }
            }
        }

        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        return TranscriptEntry(
            type: type == "user" ? .user : .assistant,
            role: role,
            content: content
        )
    }

    private func parseToolUseEntry(_ json: [String: Any]) -> TranscriptEntry? {
        let toolName = json["name"] as? String ?? "unknown"
        let toolInput = json["input"] as? [String: Any] ?? [:]

        return TranscriptEntry(
            type: .toolUse,
            content: formatToolCall(name: toolName, input: toolInput),
            toolName: toolName,
            toolInput: toolInput
        )
    }

    private func parseToolResultEntry(_ json: [String: Any]) -> TranscriptEntry? {
        let content = json["content"] as? String ?? ""
        let toolUseId = json["tool_use_id"] as? String

        // Truncate long results
        let truncated = content.count > 500 ? String(content.prefix(500)) + "..." : content

        return TranscriptEntry(
            type: .toolResult,
            content: "Result: \(truncated)",
            toolName: toolUseId
        )
    }

    private func formatToolCall(name: String, input: [String: Any]) -> String {
        switch name {
        case "Edit":
            let file = input["file_path"] as? String ?? ""
            return "\n🔧 **Edit** `\(file.components(separatedBy: "/").last ?? file)`\n"
        case "Write":
            let file = input["file_path"] as? String ?? ""
            return "\n📝 **Write** `\(file.components(separatedBy: "/").last ?? file)`\n"
        case "Read":
            let file = input["file_path"] as? String ?? ""
            return "\n📖 **Read** `\(file.components(separatedBy: "/").last ?? file)`\n"
        case "Bash":
            let cmd = (input["command"] as? String ?? "").prefix(60)
            return "\n💻 **Bash** `\(cmd)`\n"
        case "Glob":
            let pattern = input["pattern"] as? String ?? ""
            return "\n🔍 **Glob** `\(pattern)`\n"
        case "Grep":
            let pattern = input["pattern"] as? String ?? ""
            return "\n🔎 **Grep** `\(pattern)`\n"
        case "Task":
            let desc = input["description"] as? String ?? ""
            return "\n🤖 **Task** \(desc)\n"
        default:
            return "\n🔧 **\(name)**\n"
        }
    }
}

// MARK: - Notification Extension

extension Notification.Name {
    static let transcriptUpdated = Notification.Name("transcriptUpdated")
}
