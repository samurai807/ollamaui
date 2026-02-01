//
//  NativeAppsView.swift
//  Ollama UI
//
//  Created by Claude on 1/30/26.
//

import SwiftUI
#if DEBUG
import Inject
#endif

// MARK: - TTY Selector Component

/// A dropdown selector for choosing which Terminal TTY to target for commands
struct TTYSelectorView: View {
    @ObservedObject var organizer: SessionOrganizer
    @Binding var selectedTTY: String?
    let onRefresh: () async -> Void

    @State private var isRefreshing = false

    var body: some View {
        Menu {
            // Auto (Session Default) option
            Button(action: {
                selectedTTY = nil
                organizer.selectTargetTTY(nil)
            }) {
                HStack {
                    if selectedTTY == nil {
                        Image(systemName: "checkmark")
                    }
                    Text("Auto (Session Default)")
                    if let sessionTTY = organizer.activeSession?.tty {
                        Text("- \(sessionTTY.replacingOccurrences(of: "/dev/", with: ""))")
                            .foregroundColor(.secondary)
                    }
                }
            }

            Divider()

            // Available terminal tabs
            if organizer.availableTerminalTabs.isEmpty {
                Text("No terminals found")
                    .foregroundColor(.secondary)
            } else {
                ForEach(organizer.availableTerminalTabs) { tab in
                    Button(action: {
                        selectedTTY = tab.tty
                        organizer.selectTargetTTY(tab.tty)
                    }) {
                        HStack {
                            // Selection checkmark
                            if selectedTTY == tab.tty {
                                Image(systemName: "checkmark")
                            }

                            // Validation status dot
                            validationDot(for: tab.tty)

                            // Display name
                            Text(tab.displayName)

                            // TTY identifier
                            Text(tab.shortTTY)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.secondary)

                            // Claude session indicator
                            if tab.isClaudeSession {
                                Image(systemName: "circle.fill")
                                    .font(.system(size: 6))
                                    .foregroundColor(.purple)
                            }
                        }
                    }
                }
            }

            Divider()

            // Refresh button
            Button(action: {
                Task {
                    isRefreshing = true
                    await onRefresh()
                    isRefreshing = false
                }
            }) {
                HStack {
                    Image(systemName: "arrow.clockwise")
                    Text("Refresh")
                }
            }
            .disabled(isRefreshing)
        } label: {
            menuLabel
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    @ViewBuilder
    private var menuLabel: some View {
        HStack(spacing: 4) {
            Image(systemName: "terminal.fill")
                .font(.system(size: 10))
                .foregroundColor(effectiveValidationColor)

            // Validation dot
            Circle()
                .fill(effectiveValidationColor)
                .frame(width: 6, height: 6)

            // TTY name
            Text(effectiveTTYDisplay)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(effectiveValidationColor)

            Image(systemName: "chevron.down")
                .font(.system(size: 8))
                .foregroundColor(.secondary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            Capsule()
                .fill(effectiveValidationColor.opacity(0.1))
        )
    }

    private var effectiveTTYDisplay: String {
        if let selected = selectedTTY {
            return selected.replacingOccurrences(of: "/dev/", with: "")
        }
        if let sessionTTY = organizer.activeSession?.tty {
            return sessionTTY.replacingOccurrences(of: "/dev/", with: "")
        }
        return "Auto"
    }

    private var effectiveValidationColor: Color {
        let tty = selectedTTY ?? organizer.activeSession?.tty
        guard let tty = tty else { return .secondary }

        switch organizer.ttyValidationStatus[tty] {
        case .valid:
            return .green
        case .invalid:
            return .red
        case .validating:
            return .yellow
        case .stale:
            return .orange
        case .unknown, .none:
            return .blue
        }
    }

    @ViewBuilder
    private func validationDot(for tty: String) -> some View {
        let color: Color = {
            switch organizer.ttyValidationStatus[tty] {
            case .valid:
                return .green
            case .invalid:
                return .red
            case .validating:
                return .yellow
            case .stale:
                return .orange
            case .unknown, .none:
                return .gray
            }
        }()

        Circle()
            .fill(color)
            .frame(width: 6, height: 6)
    }
}

struct NativeAppsView: View {
    #if DEBUG
    @ObserveInjection var inject
    #endif

    @StateObject private var monitor = NativeAppMonitor.shared
    @StateObject private var accessibilityManager = AccessibilityPermissionManager.shared
    @StateObject private var webhookServer = TerminalWebhookServer.shared
    @StateObject private var claudeManager = ClaudeCodeManager.shared
    @StateObject private var suggestionService = SuggestionService.shared
    @StateObject private var sessionOrganizer = SessionOrganizer.shared
    @StateObject private var transcriptWatcher = TranscriptWatcher.shared
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var apiManager: APIManager

    @State private var showingPermissionAlert = false
    @State private var selectedTerminalContent: TerminalContent?
    @State private var commandInput: String = ""
    @State private var isExecutingCommand = false
    @State private var commandOutput: String = ""
    @State private var showingCommandOutput = false
    @State private var commandError: String?
    @State private var hasAppleEventsPermission = false
    @State private var webhookServerRunning = false

    // TTY selection for command execution
    @State private var selectedTargetTTY: String?

    // Claude Code conversation (read-only viewer)
    @State private var claudeConversation: [ClaudeMessage] = []
    @State private var currentSessionId: String?
    @State private var lastResponse: String = ""  // Last assistant response for quick display

    // Persistent conversation store
    @StateObject private var conversationStore = SessionConversationStore.shared

    // Scroll control for conversation view
    @State private var scrollToBottomTrigger = UUID()

    // Auto-fill and send mode (per-workspace, with fallback for unassigned sessions)
    @AppStorage("autoFillAndSendUnassigned") private var autoFillAndSendUnassigned: Bool = false

    /// Computed auto-fill state for current session (per-workspace)
    private var autoFillAndSend: Bool {
        get {
            if let sessionId = sessionOrganizer.activeSessionId {
                return sessionOrganizer.isAutoEnabled(forSessionId: sessionId)
            }
            return autoFillAndSendUnassigned
        }
    }

    /// Binding for auto-fill toggle (writes to workspace or fallback)
    private var autoFillAndSendBinding: Binding<Bool> {
        Binding(
            get: { autoFillAndSend },
            set: { newValue in
                if let sessionId = sessionOrganizer.activeSessionId {
                    sessionOrganizer.setAutoEnabled(newValue, forSessionId: sessionId)
                } else {
                    autoFillAndSendUnassigned = newValue
                }
            }
        )
    }

    // Streaming mode - uses file watcher for real-time updates
    @AppStorage("useStreamingMode") private var useStreamingMode: Bool = true

    // Debug: track last received data
    @State private var lastReceivedTime: Date?
    @State private var lastReceivedSessionId: String?

    // Persona management
    @State private var showingPersonaManager = false

    // Copy feedback
    @State private var showCopiedFeedback = false

    // Debug preview for AI suggestions
    @State private var showSuggestionDebug = false
    @State private var suggestionDebugContext: SuggestionDebugContext?

    // Debug: Hook messages inspector
    @State private var showHookMessagesInspector = false

    // User context for AI suggestions
    @State private var showContextInput = false
    @State private var userContextInput = ""

    struct ClaudeMessage: Identifiable, Codable {
        let id: UUID
        let role: Role
        let content: String
        let timestamp: Date
        let tools: [String]?  // Tool names used (e.g., ["Bash", "Read"])

        enum Role: String, Codable {
            case user
            case assistant
        }

        init(id: UUID = UUID(), role: Role, content: String, timestamp: Date, tools: [String]? = nil) {
            self.id = id
            self.role = role
            self.content = content
            self.timestamp = timestamp
            self.tools = tools
        }
    }

    // Sidebar visibility (persisted)
    @AppStorage("showSessionSidebar") private var showSessionSidebar = true

    var body: some View {
        HSplitView {
            // Left sidebar - Session Organizer
            if showSessionSidebar {
                SessionOrganizerView(organizer: sessionOrganizer)
                    .frame(minWidth: 200, idealWidth: 250, maxWidth: 350)
            }

            // Main content
            VStack(alignment: .leading, spacing: 0) {
                // Header
                header

                // Permission banner
                if !accessibilityManager.hasPermission {
                    permissionBanner
                }

                // Content
                if accessibilityManager.hasPermission {
                    appsContent
                } else {
                    permissionEmptyState
                }
            }
            .frame(minWidth: 400)
        }
        .onAppear {
            // Request permission on first appear if not granted
            if !accessibilityManager.hasPermission {
                showingPermissionAlert = true
            }

            // Load conversation for current session on appear
            // Priority: 1) Already selected session, 2) Auto-select most recent session with messages
            var sessionToLoad: String? = sessionOrganizer.activeSessionId ?? currentSessionId

            // If no session selected, auto-select the most recent session with stored messages
            if sessionToLoad == nil {
                // Get cached sessions list (O(1) after first access)
                let allSessions = sessionOrganizer.allSessions

                // Only proceed if sessions exist
                if allSessions.isEmpty {
                    print("📂 [onAppear] No sessions available yet, skipping auto-select")
                } else {
                    print("📂 [onAppear] No session selected, checking \(allSessions.count) sessions for auto-select...")

                    // Find session with most recent activity that has messages
                    // Use a single pass to find the best candidate
                    var bestSession: (id: String, date: Date, name: String, count: Int)? = nil
                    for session in allSessions {
                        let summary = conversationStore.getSummary(for: session.sessionId)
                        if summary.messageCount > 0, let lastActivity = summary.lastActivity {
                            if bestSession == nil || lastActivity > bestSession!.date {
                                bestSession = (session.sessionId, lastActivity, session.name, summary.messageCount)
                            }
                        }
                    }

                    if let best = bestSession {
                        print("📂 [onAppear] Auto-selecting: \(best.name) (\(best.id.prefix(8))...) - \(best.count) msgs")
                        sessionOrganizer.selectSession(best.id)
                        sessionToLoad = best.id
                    } else {
                        // No sessions with messages - try selecting the most recent session anyway
                        // This handles the case where sessions exist but conversation store is still loading
                        if let mostRecent = allSessions.max(by: { $0.lastActive < $1.lastActive }) {
                            print("📂 [onAppear] No messages found, selecting most recent session: \(mostRecent.name)")
                            sessionOrganizer.selectSession(mostRecent.sessionId)
                            sessionToLoad = mostRecent.sessionId
                        }
                    }
                }
            }

            if let sessionId = sessionToLoad {
                let storedMessages = conversationStore.getConversation(for: sessionId)
                print("📂 [onAppear] Loading \(storedMessages.count) messages for session \(sessionId.prefix(8))...")
                claudeConversation = storedMessages.map { stored in
                    ClaudeMessage(
                        id: stored.id,
                        role: stored.role == .user ? .user : .assistant,
                        content: stored.content,
                        timestamp: stored.timestamp
                    )
                }
                currentSessionId = sessionId

                // Trigger scroll to bottom after loading
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    scrollToBottomTrigger = UUID()
                }
            } else {
                print("📂 [onAppear] No session available to load")
            }

            // Check Apple Events permission
            Task {
                hasAppleEventsPermission = await TerminalInspector.shared.checkAppleEventsPermission()
            }

            // Discover available terminal tabs for TTY selector
            Task {
                await refreshAvailableTTYs()
            }

            // Start webhook server
            Task {
                do {
                    try await webhookServer.startServer(port: 8080)
                    webhookServerRunning = true
                    print("🌐 Webhook server started on port 8080")
                } catch {
                    print("❌ Failed to start webhook server: \(error)")
                }
            }

            // Listen for webhook notifications
            NotificationCenter.default.addObserver(
                forName: .terminalOutputReceived,
                object: nil,
                queue: .main
            ) { notification in
                if let output = notification.userInfo?["output"] as? TerminalOutput {
                    Task { @MainActor in
                        commandOutput = output.output
                        isExecutingCommand = false
                    }
                }
            }

            // Listen for Claude Code context updates (this is the reliable way)
            NotificationCenter.default.addObserver(
                forName: .claudeCodeContextReceived,
                object: nil,
                queue: .main
            ) { notification in
                Task { @MainActor in
                    if let context = notification.userInfo?["context"] as? ClaudeCodeContext {
                        let sessionId = context.sessionId
                        let organizer = SessionOrganizer.shared

                        // Track received data for debugging
                        lastReceivedTime = Date()
                        lastReceivedSessionId = sessionId

                        print("📩 [NativeAppsView] Received context for session: \(sessionId.prefix(8))...")
                        print("   - activeSessionId: \(organizer.activeSessionId ?? "nil")")
                        print("   - isActiveSession: \(organizer.isActiveSession(sessionId))")
                        print("   - lastResponse length: \(context.lastResponse.count)")
                        print("   - messages count: \(context.messages.count)")
                        print("   - transcriptPath: \(context.transcriptPath ?? "nil")")

                        // Auto-switch to this session if it's different from current
                        if organizer.activeSessionId != sessionId {
                            print("🔄 Auto-switching to active session: \(sessionId.prefix(8))")
                            organizer.selectSession(sessionId)
                        }

                        // Start transcript watcher if streaming mode is enabled and we have a path
                        if useStreamingMode,
                           let transcriptPath = context.transcriptPath,
                           organizer.isActiveSession(sessionId) {
                            if transcriptWatcher.currentTranscriptPath != transcriptPath {
                                print("👁️ Starting transcript watcher for: \(transcriptPath.suffix(40))")
                                transcriptWatcher.startWatching(transcriptPath: transcriptPath)
                            }
                        }

                        // Fetch stored messages once for both user and assistant checks
                        let storedMessages = conversationStore.getConversation(for: sessionId)

                        // Filter out progress messages and extract actual user/assistant messages
                        // Supports both old format (nested message.role) and new format (direct role)
                        let actualMessages = context.messages.filter { msg in
                            // Skip progress messages
                            if let msgType = msg["type"] as? String, msgType == "progress" {
                                return false
                            }
                            // New format: direct role field
                            if let role = msg["role"] as? String {
                                return role == "user" || role == "assistant"
                            }
                            // Old format: nested message.role
                            if let message = msg["message"] as? [String: Any],
                               let role = message["role"] as? String {
                                return role == "user" || role == "assistant"
                            }
                            return false
                        }

                        print("   - Filtered messages: \(actualMessages.count) of \(context.messages.count)")

                        // Extract last user message from filtered messages
                        var userMessage: ClaudeMessage?
                        if let lastUserMsg = actualMessages.last(where: { msg in
                            if let message = msg["message"] as? [String: Any],
                               let role = message["role"] as? String {
                                return role == "user"
                            }
                            return false
                        }),
                           let message = lastUserMsg["message"] as? [String: Any] {
                            var userContent = ""
                            if let textContent = message["content"] as? String {
                                userContent = textContent
                            } else if let contentArray = message["content"] as? [[String: Any]] {
                                // Handle both text blocks and tool_result blocks
                                for item in contentArray {
                                    if let text = item["text"] as? String {
                                        userContent += text
                                    } else if item["type"] as? String == "tool_result",
                                              let content = item["content"] as? String {
                                        userContent = String(content.prefix(500)) // Truncate tool results
                                    }
                                }
                            }

                            print("   - Extracted user content length: \(userContent.count)")

                            // Add user message if not duplicate
                            let lastUserContent = storedMessages.last(where: { $0.role == .user })?.content
                            print("   - Last stored user content: \(lastUserContent?.prefix(50) ?? "nil")...")

                            if !userContent.isEmpty,
                               lastUserContent != userContent {
                                userMessage = ClaudeMessage(
                                    role: .user,
                                    content: userContent,
                                    timestamp: Date()
                                )
                                // Persist to store
                                conversationStore.addMessage(
                                    StoredClaudeMessage(role: .user, content: userContent, timestamp: Date()),
                                    to: sessionId
                                )
                                print("   ✅ Added user message to store")
                            } else {
                                print("   ⏭️ Skipped user message (empty or duplicate)")
                            }
                        } else {
                            print("   ⚠️ No user message found in context.messages")
                        }

                        // Add assistant response - smart duplicate/update detection
                        var assistantMessage: ClaudeMessage?
                        let lastStoredAssistant = storedMessages.last(where: { $0.role == .assistant })
                        let lastStoredContent = lastStoredAssistant?.content ?? ""

                        // Try context.lastResponse first, fallback to extracting from filtered messages
                        var newContent = context.lastResponse
                        var assistantTools: [String]? = nil

                        // Find the last assistant message to extract tools
                        let lastAssistantMsg = actualMessages.last(where: { msg in
                            // New format: direct role
                            if let role = msg["role"] as? String {
                                return role == "assistant"
                            }
                            // Old format: nested message.role
                            if let message = msg["message"] as? [String: Any],
                               let role = message["role"] as? String {
                                return role == "assistant"
                            }
                            return false
                        })

                        // Extract tools from the last assistant message (new format)
                        if let lastAssistantMsg = lastAssistantMsg {
                            if let tools = lastAssistantMsg["tools"] as? [String], !tools.isEmpty {
                                assistantTools = tools
                                print("   🔧 Extracted tools: \(tools)")
                            }
                        }

                        if newContent.isEmpty {
                            // Fallback: Extract content from filtered messages array
                            if let lastAssistantMsg = lastAssistantMsg {
                                // New format: direct content
                                if let textContent = lastAssistantMsg["content"] as? String {
                                    newContent = textContent
                                }
                                // Old format: nested message.content
                                else if let message = lastAssistantMsg["message"] as? [String: Any] {
                                    if let textContent = message["content"] as? String {
                                        newContent = textContent
                                    } else if let contentArray = message["content"] as? [[String: Any]] {
                                        newContent = contentArray.compactMap {
                                            $0["type"] as? String == "text" ? $0["text"] as? String : nil
                                        }.joined(separator: "\n")
                                    }
                                }
                                if !newContent.isEmpty {
                                    print("   ℹ️ Fallback: Extracted assistant content from messages (length: \(newContent.count))")
                                }
                            }
                        }

                        // Determine if this is new content, an update, or a duplicate
                        let similarity = Self.calculateSimilarity(newContent, lastStoredContent)
                        let isLonger = newContent.count > lastStoredContent.count + 20
                        let isNewContent = !newContent.isEmpty && similarity < 0.95
                        let isUpdate = !newContent.isEmpty && similarity >= 0.95 && isLonger

                        print("   - Last stored assistant: \(lastStoredContent.prefix(50))...")
                        print("   - New response length: \(newContent.count), stored: \(lastStoredContent.count)")
                        print("   - Similarity: \(String(format: "%.2f", similarity)), isNew: \(isNewContent), isUpdate: \(isUpdate)")

                        if isNewContent || isUpdate {
                            assistantMessage = ClaudeMessage(
                                role: .assistant,
                                content: newContent,
                                timestamp: Date(),
                                tools: assistantTools
                            )
                            // Persist to store (tools not persisted in StoredClaudeMessage for now)
                            conversationStore.addMessage(
                                StoredClaudeMessage(role: .assistant, content: newContent, timestamp: Date()),
                                to: sessionId
                            )
                            print("   ✅ \(isUpdate ? "Updated" : "Added") assistant message in store\(assistantTools != nil ? " with tools: \(assistantTools!)" : "")")
                        } else {
                            print("   ⏭️ Skipped assistant message (duplicate, similarity: \(String(format: "%.2f", similarity)))")
                        }

                        // Update visible conversation - auto-switch to active session
                        // If a different session sent data, switch to it automatically
                        let shouldUpdate = organizer.isActiveSession(sessionId) || currentSessionId == nil
                        if shouldUpdate {
                            // Auto-select this session if none selected
                            if organizer.activeSessionId == nil {
                                organizer.selectSession(sessionId)
                            }
                            currentSessionId = sessionId
                            print("   📺 Updating visible conversation (count before: \(claudeConversation.count))")

                            // Sync to visible conversation
                            if let userMsg = userMessage {
                                let lastVisibleUserContent = claudeConversation.last(where: { $0.role == .user })?.content
                                if lastVisibleUserContent != userMsg.content {
                                    claudeConversation.append(userMsg)
                                    scrollToBottomTrigger = UUID() // Trigger scroll
                                    print("   ✅ Appended user message to visible conversation")
                                } else {
                                    print("   ⏭️ Skipped user message for visible (duplicate)")
                                }
                            }
                            if let assistantMsg = assistantMessage {
                                // Check if this message already exists in visible conversation to prevent duplicates
                                let lastVisibleAssistantContent = claudeConversation.last(where: { $0.role == .assistant })?.content
                                if lastVisibleAssistantContent != assistantMsg.content {
                                    claudeConversation.append(assistantMsg)
                                    scrollToBottomTrigger = UUID() // Trigger scroll
                                    print("   ✅ Appended assistant message to visible conversation")
                                } else {
                                    print("   ⏭️ Skipped assistant message for visible (duplicate)")
                                }
                            }

                            // Update lastResponse for quick display (use context.lastResponse or newContent)
                            if !context.lastResponse.isEmpty {
                                lastResponse = context.lastResponse
                            } else if !newContent.isEmpty {
                                lastResponse = newContent
                            }

                            print("   📺 Visible conversation count after: \(claudeConversation.count)")

                            // Safety net: Sync visible conversation with store if they diverged
                            let storeCount = conversationStore.getConversation(for: sessionId).count
                            if claudeConversation.count < storeCount {
                                print("   🔄 Store has more messages (\(storeCount)) than visible (\(claudeConversation.count)), syncing...")
                                syncVisibleConversation(from: sessionId)
                            }

                            // Trigger AI suggestion analysis for active session
                            if assistantMessage != nil {
                                await suggestionService.analyzeAndSuggest(context: context)
                            }
                        } else {
                            print("   ⏭️ Session \(sessionId.prefix(8)) not active (active: \(organizer.activeSessionId?.prefix(8) ?? "nil")), skipping visible update")
                            print("   💡 Tip: Clear session filter or select this session to see messages")
                        }
                    }
                }
            }

            // Set up suggestion service with API manager
            suggestionService.setAPIManager(apiManager)
        }
        .alert("Accessibility Permission Required", isPresented: $showingPermissionAlert) {
            Button("Open System Settings") {
                accessibilityManager.openSystemSettings()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(accessibilityManager.permissionAlertMessage)
        }
        .sheet(item: $selectedTerminalContent) { content in
            TerminalContentView(content: content)
                .frame(minWidth: 600, minHeight: 400)
                .padding()
        }
        .sheet(isPresented: $showingPersonaManager) {
            PersonaManagerView(suggestionService: suggestionService)
                .frame(minWidth: 500, minHeight: 400)
        }
        .sheet(isPresented: $showSuggestionDebug) {
            if let debugContext = suggestionDebugContext {
                SuggestionDebugView(debugContext: debugContext)
            }
        }
        .sheet(isPresented: $showHookMessagesInspector) {
            HookMessagesInspectorView(webhookServer: webhookServer)
        }
        .themedBackground()
        // NOTE: Removed legacy .onChange handlers for webhookServer.latestClaudeContext
        // All message handling is now done via the NotificationCenter observer for .claudeCodeContextReceived
        // This ensures proper session filtering and prevents duplicate messages
        .onChange(of: suggestionService.isGenerating) { wasGenerating, isGenerating in
            // Debug: trace auto-send flow
            print("🔄 [Auto] isGenerating changed: \(wasGenerating) → \(isGenerating)")
            print("🔄 [Auto] autoFillAndSend = \(autoFillAndSend), sessionId = \(sessionOrganizer.activeSessionId ?? "nil")")

            // When suggestion completes and auto-fill is enabled
            if wasGenerating && !isGenerating && autoFillAndSend {
                let suggestion = suggestionService.currentSuggestion
                print("🔄 [Auto] Suggestion complete, length = \(suggestion.count)")
                if !suggestion.isEmpty {
                    commandInput = suggestion
                    print("✅ [Auto] Auto-filling suggestion and scheduling send...")
                    // Auto-send after a brief delay
                    Task {
                        try? await Task.sleep(nanoseconds: 300_000_000) // 0.3s delay
                        await MainActor.run {
                            print("🚀 [Auto] Executing command now...")
                            executeCommand()
                        }
                    }
                } else {
                    print("⚠️ [Auto] Suggestion is empty, skipping auto-send")
                }
            } else if wasGenerating && !isGenerating {
                print("⏭️ [Auto] Suggestion complete but autoFillAndSend is OFF")
            }
        }
        .onChange(of: sessionOrganizer.activeSessionId) { _, newActiveId in
            print("🔄 [NativeAppsView] Session selection changed to: \(newActiveId ?? "nil")")

            // Load conversation history for the selected session
            if let sessionId = newActiveId {
                // Load stored conversation from persistent store
                let storedMessages = conversationStore.getConversation(for: sessionId)
                print("   📂 Loaded \(storedMessages.count) messages from store for session \(sessionId.prefix(8))...")

                claudeConversation = storedMessages.map { stored in
                    ClaudeMessage(
                        id: stored.id,
                        role: stored.role == .user ? .user : .assistant,
                        content: stored.content,
                        timestamp: stored.timestamp
                    )
                }
                currentSessionId = sessionId

                print("   📺 Set claudeConversation to \(claudeConversation.count) messages")

                // Clear suggestion when switching sessions
                suggestionService.clearSuggestion()

                // Trigger scroll to bottom after loading
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    scrollToBottomTrigger = UUID()
                }
            } else {
                // "All Sessions" selected - clear current view
                print("   🗑️ Clearing conversation (All Sessions selected)")
                claudeConversation = []
                currentSessionId = nil
                lastResponse = ""
            }
        }
        #if DEBUG
        .enableInjection()
        #endif
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            // Sidebar toggle
            Button(action: {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showSessionSidebar.toggle()
                }
            }) {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 14))
                    .foregroundColor(showSessionSidebar ? .accentColor : .secondary)
            }
            .buttonStyle(.borderless)
            .help(showSessionSidebar ? "Hide sessions sidebar" : "Show sessions sidebar")

            VStack(alignment: .leading, spacing: 4) {
                Text("Native Apps")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(.blue)

                Text("Monitor macOS applications and read their content")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }

            Spacer()

            // Status indicator
            HStack(spacing: 6) {
                Circle()
                    .fill(accessibilityManager.hasPermission ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)

                Text(accessibilityManager.hasPermission ? "Monitoring" : "Permission Needed")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)

                // Debug info (temporarily to diagnose issue)
                Text("(\(accessibilityManager.hasPermission ? "✓" : "✗"))")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill((accessibilityManager.hasPermission ? Color.green : Color.orange).opacity(0.15))
            )

            // Webhook server status
            // Webhook server status with inspect button
            Button(action: { showHookMessagesInspector = true }) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(webhookServerRunning ? Color.blue : Color.gray)
                        .frame(width: 6, height: 6)

                    Text("API: \(webhookServerRunning ? "8080" : "off")")
                        .font(.system(size: 9))
                        .foregroundColor(.secondary)

                    // Badge showing message count
                    if !webhookServer.hookMessages.isEmpty {
                        Text("\(webhookServer.hookMessages.count)")
                            .font(.system(size: 8, weight: .medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.blue))
                    }
                }
            }
            .buttonStyle(.plain)
            .help("Inspect raw hook messages")

            // Actions
            HStack(spacing: 6) {
                Button(action: { Task { await monitor.refreshDetectedApps() } }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Refresh apps")

                // Re-check permission button (only show when permission is not granted)
                if !accessibilityManager.hasPermission {
                    Button(action: {
                        Task { @MainActor in
                            _ = accessibilityManager.checkPermission()
                        }
                    }) {
                        Image(systemName: "arrow.clockwise.circle")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Re-check permission")
                }

                Button(action: { monitor.clearAllApps() }) {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Clear all")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(Color.primary.opacity(0.02))
    }

    // MARK: - Permission Banner

    private var permissionBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 20))
                .foregroundColor(.orange)

            VStack(alignment: .leading, spacing: 4) {
                Text("Accessibility Permission Required")
                    .font(.system(size: 13, weight: .medium))

                Text("To monitor native applications and read their content, you need to grant Accessibility permission in System Settings.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }

            Spacer()

            Button("Grant Permission") {
                accessibilityManager.openSystemSettings()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.orange.opacity(0.1))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.orange.opacity(0.3), lineWidth: 1)
        )
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    // MARK: - Permission Empty State

    private var permissionEmptyState: some View {
        VStack(spacing: 16) {
            Spacer()

            Image(systemName: "lock.shield")
                .font(.system(size: 48))
                .foregroundColor(.secondary.opacity(0.6))

            Text("Accessibility Permission Required")
                .font(.system(size: 16, weight: .semibold))

            Text("To monitor native applications and read their content, Ollama UI needs Accessibility permission. This allows the app to detect when applications launch or quit and read their content when requested.")
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 400)

            VStack(spacing: 8) {
                Button("Open System Settings") {
                    accessibilityManager.openSystemSettings()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button("Learn More") {
                    if let url = URL(string: "x-apple.help://help.mac") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Apps Content

    private var appsContent: some View {
        Group {
            if monitor.detectedApps.isEmpty {
                noAppsEmptyState
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        // Terminal content section (if available)
                        if let terminalContent = monitor.terminalContent {
                            TerminalContentView(content: terminalContent)
                                .padding(.horizontal, 20)
                                .padding(.top, 12)
                        }

                        // Claude Code conversation section
                        claudeCodeSection

                        // Command execution section (when terminal is running)
                        if monitor.isTerminalRunning {
                            commandExecutionSection
                        }

                        // Detected apps list
                        VStack(spacing: 0) {
                            sectionHeader("Detected Apps", count: monitor.monitoredAppsCount)

                            ForEach(monitor.detectedApps) { app in
                                NativeAppRow(
                                    app: app,
                                    onInspect: {
                                        inspectApp(app)
                                    },
                                    onRemove: {
                                        monitor.removeApp(app)
                                    }
                                )
                                .padding(.horizontal, 20)
                                .onTapGesture {
                                    monitor.selectedAppId = app.id
                                }
                            }
                        }
                        .padding(.top, 12)

                        Spacer(minLength: 20)
                    }
                }
            }
        }
    }

    // MARK: - Section Header

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.secondary)
                .textCase(.uppercase)

            Spacer()

            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill(Color.accentColor.opacity(0.1))
                    )
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    // MARK: - No Apps Empty State

    private var noAppsEmptyState: some View {
        VStack(spacing: 16) {
            Spacer()

            Image(systemName: "app.dashed")
                .font(.system(size: 48))
                .foregroundColor(.secondary.opacity(0.6))

            Text("No Apps Detected")
                .font(.system(size: 16, weight: .semibold))

            Text("Launch an application to begin monitoring. Terminal.app and other compatible apps will appear here automatically.")
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 400)

            HStack(spacing: 8) {
                Button("Launch Terminal") {
                    launchTerminal()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button("Refresh") {
                    Task { await monitor.refreshDetectedApps() }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Command Execution Section

    /// Get the target session info for command execution
    private var targetSessionInfo: (name: String, tty: String?, cwd: String?, terminalId: String?, tabId: String?)? {
        guard let activeSessionId = sessionOrganizer.activeSessionId,
              let session = sessionOrganizer.findSession(bySessionId: activeSessionId) else {
            return nil
        }
        return (session.name, session.tty, session.cwd, session.terminalId, session.tabId)
    }

    /// The effective TTY to use for command execution (selected or session default)
    private var effectiveTargetTTY: String? {
        selectedTargetTTY ?? sessionOrganizer.activeSession?.tty
    }

    /// Help text describing the current TTY target
    private var effectiveTTYHelpText: String {
        if let selected = selectedTargetTTY {
            return "Commands will be sent to: \(selected)"
        }
        if let sessionTTY = sessionOrganizer.activeSession?.tty {
            return "Commands will be sent to session's TTY: \(sessionTTY)"
        }
        if let cwd = sessionOrganizer.activeSession?.cwd {
            return "Commands will be sent to terminal at: \(cwd)"
        }
        return "Commands will be sent to the currently focused Terminal window"
    }

    /// Refresh the list of available terminal tabs
    private func refreshAvailableTTYs() async {
        let tabs = await sessionOrganizer.discoverActiveTerminalTabs()

        // Validate all discovered TTYs
        for tab in tabs {
            await sessionOrganizer.validateTTY(tab.tty)
        }

        // If the currently selected TTY is no longer available, clear it
        if let selected = selectedTargetTTY {
            let stillExists = tabs.contains { $0.tty == selected }
            if !stillExists {
                await MainActor.run {
                    selectedTargetTTY = nil
                }
            }
        }
    }

    private var commandExecutionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Send Command")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.secondary)

                // Interactive TTY selector dropdown
                TTYSelectorView(
                    organizer: sessionOrganizer,
                    selectedTTY: $selectedTargetTTY,
                    onRefresh: refreshAvailableTTYs
                )
                .help(effectiveTTYHelpText)

                // Auto-fill and send toggle with persona indicator (per-workspace)
                HStack(spacing: 4) {
                    Toggle(isOn: autoFillAndSendBinding) {
                        HStack(spacing: 3) {
                            Image(systemName: autoFillAndSend ? "bolt.fill" : "bolt")
                                .font(.system(size: 8))
                            Text("Auto")
                                .font(.system(size: 10))
                        }
                    }
                    .toggleStyle(.button)
                    .controlSize(.mini)
                    .tint(autoFillAndSend ? .green : nil)
                    .help("Auto-fill AI suggestion and send to Claude Code")

                    // Show active persona when Auto is on (workspace-specific or global)
                    if autoFillAndSend {
                        let personaName: String = {
                            if let sessionId = sessionOrganizer.activeSessionId {
                                return suggestionService.getPersona(forSessionId: sessionId)?.name ?? "Default"
                            }
                            return suggestionService.selectedPersona?.name ?? "Default"
                        }()
                        Text("(\(personaName))")
                            .font(.system(size: 9))
                            .foregroundColor(.green)
                    }
                }

                // Focus Terminal button - switch to the target TTY window
                Button(action: {
                    Task {
                        await focusTargetTerminal()
                    }
                }) {
                    HStack(spacing: 3) {
                        Image(systemName: "macwindow")
                            .font(.system(size: 8))
                        Text("Focus")
                            .font(.system(size: 10))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(targetSessionInfo?.tty == nil && targetSessionInfo?.cwd == nil)
                .help("Focus Terminal window for this session")

                Spacer()

                if !monitor.isTerminalRunning {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundColor(.orange)
                        Text("Terminal not running")
                            .font(.system(size: 11))
                            .foregroundColor(.orange)
                    }
                } else if !hasAppleEventsPermission && commandError == nil {
                    HStack(spacing: 4) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 10))
                            .foregroundColor(.orange)
                        Text("Automation permission needed")
                            .font(.system(size: 11))
                            .foregroundColor(.orange)
                    }
                } else if !commandOutput.isEmpty {
                    // Show brief success message
                    Text(commandOutput)
                        .font(.system(size: 11))
                        .foregroundColor(.green)
                } else if commandError == nil {
                    Text("Commands execute in Terminal - check Terminal for output")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }

            // Terminal not running warning
            if !monitor.isTerminalRunning {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Terminal.app is not running")
                            .font(.system(size: 11, weight: .medium))
                        Text("Launch Terminal to send commands")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    Button("Launch Terminal") {
                        launchTerminal()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 12)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.orange.opacity(0.1))
                )
            }

            // Apple Events permission request
            if monitor.isTerminalRunning && !hasAppleEventsPermission && commandError == nil {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Apple Events permission required")
                            .font(.system(size: 11, weight: .medium))
                        Text("Grant permission to send commands to Terminal")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    Button("Request Permission") {
                        Task {
                            await TerminalInspector.shared.requestAppleEventsPermission()
                            hasAppleEventsPermission = await TerminalInspector.shared.checkAppleEventsPermission()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 12)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.orange.opacity(0.1))
                )
            }

            // Command input field
            HStack(spacing: 8) {
                TextField("Enter command... (⏎ to send)", text: $commandInput)
                    .textFieldStyle(.roundedBorder)
                    .disabled(isExecutingCommand || !monitor.isTerminalRunning)
                    .onSubmit {
                        if monitor.isTerminalRunning {
                            executeCommand()
                        }
                    }
                    .help("Press Return to send command to Terminal")

                Button(action: executeCommand) {
                    Image(systemName: isExecutingCommand ? "spinner.rotate" : "paperplane.fill")
                        .symbolEffect(.rotate, isActive: isExecutingCommand)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(commandInput.isEmpty || isExecutingCommand || !monitor.isTerminalRunning)
                .help(monitor.isTerminalRunning ? "Send command (⏎)" : "Launch Terminal first")
            }

            // Command feedback
            if !commandOutput.isEmpty {
                successView(commandOutput)
                    .transition(.opacity)
            }

            if let error = commandError {
                errorView(error)
                    .transition(.opacity)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.primary.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.15), lineWidth: 1)
        )
        .padding(.horizontal, 20)
    }

    // MARK: - Claude Code Section

    private var claudeCodeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack {
                Image(systemName: "terminal.fill")
                    .foregroundColor(.purple)

                Text("Claude Code")
                    .font(.system(size: 13, weight: .semibold))

                // Session selector with hierarchy
                SessionSelectorMenu(
                    organizer: sessionOrganizer,
                    currentSessionId: currentSessionId
                )

                Spacer()

                // Streaming mode toggle
                Toggle(isOn: $useStreamingMode) {
                    HStack(spacing: 3) {
                        Image(systemName: useStreamingMode ? "waveform" : "clock")
                            .font(.system(size: 9))
                        Text(useStreamingMode ? "Live" : "Hook")
                            .font(.system(size: 9))
                    }
                    .foregroundColor(useStreamingMode ? .green : .secondary)
                }
                .toggleStyle(.button)
                .controlSize(.mini)
                .help(useStreamingMode ? "Streaming mode: Real-time updates" : "Hook mode: Updates on completion")

                // Connection status indicator
                HStack(spacing: 4) {
                    Circle()
                        .fill(webhookServer.isRunning ? Color.green : Color.red)
                        .frame(width: 6, height: 6)
                    Text(webhookServer.isRunning ? "Connected" : "Disconnected")
                        .font(.system(size: 9))
                        .foregroundColor(.secondary)

                    // Show last received time
                    if let lastTime = lastReceivedTime {
                        let ago = Date().timeIntervalSince(lastTime)
                        Text("(\(Int(ago))s ago)")
                            .font(.system(size: 8))
                            .foregroundColor(ago < 10 ? .green : .secondary)
                    }
                }

                if currentSessionId != nil {
                    Button(action: {
                        if let sessionId = currentSessionId {
                            syncVisibleConversation(from: sessionId)
                        }
                    }) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10))
                    }
                    .buttonStyle(.borderless)
                    .help("Refresh conversation from store")
                }

                if !claudeConversation.isEmpty {
                    Button("Clear") {
                        // Clear both visible and persisted conversation
                        if let sessionId = currentSessionId {
                            conversationStore.clearConversation(for: sessionId)
                        }
                        claudeConversation.removeAll()
                        lastResponse = ""
                    }
                    .font(.system(size: 10))
                    .buttonStyle(.borderless)
                }
            }

            // Session Details Row - show TTY, CWD, and Session ID
            if let activeSessionId = sessionOrganizer.activeSessionId,
               let session = sessionOrganizer.findSession(bySessionId: activeSessionId) {
                HStack(spacing: 12) {
                    // Session ID
                    HStack(spacing: 4) {
                        Image(systemName: "number")
                            .font(.system(size: 9))
                            .foregroundColor(.secondary)
                        Text("Session:")
                            .font(.system(size: 9))
                            .foregroundColor(.secondary)
                        Text(session.sessionId.prefix(8))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundColor(.blue)
                            .textSelection(.enabled)
                    }
                    .help("Claude Code Session ID: \(session.sessionId)")

                    // TTY
                    if let tty = session.tty, !tty.isEmpty, tty != "not a tty" {
                        HStack(spacing: 4) {
                            Image(systemName: "terminal")
                                .font(.system(size: 9))
                                .foregroundColor(.secondary)
                            Text("TTY:")
                                .font(.system(size: 9))
                                .foregroundColor(.secondary)
                            Text(tty.replacingOccurrences(of: "/dev/", with: ""))
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundColor(.green)
                                .textSelection(.enabled)
                        }
                        .help("Terminal device: \(tty)")
                    }

                    // Terminal Window and Tab IDs
                    if let terminalId = session.terminalId, let tabId = session.tabId,
                       !terminalId.isEmpty, !tabId.isEmpty, terminalId != "0", tabId != "0" {
                        HStack(spacing: 4) {
                            Image(systemName: "macwindow")
                                .font(.system(size: 9))
                                .foregroundColor(.secondary)
                            Text("Terminal:")
                                .font(.system(size: 9))
                                .foregroundColor(.secondary)
                            Text("\(terminalId):\(tabId)")
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundColor(.purple)
                                .textSelection(.enabled)
                        }
                        .help("Terminal Window \(terminalId), Tab \(tabId)")
                    }

                    // CWD
                    if let cwd = session.cwd, !cwd.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "folder")
                                .font(.system(size: 9))
                                .foregroundColor(.secondary)
                            Text("Path:")
                                .font(.system(size: 9))
                                .foregroundColor(.secondary)
                            Text(cwd.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundColor(.orange)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                        .help("Working directory: \(cwd)")
                    }

                    Spacer()
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.secondary.opacity(0.05))
                )
            }

            // Last Response section (prominent display)
            lastResponseSection

            // Conversation thread (hook mode - reliable)
            if claudeConversation.isEmpty {
                HStack {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .foregroundColor(.secondary)
                    Text("Waiting for Claude Code conversation...")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 12)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(claudeConversation) { message in
                                claudeMessageView(message)
                                    .id(message.id)
                            }
                        }
                        .padding(.vertical, 8)
                    }
                    .frame(minHeight: 150, maxHeight: 500)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color(nsColor: .textBackgroundColor))
                    )
                    .onChange(of: claudeConversation.count) { _, _ in
                        if let lastMessage = claudeConversation.last {
                            withAnimation {
                                proxy.scrollTo(lastMessage.id, anchor: .bottom)
                            }
                        }
                    }
                    .onChange(of: scrollToBottomTrigger) { _, _ in
                        // Scroll to bottom when triggered (e.g., after session switch)
                        if let lastMessage = claudeConversation.last {
                            withAnimation {
                                proxy.scrollTo(lastMessage.id, anchor: .bottom)
                            }
                        }
                    }
                }
            }

            // AI Suggestion Section - always show when there's conversation or active session
            if !claudeConversation.isEmpty || suggestionService.isGenerating || !suggestionService.currentSuggestion.isEmpty {
                Divider()
                    .padding(.vertical, 8)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "lightbulb.fill")
                            .foregroundColor(.yellow)
                            .font(.system(size: 12))

                        Text("AI Suggestion")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.secondary)

                        // Debug button - always visible when there's conversation
                        if !claudeConversation.isEmpty {
                            Button(action: {
                                print("🐜 Debug button pressed")
                                let context = buildContextForSuggestion()
                                print("🐜 Built context with \(context.messages.count) messages")
                                suggestionDebugContext = suggestionService.buildDebugContext(from: context)
                                print("🐜 Debug context built, showing sheet")
                                showSuggestionDebug = true
                            }) {
                                Image(systemName: "ant")
                                    .font(.system(size: 10))
                            }
                            .buttonStyle(.borderless)
                            .help("Preview context sent to LLM")
                        }

                        // Context input button - add custom context for AI suggestions
                        Button(action: {
                            showContextInput.toggle()
                        }) {
                            HStack(spacing: 2) {
                                Image(systemName: userContextInput.isEmpty ? "text.bubble" : "text.bubble.fill")
                                    .font(.system(size: 10))
                                if !userContextInput.isEmpty {
                                    Circle()
                                        .fill(Color.blue)
                                        .frame(width: 6, height: 6)
                                }
                            }
                        }
                        .buttonStyle(.borderless)
                        .help(userContextInput.isEmpty ? "Add context for AI suggestion" : "Edit context (\(userContextInput.count) chars)")
                        .popover(isPresented: $showContextInput, arrowEdge: .bottom) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("Additional Context")
                                        .font(.headline)
                                    Spacer()
                                    if !userContextInput.isEmpty {
                                        Button("Clear") {
                                            userContextInput = ""
                                        }
                                        .buttonStyle(.borderless)
                                        .foregroundColor(.secondary)
                                    }
                                }

                                Text("Provide context to guide the AI suggestion (e.g., project goals, current focus, constraints)")
                                    .font(.caption)
                                    .foregroundColor(.secondary)

                                TextEditor(text: $userContextInput)
                                    .font(.system(size: 12))
                                    .frame(width: 300, height: 120)
                                    .scrollContentBackground(.hidden)
                                    .background(Color(nsColor: .textBackgroundColor))
                                    .cornerRadius(6)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(Color.secondary.opacity(0.3), lineWidth: 1)
                                    )

                                HStack {
                                    Text("\(userContextInput.count) characters")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                    Spacer()
                                    Button("Done") {
                                        showContextInput = false
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                }
                            }
                            .padding()
                            .frame(width: 340)
                        }

                        // Generate button - show when no suggestion and not generating
                        if !suggestionService.isGenerating && suggestionService.currentSuggestion.isEmpty && !claudeConversation.isEmpty {
                            Button(action: {
                                Task {
                                    await generateSuggestionFromConversation()
                                }
                            }) {
                                HStack(spacing: 4) {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 10))
                                    Text("Generate")
                                        .font(.system(size: 10))
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("Generate AI suggestion from conversation")
                        }

                        // Per-project persona picker
                        if !suggestionService.personas.isEmpty {
                            // Get current workspace's persona (or global default)
                            let currentWorkspacePersonaId: UUID? = {
                                if let sessionId = sessionOrganizer.activeSessionId,
                                   let location = sessionOrganizer.findLocation(forSessionId: sessionId) {
                                    return location.workspace.personaId
                                }
                                return nil
                            }()

                            Picker("", selection: Binding(
                                get: {
                                    // Show workspace persona if set, otherwise global default
                                    currentWorkspacePersonaId ?? suggestionService.selectedPersonaId ?? UUID()
                                },
                                set: { newId in
                                    // Set persona for current workspace (project-specific)
                                    if let sessionId = sessionOrganizer.activeSessionId,
                                       let location = sessionOrganizer.findLocation(forSessionId: sessionId) {
                                        sessionOrganizer.setWorkspacePersona(newId, forWorkspace: location.workspace.id)
                                    } else {
                                        // No active session - set global default
                                        if let persona = suggestionService.personas.first(where: { $0.id == newId }) {
                                            suggestionService.selectPersona(persona)
                                        }
                                    }
                                }
                            )) {
                                ForEach(suggestionService.personas) { persona in
                                    HStack {
                                        Text(persona.name)
                                        if currentWorkspacePersonaId == nil && persona.id == suggestionService.selectedPersonaId {
                                            Text("(default)")
                                                .foregroundColor(.secondary)
                                        }
                                    }.tag(persona.id)
                                }
                            }
                            .pickerStyle(.menu)
                            .frame(maxWidth: 140)
                            .controlSize(.small)
                            .help(currentWorkspacePersonaId != nil ? "Project persona" : "Global default persona")

                            // Edit personas button
                            Button(action: { showingPersonaManager = true }) {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.system(size: 10))
                            }
                            .buttonStyle(.borderless)
                            .help("Manage AI personas")
                        }

                        if suggestionService.isGenerating {
                            ProgressView()
                                .scaleEffect(0.6)
                                .frame(width: 12, height: 12)
                        } else if suggestionService.lastGenerationLatency > 0 {
                            // Show latency indicator
                            Text(String(format: "%.1fs", suggestionService.lastGenerationLatency))
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundColor(suggestionService.lastGenerationLatency < 2 ? .green : (suggestionService.lastGenerationLatency < 4 ? .orange : .red))
                                .help("Last suggestion took \(String(format: "%.2f", suggestionService.lastGenerationLatency)) seconds")
                        }

                        // History count indicator
                        if !suggestionService.suggestionHistory.isEmpty {
                            Text("(\(suggestionService.suggestionHistory.count))")
                                .font(.system(size: 9))
                                .foregroundColor(.secondary)
                                .help("Suggestion history: \(suggestionService.suggestionHistory.count) items")
                        }

                        Spacer()

                        if !suggestionService.currentSuggestion.isEmpty {
                            // Regenerate button
                            Button(action: {
                                Task {
                                    await suggestionService.regenerate()
                                }
                            }) {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 10))
                            }
                            .buttonStyle(.borderless)
                            .disabled(suggestionService.isGenerating)
                            .help("Regenerate suggestion")

                            // Use suggestion button - fills Send Command input (Cmd+Shift+U)
                            Button(action: {
                                commandInput = suggestionService.currentSuggestion
                            }) {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.down.doc")
                                        .font(.system(size: 10))
                                    Text("Use")
                                        .font(.system(size: 10))
                                }
                            }
                            .buttonStyle(.bordered)
                            .keyboardShortcut("u", modifiers: [.command, .shift])
                            .controlSize(.small)
                            .help("Paste suggestion to Send Command input")

                            // Copy to clipboard with feedback
                            Button(action: {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(suggestionService.currentSuggestion, forType: .string)
                                showCopiedFeedback = true
                                // Reset feedback after delay
                                Task {
                                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                                    await MainActor.run {
                                        showCopiedFeedback = false
                                    }
                                }
                            }) {
                                HStack(spacing: 2) {
                                    Image(systemName: showCopiedFeedback ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 10))
                                        .foregroundColor(showCopiedFeedback ? .green : nil)
                                    if showCopiedFeedback {
                                        Text("Copied!")
                                            .font(.system(size: 9))
                                            .foregroundColor(.green)
                                    }
                                }
                            }
                            .buttonStyle(.borderless)
                            .help("Copy suggestion")

                            // Dismiss suggestion
                            Button(action: {
                                suggestionService.clearSuggestion()
                            }) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help("Dismiss suggestion")
                        }
                    }

                    if suggestionService.isGenerating && suggestionService.currentSuggestion.isEmpty {
                        Text("Analyzing conversation...")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .italic()
                    } else if !suggestionService.currentSuggestion.isEmpty {
                        MarkdownView(markdown: suggestionService.currentSuggestion, fontSize: 11)
                            .padding(8)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Color.yellow.opacity(0.1))
                            )
                    }

                    if let error = suggestionService.lastError {
                        Text("Error: \(error)")
                            .font(.system(size: 10))
                            .foregroundColor(.red)
                    }

                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.purple.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.purple.opacity(0.2), lineWidth: 1)
        )
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    /// Last Response section - extracted to reduce view complexity
    @ViewBuilder
    private var lastResponseSection: some View {
        if !lastResponse.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: "bubble.left.fill")
                        .foregroundColor(.purple)
                        .font(.system(size: 10))
                    Text("Last Response")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("\(lastResponse.count) chars")
                        .font(.system(size: 9))
                        .foregroundColor(.secondary.opacity(0.7))
                }

                Text(String(lastResponse.prefix(300)) + (lastResponse.count > 300 ? "..." : ""))
                    .font(.system(size: 11))
                    .foregroundColor(.primary)
                    .lineLimit(4)
                    .textSelection(.enabled)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.purple.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.purple.opacity(0.2), lineWidth: 1)
            )
            .padding(.bottom, 8)
        }
    }

    private func claudeMessageView(_ message: ClaudeMessage) -> some View {
        HStack(alignment: .top, spacing: 8) {
            // Avatar
            Circle()
                .fill(message.role == .user ? Color.blue : Color.purple)
                .frame(width: 24, height: 24)
                .overlay(
                    Image(systemName: message.role == .user ? "person.fill" : "sparkles")
                        .font(.system(size: 11))
                        .foregroundColor(.white)
                )

            VStack(alignment: .leading, spacing: 4) {
                // Role label with tools badges
                HStack(spacing: 6) {
                    Text(message.role == .user ? "You" : "Claude")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.secondary)

                    // Tool badges for assistant messages
                    if message.role == .assistant, let tools = message.tools, !tools.isEmpty {
                        HStack(spacing: 3) {
                            ForEach(tools, id: \.self) { tool in
                                HStack(spacing: 2) {
                                    Image(systemName: toolIcon(for: tool))
                                        .font(.system(size: 8))
                                    Text(tool)
                                        .font(.system(size: 9))
                                }
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(toolColor(for: tool).opacity(0.15))
                                .foregroundColor(toolColor(for: tool))
                                .cornerRadius(4)
                            }
                        }
                    }
                }

                // Content - render markdown for assistant, plain text for user
                if message.role == .assistant {
                    if message.content.isEmpty, let tools = message.tools, !tools.isEmpty {
                        // Show placeholder when only tools were used (no text content)
                        Text("Used \(tools.joined(separator: ", "))")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .italic()
                    } else {
                        MarkdownView(markdown: message.content)
                    }
                } else {
                    Text(message.content)
                        .font(.system(size: 12))
                        .foregroundColor(.primary)
                        .textSelection(.enabled)
                }
            }

            Spacer()
        }
        .padding(.horizontal, 8)
    }

    /// Returns appropriate SF Symbol for a tool
    private func toolIcon(for tool: String) -> String {
        switch tool.lowercased() {
        case "bash": return "terminal"
        case "read": return "doc.text"
        case "write": return "square.and.pencil"
        case "edit": return "pencil"
        case "grep": return "magnifyingglass"
        case "glob": return "folder.badge.magnifyingglass"
        case "websearch": return "globe"
        case "webfetch": return "arrow.down.doc"
        case "task": return "checklist"
        default: return "wrench"
        }
    }

    /// Returns appropriate color for a tool
    private func toolColor(for tool: String) -> Color {
        switch tool.lowercased() {
        case "bash": return .orange
        case "read": return .blue
        case "write", "edit": return .green
        case "grep", "glob": return .purple
        case "websearch", "webfetch": return .cyan
        case "task": return .indigo
        default: return .gray
        }
    }

    /// Streaming conversation view - shows real-time transcript entries
    private var streamingConversationView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(transcriptWatcher.entries.suffix(100)) { entry in
                        streamingEntryView(entry)
                            .id(entry.id)
                    }
                }
                .padding(.vertical, 8)
            }
            .frame(minHeight: 150, maxHeight: 500)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .onChange(of: transcriptWatcher.entries.count) { _, _ in
                if let lastEntry = transcriptWatcher.entries.last {
                    withAnimation {
                        proxy.scrollTo(lastEntry.id, anchor: .bottom)
                    }
                }
            }
        }
    }

    /// View for a single streaming entry
    private func streamingEntryView(_ entry: TranscriptEntry) -> some View {
        HStack(alignment: .top, spacing: 8) {
            // Role indicator
            switch entry.type {
            case .user:
                Image(systemName: "person.fill")
                    .foregroundColor(.blue)
                    .font(.system(size: 10))
                    .frame(width: 16)
            case .assistant:
                Image(systemName: "cpu")
                    .foregroundColor(.purple)
                    .font(.system(size: 10))
                    .frame(width: 16)
            case .toolUse:
                Image(systemName: "wrench.fill")
                    .foregroundColor(.orange)
                    .font(.system(size: 10))
                    .frame(width: 16)
            case .toolResult:
                Image(systemName: "arrow.turn.down.right")
                    .foregroundColor(.gray)
                    .font(.system(size: 10))
                    .frame(width: 16)
            default:
                Image(systemName: "ellipsis")
                    .foregroundColor(.secondary)
                    .font(.system(size: 10))
                    .frame(width: 16)
            }

            // Content
            VStack(alignment: .leading, spacing: 2) {
                if entry.type == .assistant {
                    MarkdownView(markdown: entry.content, fontSize: 12)
                } else if entry.type == .toolUse {
                    MarkdownView(markdown: entry.content, fontSize: 11)
                        .opacity(0.9)
                } else if entry.type == .toolResult {
                    Text(entry.content)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(3)
                } else {
                    Text(entry.content)
                        .font(.system(size: 12))
                        .foregroundColor(.primary)
                }
            }

            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
    }

    private func successView(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundColor(.green)
                .font(.system(size: 12))

            Text(message)
                .font(.system(size: 11))
                .foregroundColor(.secondary)

            Spacer()

            Button("Dismiss") {
                commandOutput = ""
            }
            .font(.system(size: 10))
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.green.opacity(0.1))
        )
    }

    private func errorView(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)
                .font(.system(size: 12))

            Text(message)
                .font(.system(size: 11))
                .foregroundColor(.secondary)

            Spacer()

            Button("Dismiss") {
                commandError = nil
            }
            .font(.system(size: 10))
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.orange.opacity(0.1))
        )
    }

    private func formatTerminalName(terminalId: String?, tabId: String?, tty: String?, cwd: String?) -> String {
        if let win = terminalId, let tab = tabId {
            return "Terminal Window \(win), Tab \(tab)"
        }
        if let cwd = cwd {
            let folder = URL(fileURLWithPath: cwd).lastPathComponent
            return "Terminal (\(folder))"
        }
        if let tty = tty {
            return "Terminal (\(tty.replacingOccurrences(of: "/dev/", with: "")))"
        }
        return "Terminal"
    }

    // MARK: - Actions

    private func executeCommand() {
        guard !commandInput.isEmpty else {
            print("⚠️ [executeCommand] commandInput is empty, returning early")
            return
        }

        print("🎯 [executeCommand] Starting with input: \(commandInput.prefix(50))...")
        // Strip ANSI escape sequences (bracketed paste mode, etc.)
        let command = stripANSIEscapeSequences(commandInput)
        commandInput = ""
        commandOutput = ""
        commandError = nil
        isExecutingCommand = true

        Task {
            do {
                print("🔍 [executeCommand] Looking up session...")
                print("   activeSessionId: \(sessionOrganizer.activeSessionId ?? "nil")")

                // Determine the target TTY: use selected override or session default
                let targetTty = await MainActor.run { self.selectedTargetTTY }

                // Check if we have an active session - target that specific Terminal
                if let activeSessionId = sessionOrganizer.activeSessionId,
                   let session = sessionOrganizer.findSession(bySessionId: activeSessionId) {
                    print("✅ [executeCommand] Found session: \(session.name)")
                    // Use selected TTY (if set), session TTY, or cwd (fallback) to find the Terminal tab
                    let effectiveTty = targetTty ?? session.tty
                    let hasTty = effectiveTty != nil && !effectiveTty!.isEmpty
                    let hasCwd = session.cwd != nil && !session.cwd!.isEmpty
                    print("   hasTty: \(hasTty), hasCwd: \(hasCwd), selectedTTY: \(targetTty ?? "nil")")

                    if hasTty || hasCwd {
                        print("🎯 Executing command in session: \(session.name)")
                        print("   Target TTY: \(effectiveTty ?? "nil") (selected: \(targetTty ?? "nil"), session: \(session.tty ?? "nil"))")
                        print("   Terminal: \(session.terminalId ?? "?"):\(session.tabId ?? "?"), cwd: \(session.cwd ?? "nil")")

                        let _ = try await monitor.executeCommandInSession(
                            command,
                            terminalId: session.terminalId,
                            tabId: session.tabId,
                            targetTty: effectiveTty,  // Use effective TTY (selected or session default)
                            fallbackCwd: session.cwd
                        )
                        print("✅ [executeCommand] Command sent successfully to session")

                        await MainActor.run {
                            let friendlyName = formatTerminalName(
                                terminalId: session.terminalId,
                                tabId: session.tabId,
                                tty: effectiveTty,
                                cwd: session.cwd
                            )
                            withAnimation(.easeIn(duration: 0.2)) {
                                commandOutput = "Command sent to \(friendlyName)"
                            }
                            isExecutingCommand = false

                            // Auto-dismiss after 2.5 seconds
                            Task {
                                try? await Task.sleep(nanoseconds: 2_500_000_000)
                                await MainActor.run {
                                    if !commandOutput.isEmpty {
                                        withAnimation(.easeOut(duration: 0.2)) {
                                            commandOutput = ""
                                        }
                                    }
                                }
                            }
                        }
                        return
                    }
                }

                // Check if we have a selected TTY but no active session
                if let tty = targetTty {
                    print("🎯 Executing command to selected TTY (no active session): \(tty)")

                    let _ = try await monitor.executeCommandInSession(
                        command,
                        terminalId: nil,
                        tabId: nil,
                        targetTty: tty,
                        fallbackCwd: nil
                    )
                    print("✅ [executeCommand] Command sent successfully to selected TTY")

                    await MainActor.run {
                        withAnimation(.easeIn(duration: 0.2)) {
                            commandOutput = "Command sent to \(tty.replacingOccurrences(of: "/dev/", with: ""))"
                        }
                        isExecutingCommand = false

                        // Auto-dismiss after 2.5 seconds
                        Task {
                            try? await Task.sleep(nanoseconds: 2_500_000_000)
                            await MainActor.run {
                                if !commandOutput.isEmpty {
                                    withAnimation(.easeOut(duration: 0.2)) {
                                        commandOutput = ""
                                    }
                                }
                            }
                        }
                    }
                    return
                }

                // No specific session or no TTY/cwd - execute in focused Terminal (legacy behavior)
                print("⚠️ [executeCommand] No session/TTY/cwd - falling back to focused Terminal")
                let _ = try await monitor.executeCommandAndWait(command)

                await MainActor.run {
                    withAnimation(.easeIn(duration: 0.2)) {
                        commandOutput = "Command sent to Terminal"
                    }
                    isExecutingCommand = false

                    // Auto-dismiss after 2.5 seconds
                    Task {
                        try? await Task.sleep(nanoseconds: 2_500_000_000)
                        await MainActor.run {
                            if !commandOutput.isEmpty {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    commandOutput = ""
                                }
                            }
                        }
                    }
                }
            } catch {
                let errorMessage = error.localizedDescription
                print("❌ [executeCommand] Error: \(errorMessage)")
                await MainActor.run {
                    commandError = errorMessage
                    isExecutingCommand = false
                }

                // Check if error is due to terminal not found (TTY or cwd-based)
                if errorMessage.contains("targetTty is not defined") ||
                   errorMessage.contains("No Terminal tab found with TTY") ||
                   errorMessage.contains("TTY not found") ||
                   errorMessage.contains("No Terminal window found for directory") {

                    print("⚠️ Terminal not found during command execution, cleaning up orphaned sessions...")

                    // Clean up sessions where terminal is gone
                    Task {
                        let cleanedCount = await SessionOrganizer.shared.cleanupInvalidTTYs(action: .markCompleted)
                        if cleanedCount > 0 {
                            await MainActor.run {
                                commandError = "Terminal closed. Archived \(cleanedCount) session(s) (keeping last 10 messages, max 100KB)"
                            }
                        }
                    }
                }
            }
        }
    }

    private func inspectApp(_ app: NativeAppState) {
        if app.bundleIdentifier == "com.apple.Terminal" {
            Task {
                await monitor.inspectCurrentTerminal()
            }
        } else {
            // Could add more app-specific inspectors here
            // For now, just show a placeholder
        }
    }

    private func launchTerminal() {
        if let url = NSWorkspace.shared.urlForApplication(toOpen: URL(fileURLWithPath: "/Applications/Terminal.app")) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Focus the Terminal window/tab for the currently selected session
    private func focusTargetTerminal() async {
        guard let target = targetSessionInfo else {
            commandError = "No session selected"
            return
        }

        commandError = nil
        commandOutput = ""

        do {
            let result = try await TerminalInspector.shared.focusTerminalTab(
                terminalId: target.terminalId,
                tabId: target.tabId,
                tty: target.tty,
                fallbackCwd: target.cwd
            )
            commandOutput = result
        } catch {
            let errorMessage = error.localizedDescription
            commandError = "Focus failed: \(errorMessage)"

            // Check if error is due to terminal not found (TTY or cwd-based)
            if errorMessage.contains("targetTty is not defined") ||
               errorMessage.contains("No Terminal tab found with TTY") ||
               errorMessage.contains("TTY not found") ||
               errorMessage.contains("No Terminal window found for directory") {

                print("⚠️ Terminal not found, cleaning up orphaned sessions...")

                // Clean up sessions where terminal is gone
                // Use .markCompleted to archive conversation with size limits
                Task {
                    let cleanedCount = await SessionOrganizer.shared.cleanupInvalidTTYs(action: .markCompleted)
                    if cleanedCount > 0 {
                        await MainActor.run {
                            commandError = "Terminal closed. Archived \(cleanedCount) session(s) (keeping last 10 messages, max 100KB)"
                        }
                    }
                }
            }
        }
    }

    /// Generate AI suggestion from the current conversation
    private func generateSuggestionFromConversation() async {
        guard !claudeConversation.isEmpty else { return }

        // Build context from conversation
        let messages: [[String: Any]] = claudeConversation.map { msg in
            [
                "message": [
                    "role": msg.role == .user ? "user" : "assistant",
                    "content": msg.content
                ]
            ]
        }

        // Get the last response for context
        let lastResponse = claudeConversation.last(where: { $0.role == .assistant })?.content ?? ""

        let context = ClaudeCodeContext(
            sessionId: currentSessionId ?? "manual",
            cwd: targetSessionInfo?.cwd,
            tty: targetSessionInfo?.tty,
            terminalId: targetSessionInfo?.terminalId,
            tabId: targetSessionInfo?.tabId,
            transcriptPath: nil,  // Not available for manual generation
            messages: messages,
            lastResponse: lastResponse,
            toolCalls: [],
            messageCount: claudeConversation.count,
            stopReason: "manual",
            timestamp: Date(),
            userContext: userContextInput.isEmpty ? nil : userContextInput
        )

        await suggestionService.analyzeAndSuggest(context: context)
    }

    /// Build context for suggestion (used by both generate and debug)
    private func buildContextForSuggestion() -> ClaudeCodeContext {
        // Build context from conversation
        let messages: [[String: Any]] = claudeConversation.map { msg in
            [
                "message": [
                    "role": msg.role == .user ? "user" : "assistant",
                    "content": msg.content
                ]
            ]
        }

        // Get the last response for context
        let lastResponse = claudeConversation.last(where: { $0.role == .assistant })?.content ?? ""

        return ClaudeCodeContext(
            sessionId: currentSessionId ?? "manual",
            cwd: targetSessionInfo?.cwd,
            tty: targetSessionInfo?.tty,
            terminalId: targetSessionInfo?.terminalId,
            tabId: targetSessionInfo?.tabId,
            transcriptPath: nil,
            messages: messages,
            lastResponse: lastResponse,
            toolCalls: [],
            messageCount: claudeConversation.count,
            stopReason: "manual",
            timestamp: Date(),
            userContext: userContextInput.isEmpty ? nil : userContextInput
        )
    }

    /// Sync visible conversation from persistent store
    private func syncVisibleConversation(from sessionId: String) {
        let storedMessages = conversationStore.getConversation(for: sessionId)
        claudeConversation = storedMessages.map { stored in
            ClaudeMessage(
                id: stored.id,
                role: stored.role == .user ? .user : .assistant,
                content: stored.content,
                timestamp: stored.timestamp
            )
        }
        scrollToBottomTrigger = UUID()
        print("   🔄 Synced \(claudeConversation.count) messages from store")
    }

    /// Calculate similarity ratio between two strings (0.0 to 1.0)
    private static func calculateSimilarity(_ a: String, _ b: String) -> Double {
        guard !a.isEmpty && !b.isEmpty else { return a.isEmpty && b.isEmpty ? 1.0 : 0.0 }
        let shorter = min(a.count, b.count)
        let longer = max(a.count, b.count)
        // Quick check: if lengths differ significantly, they're different
        if Double(shorter) / Double(longer) < 0.7 { return 0.5 }
        // Compare prefix (first 200 chars)
        let prefixLen = min(200, shorter)
        let aPrefix = String(a.prefix(prefixLen))
        let bPrefix = String(b.prefix(prefixLen))
        let matchCount = zip(aPrefix, bPrefix).filter { $0 == $1 }.count
        return Double(matchCount) / Double(prefixLen)
    }

    /// Strips ANSI escape sequences from text (e.g., bracketed paste mode)
    /// Removes patterns like \e[200~ and \e[201~ that appear when pasting into terminals
    private func stripANSIEscapeSequences(_ text: String) -> String {
        // Pattern matches ANSI escape sequences:
        // \e[...~ or \x1b[...~ (ESC followed by [ and ending with ~)
        // Also matches ESC sequences without brackets: \e...
        let pattern = "\\x1B\\[[0-9;]*[a-zA-Z~]|\\x1B\\][^\\x07]*\\x07|\\x1B[^\\[]"

        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return text
        }

        let range = NSRange(text.startIndex..., in: text)
        let cleaned = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")

        return cleaned
    }
}

// MARK: - Persona Manager View

struct PersonaManagerView: View {
    @ObservedObject var suggestionService: SuggestionService
    @Environment(\.dismiss) private var dismiss

    @State private var editingPersona: SuggestionPersona?
    @State private var isAddingNew = false

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("AI Suggestion Personas")
                    .font(.headline)

                Spacer()

                Button("Reset to Defaults") {
                    suggestionService.resetToDefaults()
                }
                .buttonStyle(.borderless)
                .foregroundColor(.secondary)

                Button(action: { dismiss() }) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.borderless)
            }
            .padding()

            Divider()

            // Persona list
            List {
                ForEach(suggestionService.personas) { persona in
                    PersonaRowView(
                        persona: persona,
                        isSelected: persona.id == suggestionService.selectedPersonaId,
                        onSelect: {
                            suggestionService.selectPersona(persona)
                        },
                        onEdit: {
                            editingPersona = persona
                        },
                        onDelete: {
                            suggestionService.deletePersona(persona)
                        }
                    )
                }
            }
            .listStyle(.inset)

            Divider()

            // Add button
            HStack {
                Button(action: {
                    isAddingNew = true
                    editingPersona = SuggestionPersona(
                        name: "New Persona",
                        prompt: "You are an AI assistant.\n\nAnalyze the conversation and suggest the next step in 2-3 sentences.\n\nBe concise and actionable."
                    )
                }) {
                    Label("Add Persona", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)

                Spacer()

                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .sheet(item: $editingPersona) { persona in
            PersonaEditorView(
                persona: persona,
                isNew: isAddingNew,
                onSave: { updatedPersona in
                    if isAddingNew {
                        suggestionService.addPersona(updatedPersona)
                    } else {
                        suggestionService.updatePersona(updatedPersona)
                    }
                    isAddingNew = false
                },
                onCancel: {
                    isAddingNew = false
                }
            )
            .frame(minWidth: 500, minHeight: 400)
        }
    }
}

struct PersonaRowView: View {
    let persona: SuggestionPersona
    let isSelected: Bool
    let onSelect: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack {
            // Selection indicator
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .foregroundColor(isSelected ? .accentColor : .secondary)
                .onTapGesture { onSelect() }

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(persona.name)
                        .font(.system(size: 13, weight: .medium))

                    if persona.isDefault {
                        Text("Default")
                            .font(.system(size: 9))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.blue.opacity(0.2))
                            .cornerRadius(3)
                    }
                }

                Text(persona.prompt.prefix(100) + (persona.prompt.count > 100 ? "..." : ""))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }

            Spacer()

            Button(action: onEdit) {
                Image(systemName: "pencil")
                    .font(.system(size: 11))
            }
            .buttonStyle(.borderless)
            .help("Edit persona")

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 11))
                    .foregroundColor(.red)
            }
            .buttonStyle(.borderless)
            .help("Delete persona")
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
    }
}

struct PersonaEditorView: View {
    @State private var persona: SuggestionPersona
    let isNew: Bool
    let onSave: (SuggestionPersona) -> Void
    let onCancel: () -> Void

    @Environment(\.dismiss) private var dismiss

    init(persona: SuggestionPersona, isNew: Bool, onSave: @escaping (SuggestionPersona) -> Void, onCancel: @escaping () -> Void) {
        self._persona = State(initialValue: persona)
        self.isNew = isNew
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text(isNew ? "New Persona" : "Edit Persona")
                    .font(.headline)

                Spacer()

                Button(action: {
                    onCancel()
                    dismiss()
                }) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.borderless)
            }
            .padding()

            Divider()

            // Form
            Form {
                Section("Name") {
                    TextField("Persona name", text: $persona.name)
                        .textFieldStyle(.roundedBorder)
                }

                Section("System Prompt") {
                    TextEditor(text: $persona.prompt)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(minHeight: 200)
                        .border(Color.secondary.opacity(0.3), width: 1)
                }

                Section {
                    Toggle("Set as default", isOn: $persona.isDefault)
                }
            }
            .formStyle(.grouped)
            .padding()

            Divider()

            // Buttons
            HStack {
                Button("Cancel") {
                    onCancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button(isNew ? "Add" : "Save") {
                    onSave(persona)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(persona.name.isEmpty || persona.prompt.isEmpty)
            }
            .padding()
        }
    }
}

// MARK: - Session Selector Menu

struct SessionSelectorMenu: View {
    @ObservedObject var organizer: SessionOrganizer
    let currentSessionId: String?

    var body: some View {
        Menu {
            // All Sessions option
            Button(action: {
                organizer.selectSession(nil)
            }) {
                HStack {
                    if organizer.activeSessionId == nil {
                        Image(systemName: "checkmark")
                    }
                    Text("All Sessions")
                }
            }

            Divider()

            // Organized sessions by domain/workspace
            ForEach(organizer.domains) { domain in
                Menu(domain.name) {
                    ForEach(domain.workspaces) { workspace in
                        Menu(workspace.name) {
                            ForEach(workspace.sessions) { session in
                                Button(action: {
                                    organizer.selectSession(session.sessionId)
                                }) {
                                    HStack {
                                        if organizer.activeSessionId == session.sessionId {
                                            Image(systemName: "checkmark")
                                        }
                                        VStack(alignment: .leading) {
                                            Text(session.name)
                                            Text(session.sessionId.prefix(8))
                                                .font(.caption2)
                                                .foregroundColor(.secondary)
                                        }
                                    }
                                }
                            }

                            if workspace.sessions.isEmpty {
                                Text("No sessions")
                                    .foregroundColor(.secondary)
                            }
                        }
                    }

                    if domain.workspaces.isEmpty {
                        Text("No workspaces")
                            .foregroundColor(.secondary)
                    }
                }
            }

            // Unassigned sessions
            if !organizer.unassignedSessions.isEmpty {
                Divider()
                Menu("Unassigned (\(organizer.unassignedSessions.count))") {
                    ForEach(organizer.unassignedSessions) { session in
                        Button(action: {
                            organizer.selectSession(session.sessionId)
                        }) {
                            HStack {
                                if organizer.activeSessionId == session.sessionId {
                                    Image(systemName: "checkmark")
                                }
                                VStack(alignment: .leading) {
                                    Text(session.name)
                                    Text(session.sessionId.prefix(8))
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                }
            }

        } label: {
            HStack(spacing: 4) {
                // Show current session or "All"
                if let activeId = organizer.activeSessionId {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 6, height: 6)

                    if let agent = organizer.findSession(bySessionId: activeId) {
                        Text(agent.name)
                            .font(.system(size: 9))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    } else {
                        Text(String(activeId.prefix(8)))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                } else if let currentId = currentSessionId {
                    Circle()
                        .fill(Color.blue)
                        .frame(width: 6, height: 6)
                    Text("All (\(String(currentId.prefix(6)))...)")
                        .font(.system(size: 9))
                        .foregroundColor(.secondary)
                } else {
                    Circle()
                        .fill(Color.gray)
                        .frame(width: 6, height: 6)
                    Text("No session")
                        .font(.system(size: 9))
                        .foregroundColor(.secondary)
                }

                Image(systemName: "chevron.down")
                    .font(.system(size: 8))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(organizer.activeSessionId != nil ? Color.green.opacity(0.1) : Color.gray.opacity(0.1))
            )
        }
        .menuStyle(.borderlessButton)
        .help(organizer.activeSessionId != nil ? "Filtering to: \(organizer.activeSessionId!)" : "Showing all sessions")
    }
}

// MARK: - Hook Messages Inspector

/// Debug view to inspect raw hook messages received by the webhook server
struct HookMessagesInspectorView: View {
    @ObservedObject var webhookServer: TerminalWebhookServer
    @Environment(\.dismiss) private var dismiss
    @State private var selectedMessage: HookMessage?
    @State private var searchText = ""
    @State private var filterEndpoint: String?

    private var filteredMessages: [HookMessage] {
        var messages = webhookServer.hookMessages

        // Filter by endpoint
        if let endpoint = filterEndpoint {
            messages = messages.filter { $0.endpoint == endpoint }
        }

        // Filter by search text
        if !searchText.isEmpty {
            messages = messages.filter {
                $0.endpoint.localizedCaseInsensitiveContains(searchText) ||
                $0.processedSummary.localizedCaseInsensitiveContains(searchText) ||
                $0.prettyJSON.localizedCaseInsensitiveContains(searchText)
            }
        }

        return messages
    }

    private var uniqueEndpoints: [String] {
        Array(Set(webhookServer.hookMessages.map { $0.endpoint })).sorted()
    }

    private var totalSizeBytes: Int {
        webhookServer.hookMessages.reduce(0) { $0 + $1.dataSizeBytes }
    }

    private var totalSizeFormatted: String {
        ByteCountFormatter.string(fromByteCount: Int64(totalSizeBytes), countStyle: .file)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hook Messages Inspector")
                        .font(.headline)
                    Text("\(webhookServer.hookMessages.count) messages received • \(totalSizeFormatted)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Spacer()

                // Filter menu
                Menu {
                    Button("All Endpoints") {
                        filterEndpoint = nil
                    }
                    Divider()
                    ForEach(uniqueEndpoints, id: \.self) { endpoint in
                        Button(endpoint) {
                            filterEndpoint = endpoint
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                        Text(filterEndpoint ?? "All")
                            .font(.caption)
                    }
                }
                .menuStyle(.borderlessButton)

                Button("Clear All") {
                    webhookServer.clearHookMessages()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding()
            .background(Color.primary.opacity(0.03))

            // Search bar
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                TextField("Search messages...", text: $searchText)
                    .textFieldStyle(.plain)
                if !searchText.isEmpty {
                    Button(action: { searchText = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
            .background(Color.primary.opacity(0.05))
            .cornerRadius(8)
            .padding(.horizontal)
            .padding(.vertical, 8)

            Divider()

            // Content
            HSplitView {
                // Messages list
                List(selection: $selectedMessage) {
                    ForEach(filteredMessages) { message in
                        HookMessageRow(message: message)
                            .tag(message)
                    }
                }
                .listStyle(.inset)
                .frame(minWidth: 300)

                // Detail view
                if let message = selectedMessage {
                    HookMessageDetailView(message: message)
                        .frame(minWidth: 400)
                } else {
                    VStack {
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.system(size: 40))
                            .foregroundColor(.secondary)
                        Text("Select a message to inspect")
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(minWidth: 900, minHeight: 600)
    }
}

/// Row view for a hook message in the list
struct HookMessageRow: View {
    let message: HookMessage

    private var endpointColor: Color {
        switch message.endpoint {
        case "/api/claude/stop": return .orange
        case "/api/claude/context": return .blue
        case "/api/claude/session-start": return .green
        case "/api/claude/session-end": return .red
        case "/api/claude/tool": return .purple
        default: return .gray
        }
    }

    private var endpointIcon: String {
        switch message.endpoint {
        case "/api/claude/stop": return "stop.circle"
        case "/api/claude/context": return "bubble.left.and.bubble.right"
        case "/api/claude/session-start": return "play.circle"
        case "/api/claude/session-end": return "xmark.circle"
        case "/api/claude/tool": return "wrench.and.screwdriver"
        default: return "questionmark.circle"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: endpointIcon)
                .foregroundColor(endpointColor)
                .font(.system(size: 14))
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(message.endpoint.replacingOccurrences(of: "/api/claude/", with: ""))
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundColor(endpointColor)

                    Spacer()

                    Text(message.formattedSize)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.orange)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.orange.opacity(0.1))
                        .cornerRadius(3)

                    Text(message.timestamp, style: .time)
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }

                Text(message.processedSummary)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Detail view showing full JSON of a hook message
struct HookMessageDetailView: View {
    let message: HookMessage
    @State private var showCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(message.endpoint)
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))

                    HStack(spacing: 8) {
                        Text(message.timestamp.formatted(date: .abbreviated, time: .standard))
                            .font(.caption)
                            .foregroundColor(.secondary)

                        Text("•")
                            .foregroundColor(.secondary)

                        Text(message.formattedSize)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(.orange)
                    }
                }

                Spacer()

                // Copy button
                Button(action: {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(message.prettyJSON, forType: .string)
                    showCopied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        showCopied = false
                    }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: showCopied ? "checkmark" : "doc.on.doc")
                        Text(showCopied ? "Copied!" : "Copy JSON")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding()
            .background(Color.primary.opacity(0.03))

            Divider()

            // Processed summary
            VStack(alignment: .leading, spacing: 4) {
                Text("Processed Summary")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text(message.processedSummary)
                    .font(.system(size: 12))
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05))
                    .cornerRadius(6)
            }
            .padding()

            Divider()

            // Raw JSON
            VStack(alignment: .leading, spacing: 4) {
                Text("Raw Data (JSON)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.horizontal)
                    .padding(.top, 8)

                ScrollView {
                    Text(message.prettyJSON)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
                .background(Color.primary.opacity(0.03))
            }
        }
    }
}

// MARK: - Preview

#Preview {
    NativeAppsView()
        .environmentObject(APIManager())
        .environmentObject(ThemeManager())
        .frame(width: 1200, height: 800)
}
