//
//  OptimizedChatView.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 12/27/24.
//

import SwiftUI
import Combine

// Optimized chat view with virtual scrolling and performance improvements
struct OptimizedChatView: View {
    let chatId: UUID
    @ObservedObject var chatManager: ChatManager
    @ObservedObject var modelManager: ModelManager
    @ObservedObject var visionAnalyzer: VisionAnalyzer
    var projectManager: ProjectManager?
    @ObservedObject var agentManager: AgentManager
    @ObservedObject var apiManager: APIManager

    // Persistent split ratio (0.5 = 50% chat, 50% workspace)
    @AppStorage("agentWorkspaceSplitRatio") private var splitRatio: Double = 0.5

    var chat: Chat {
        chatManager.getChat(by: chatId) ?? Chat(title: "Unknown", model: "", systemPrompt: "")
    }

    var currentProject: Project? {
        guard let projectId = chat.projectId else { return nil }
        return projectManager?.project(for: projectId)
    }

    private var activeLocalModel: OllamaModel? {
        guard !chat.model.isEmpty else { return modelManager.selectedModel }
        return modelManager.models.first { $0.name == chat.model }
    }

    private var fastModelSuggestions: [OllamaModel] {
        modelManager.models
            .filter { $0.performanceTier == .quick && $0.name != chat.model }
            .sorted { $0.size < $1.size }
    }

    @StateObject private var scrollManager = ChatScrollManager()
    @StateObject private var performanceMonitor = PerformanceMonitor()
    @EnvironmentObject private var themeManager: ThemeManager
    @State private var messageText = ""
    @State private var messageImages: [Data] = []
    @State private var showingSettings = false
    @State private var showingThreadView = false
    @State private var visibleRange: Range<Int> = 0..<20
    @FocusState private var isComposerFocused: Bool
    @State private var dismissedAdvisorModels: Set<String> = []

    private var premiumAdvisorModel: OllamaModel? {
        guard let model = activeLocalModel,
              model.performanceTier == .premium,
              !dismissedAdvisorModels.contains(model.name) else { return nil }
        return model
    }

    // Streaming message with throttled updates for smooth 60fps rendering
    @State private var debouncedStreamingMessage = ""
    @State private var lastStreamingUpdate: Date = .distantPast

    var body: some View {
        Group {
            if agentManager.isAgentModeActive {
                // Split-pane layout for agent mode (Manus-style)
                ResizableSplitView(
                    ratio: $splitRatio,
                    minLeftRatio: 0.25,
                    maxLeftRatio: 0.6,
                    leftContent: {
                        // Left pane: Chat conversation
                        chatContentView
                    },
                    rightContent: {
                        // Right pane: Workspace viewer with tabs
                        WorkspaceFileViewer(
                            agentManager: agentManager,
                            chatManager: chatManager,
                            selectedFilePath: $agentManager.selectedFilePath
                        )
                    }
                )
            } else {
                // Standard chat view
                chatContentView
            }
        }
        .sheet(isPresented: $showingSettings) {
            ChatSettingsView(chat: chat, chatManager: chatManager, modelManager: modelManager, apiManager: apiManager)
        }
        .sheet(isPresented: $showingThreadView) {
            MessageThreadView(chat: chat, chatManager: chatManager)
                .frame(minWidth: 800, minHeight: 600)
        }
        .alert("Agent Mode Error", isPresented: .init(
            get: { agentManager.errorMessage != nil },
            set: { if !$0 { agentManager.errorMessage = nil } }
        )) {
            Button("OK") {
                agentManager.errorMessage = nil
            }
        } message: {
            Text(agentManager.errorMessage ?? "Unknown error")
        }
        .onAppear {
            isComposerFocused = true
            performanceMonitor.startMonitoring()
            // Clear message state when chat appears
            messageText = ""
            messageImages = []
            Task {
                await chatManager.ensureFullHistoryLoaded(for: chatId)
            }
        }
        .onChange(of: chatId) { oldValue, newValue in
            // Clear message state when switching chats
            messageText = ""
            messageImages = []
            // Reset streaming state
            debouncedStreamingMessage = ""
            lastStreamingUpdate = .distantPast
            dismissedAdvisorModels.removeAll()
            // Focus the composer for the new chat
            isComposerFocused = true
            // Deactivate agent mode when switching chats
            Task {
                await MainActor.run {
                    MessageDisplayCache.shared.clear()
                }
                await chatManager.ensureFullHistoryLoaded(for: newValue)
                await chatManager.deactivateAgentMode()
            }
        }
        .onDisappear {
            performanceMonitor.stopMonitoring()
        }
        .themedBackground()
        .onReceive(NotificationCenter.default.publisher(for: .focusChatInput)) { _ in
            isComposerFocused = true
        }
    }

    // MARK: - Chat Content View

    private var messageGroupSnapshot: MessageGroupSnapshot {
        MessageGroupCache.shared.snapshot(for: chat)
    }

    private var chatContentView: some View {
        let snapshot = messageGroupSnapshot
        return VStack(spacing: 0) {
            ChatHeaderView(
                chat: chat,
                project: currentProject,
                chatManager: chatManager,
                agentManager: agentManager,
                modelManager: modelManager,
                apiManager: apiManager,
                showingSettings: $showingSettings,
                showingThreadView: $showingThreadView,
                onModelChange: handleModelChange
            )

            if let advisorModel = premiumAdvisorModel {
                ModelSpeedAdvisorView(
                    model: advisorModel,
                    fasterModels: fastModelSuggestions,
                    onModelSelected: { selection in
                        handleModelChange(selection.name)
                    },
                    onDismiss: {
                        dismissedAdvisorModels.insert(advisorModel.name)
                    }
                )
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }

            Divider()

            // Error banner with animation
            if let error = chatManager.errorMessage {
                ErrorBanner(message: error) {
                    chatManager.errorMessage = nil
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .themedAnimation(error)
            }

            // Task summaries render inline with the assistant thread; no separate list needed.

            // Optimized message list with lazy loading
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    ScrollView {
                        GeometryReader { scrollGeometry in
                            Color.clear
                                .preference(
                                    key: ScrollOffsetPreferenceKey.self,
                                    value: -scrollGeometry.frame(in: .named("chatScroll")).origin.y
                                )
                        }
                        .frame(height: 0)

                        LazyVStack(spacing: 24) {
                            // Group consecutive messages by role for consolidated rendering
                            ForEach(snapshot.groups) { group in
                                if group.role == .user {
                                    // User messages rendered individually
                                    ForEach(group.messages) { message in
                                        if let index = snapshot.indexMap[message.id],
                                           shouldRenderMessage(at: index) {
                                            MessageView(
                                                message: message,
                                                isEditing: false,
                                                editingText: .constant(""),
                                                onEdit: {},
                                                onRegenerate: { regenerate(message) },
                                                onCopy: { copyMessage(message) },
                                                onBranch: { branchFromMessage(message) },
                                                onFileSelect: nil
                                            )
                                            .id(message.id)
                                        } else {
                                            Color.clear
                                                .frame(height: 1)
                                                .id(message.id)
                                        }
                                    }
                                } else {
                                    // Assistant messages consolidated into one view
                                    if shouldRenderGroup(group, indexMap: snapshot.indexMap) {
                                        GroupedMessageView(
                                            group: group,
                                            onFileSelect: agentManager.isAgentModeActive ? { path in
                                                // Resolve the path to its actual location (may be in session folder)
                                                let resolvedPath = agentManager.resolveFilePath(path)
                                                agentManager.selectedFilePath = resolvedPath
                                            } : nil,
                                            onFileOpen: agentManager.isAgentModeActive ? { path in
                                                // Resolve the path before opening in Finder
                                                let resolvedPath = agentManager.resolveFilePath(path)
                                                openFileInFinder(resolvedPath)
                                            } : nil
                                        )
                                        .id(group.id)
                                    } else {
                                        Color.clear
                                            .frame(height: 1)
                                            .id(group.id)
                                    }
                                }
                            }

                            // Streaming message placeholder
                            if chatManager.isLoading {
                                StreamingMessageView(content: debouncedStreamingMessage)
                                    .id("streaming")
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 16)
                        .background(
                            GeometryReader { contentGeometry in
                                Color.clear
                                    .preference(
                                        key: ScrollContentHeightPreferenceKey.self,
                                        value: contentGeometry.size.height
                                    )
                            }
                        )
                    }
                    .background(
                        GeometryReader { innerGeometry in
                            Color.clear
                                .onAppear {
                                    scrollManager.scrollViewHeight = innerGeometry.size.height
                                }
                                .onChange(of: innerGeometry.size.height) { _, newHeight in
                                    scrollManager.scrollViewHeight = newHeight
                                }
                        }
                    )
                    .onChange(of: chat.messages.count) { _, _ in
                        withAnimation(.easeInOut(duration: 0.3)) {
                            scrollToBottom(proxy: proxy)
                        }
                        updateVisibleRangeForScroll(offset: scrollManager.scrollOffset)
                    }
                    .onChange(of: chatManager.isLoading) { _, newValue in
                        // Only clear if loading started (not when it ended)
                        // When loading ends, keep the last streamed content visible
                        if newValue {
                            debouncedStreamingMessage = ""
                            lastStreamingUpdate = .distantPast
                        }
                    }
                    .onChange(of: chatManager.currentStreamingMessage) { _, newValue in
                        // Throttle streaming updates for smooth 60fps rendering
                        // Update immediately if enough time has passed since last update
                        let now = Date()
                        let throttleInterval: TimeInterval = 0.016 // ~60fps

                        if now.timeIntervalSince(lastStreamingUpdate) >= throttleInterval {
                            debouncedStreamingMessage = newValue
                            lastStreamingUpdate = now
                        }
                    }
                    .onAppear {
                        scrollToBottom(proxy: proxy, force: true)
                    }
                }
            }
            .coordinateSpace(name: "chatScroll")
            .onPreferenceChange(ScrollOffsetPreferenceKey.self) { value in
                scrollManager.scrollOffset = value
                updateVisibleRangeForScroll(offset: value)
            }
            .onPreferenceChange(ScrollContentHeightPreferenceKey.self) { value in
                scrollManager.contentHeight = value
                updateVisibleRangeForScroll(offset: scrollManager.scrollOffset)
            }
            
            Divider()
            
            // Show vision status if images are attached
            if !messageImages.isEmpty {
                VisionStatusView(visionAnalyzer: visionAnalyzer, hasAttachments: true)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
            }
            
            ComposerView(
                text: $messageText,
                isLoading: chatManager.isLoading,
                onSend: sendMessage,
                onStop: chatManager.stopGeneration,
                onRegenerate: regenerateLastMessage,
                onAttachmentAdd: { attachment in
                    // Handle attachment addition - convert to Data for storage
                    if let data = try? Data(contentsOf: URL(fileURLWithPath: attachment.localPath)) {
                        messageImages.append(data)
                        print("Image attachment added: \(attachment.fileName)")
                    }
                },
                onVoiceComplete: handleVoiceComplete
            )
            .focused($isComposerFocused)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    // Virtual scrolling logic
    private func shouldRenderMessage(at index: Int) -> Bool {
        // Always render first and last 5 messages for quick access
        if index < 5 || index >= chat.messages.count - 5 {
            return true
        }
        
        // For large conversations, only render messages in visible range
        if chat.messages.count > 100 {
            return visibleRange.contains(index)
        }
        
        return true
    }
    
    private func shouldRenderGroup(_ group: MessageGroup, indexMap: [UUID: Int]) -> Bool {
        guard let firstId = group.messages.first?.id,
              let firstIndex = indexMap[firstId] else {
            return true
        }
        if shouldRenderMessage(at: firstIndex) {
            return true
        }
        // If any message in the group is within the buffer, render the group.
        for message in group.messages {
            if let index = indexMap[message.id], shouldRenderMessage(at: index) {
                return true
            }
        }
        return false
    }
    
    private func updateVisibleRangeForScroll(offset: CGFloat) {
        let totalMessages = chat.messages.count
        guard totalMessages > 100 else {
            visibleRange = 0..<totalMessages
            return
        }
        
        let maxOffset = max(1, scrollManager.contentHeight - scrollManager.scrollViewHeight)
        let clampedOffset = max(0, min(offset, maxOffset))
        let progress = clampedOffset / maxOffset
        let centerIndex = Int(progress * CGFloat(max(totalMessages - 1, 0)))
        updateVisibleRange(index: centerIndex)
    }
    
    private func updateVisibleRange(index: Int) {
        let totalCount = chat.messages.count
        guard totalCount > 0 else {
            visibleRange = 0..<0
            return
        }
        
        let buffer = 10
        let newStart = max(0, index - buffer)
        let newEnd = min(totalCount, index + buffer + 1)
        
        if visibleRange.lowerBound != newStart || visibleRange.upperBound != newEnd {
            visibleRange = newStart..<newEnd
        }
    }
    
    private func scrollToBottom(proxy: ScrollViewProxy, force: Bool = false) {
        let shouldScroll = force || scrollManager.isNearBottom
        guard shouldScroll else { return }

        if chatManager.isLoading {
            proxy.scrollTo("streaming", anchor: .bottom)
        } else if let lastMessage = chat.messages.last {
            proxy.scrollTo(lastMessage.id, anchor: .bottom)
        }
    }

    private func handleModelChange(_ newModel: String) {
        guard !newModel.isEmpty else { return }

        var updatedChat = chat
        updatedChat.model = newModel
        chatManager.updateChat(updatedChat)

        if let selected = modelManager.models.first(where: { $0.name == newModel }) {
            modelManager.selectModel(selected)
        }

        let isLocalModel = modelManager.models.contains { $0.name == newModel }
        if isLocalModel {
            if apiManager.configuration.provider != .ollama {
                apiManager.configuration.provider = .ollama
            }
        } else {
            if let provider = APIProvider.provider(forModelName: newModel) {
                apiManager.configuration.provider = provider
            }
        }

        apiManager.configuration.selectedModel = newModel
        apiManager.saveConfiguration()
    }
    
    private func sendMessage() {
        guard !messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        
        // Always use the current chat from chatManager to ensure we have the latest state
        guard let currentChat = chatManager.getChat(by: chatId) else { 
            print("Error: Could not find chat with ID: \(chatId)")
            return 
        }
        
        var updatedChat = currentChat
        if currentChat.model.isEmpty {
            if let selectedModel = modelManager.selectedModel {
                updatedChat.model = selectedModel.name
                chatManager.updateChat(updatedChat)
            }
        }
        
        let content = messageText
        let images = messageImages
        messageText = ""
        messageImages = []
        
        Task {
            await chatManager.sendMessage(to: updatedChat, content: content, images: images.isEmpty ? nil : images)
        }
    }

    /// Handle voice transcript completion - processes through AgentManager for browser context injection
    /// - Parameters:
    ///   - transcript: The voice transcription text
    ///   - shouldAutoSend: If true, send immediately. If false, put processed content in composer for user review.
    private func handleVoiceComplete(_ transcript: String, shouldAutoSend: Bool) {
        guard !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        guard let currentChat = chatManager.getChat(by: chatId) else {
            print("Error: Could not find chat with ID: \(chatId)")
            return
        }

        var updatedChat = currentChat
        if currentChat.model.isEmpty {
            if let selectedModel = modelManager.selectedModel {
                updatedChat.model = selectedModel.name
                chatManager.updateChat(updatedChat)
            }
        }

        Task {
            print("[Voice] Processing: '\(transcript)', agentMode: \(agentManager.isAgentModeActive), autoSend: \(shouldAutoSend)")

            // If agent mode is active, process voice through VoiceBrowserController
            // This injects browser context (annotated screenshot + element list) when browser intent is detected
            if agentManager.isAgentModeActive {
                do {
                    let (content, images) = try await agentManager.processVoiceInput(transcript: transcript)
                    print("[Voice] Processed content length: \(content.count), images: \(images?.count ?? 0)")

                    if shouldAutoSend {
                        // Push-to-talk: send immediately
                        await chatManager.sendMessage(to: updatedChat, content: content, images: images)
                    } else {
                        // Regular voice: put processed content in composer for user to review
                        // Store images for when user sends
                        messageText = content
                        if let images = images {
                            messageImages = images
                            print("[Voice] Stored \(images.count) images in composer")
                        }
                        // Small delay to ensure the text binding updates before releasing the lock
                        try? await Task.sleep(nanoseconds: 100_000_000)  // 0.1 seconds
                    }
                } catch {
                    print("[Voice] ERROR: \(error.localizedDescription)")
                    // Fall back to original transcript
                    if shouldAutoSend {
                        await chatManager.sendMessage(to: updatedChat, content: transcript, images: nil)
                    } else {
                        messageText = transcript
                    }
                }
            } else {
                // Regular chat mode - no browser context needed
                print("[Voice] Agent mode not active, using plain transcript")
                if shouldAutoSend {
                    await chatManager.sendMessage(to: updatedChat, content: transcript, images: nil)
                } else {
                    messageText = transcript
                }
            }
        }
    }

    private func regenerateLastMessage() {
        Task {
            await chatManager.regenerateLastMessage(for: chat)
        }
    }
    
    private func regenerate(_ message: Message) {
        if message.role == .assistant {
            Task {
                await chatManager.regenerateLastMessage(for: chat)
            }
        }
    }
    
    private func copyMessage(_ message: Message) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(message.content, forType: .string)
    }
    
    private func branchFromMessage(_ message: Message) {
        // This would integrate with the threading system
        // For now, just show the thread view
        showingThreadView = true
        print("Branching from message: \(message.content.prefix(50))")
    }

    /// Open a workspace file in Finder or default application
    private func openFileInFinder(_ relativePath: String) {
        guard let workspacePath = agentManager.workspaceInfo?.hostPath else {
            print("No workspace path available")
            return
        }

        let fullPath = (workspacePath as NSString).appendingPathComponent(relativePath)
        let url = URL(fileURLWithPath: fullPath)

        _ = Task.detached(priority: .userInitiated) {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: fullPath, isDirectory: &isDirectory) else {
                print("File not found: \(fullPath)")
                return
            }

            let isDirectoryValue = isDirectory.boolValue

            _ = await MainActor.run {
                if isDirectoryValue {
                    // For directories, reveal in Finder
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: fullPath)
                } else {
                    // For files, open with default application
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }
}

// Lightweight streaming message view with Manus-style "Thinking" indicator
struct StreamingMessageView: View {
    let content: String
    @State private var pulsePhase = 0.0
    @State private var showReasoning = false
    @Environment(\.colorScheme) private var colorScheme

    /// Patterns that indicate LLM reasoning/thinking process (must match InterleavedMessageContent)
    private static let thinkingPatterns: [String] = [
        "The user wants",
        "The user is asking",
        "I need to",
        "I should",
        "Let me",
        "Looking at",
        "I can see",
        "I'll ",
        "I will ",
        "I can ",
        "First,",
        "Now I need",
        "This is ",
        "Based on",
        "Since today",
        "Since the",
        "However,",
        "But I need",
        "Let me check",
        "I can infer",
        "I can list",
        "That's "
    ]

    /// Parse content to separate reasoning from answer
    private var parsedContent: (reasoning: String, answer: String) {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ("", "") }

        // Check if content looks like a final formatted answer (bullet points, numbered lists)
        // These should NOT be treated as reasoning
        let hasBulletPoints = trimmed.contains("• ") || trimmed.contains("- ") || trimmed.contains("* ")
        let hasNumberedList = trimmed.contains("\n1.") || trimmed.contains("\n2.")

        if hasBulletPoints || hasNumberedList {
            // This is a final answer with formatting - no reasoning to separate
            return ("", content)
        }

        // Split by paragraphs and classify each
        let paragraphs = trimmed.components(separatedBy: "\n\n")
        var reasoningParts: [String] = []
        var answerParts: [String] = []

        for paragraph in paragraphs {
            let para = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
            if para.isEmpty { continue }

            if Self.isThinkingContent(para) {
                reasoningParts.append(para)
            } else {
                answerParts.append(para)
            }
        }

        return (
            reasoning: reasoningParts.joined(separator: "\n\n"),
            answer: answerParts.joined(separator: "\n\n")
        )
    }

    /// Check if content looks like thinking/reasoning (not final answer)
    private static func isThinkingContent(_ content: String) -> Bool {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)

        // If it has bullet points or lists, it's likely an answer, not thinking
        if trimmed.contains("• ") || trimmed.contains("- ") ||
           trimmed.contains("* ") || trimmed.contains("\n1.") {
            return false
        }

        // Check for thinking patterns
        for pattern in thinkingPatterns {
            if trimmed.hasPrefix(pattern) || trimmed.contains("\n\(pattern)") {
                return true
            }
        }

        return false
    }

    private var backgroundColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.05)
            : Color.black.opacity(0.03)
    }

    var body: some View {
        let parsed = parsedContent

        HStack(alignment: .top, spacing: 16) {
            avatar

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    ManusCapsuleLabel(
                        text: "Assistant",
                        icon: "sparkles",
                        tint: Color.purple.opacity(0.8)
                    )

                    Spacer()
                }

                // Show reasoning in collapsible section (matching InterleavedMessageContent style)
                if !parsed.reasoning.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Button(action: { withAnimation(.easeInOut(duration: 0.2)) { showReasoning.toggle() } }) {
                            HStack(spacing: 6) {
                                Image(systemName: "brain.head.profile")
                                    .font(.system(size: 10))
                                Text("Reasoning")
                                    .font(.system(size: 11, weight: .medium))
                                Image(systemName: showReasoning ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 9))
                                Spacer()
                            }
                            .foregroundColor(.secondary.opacity(0.8))
                        }
                        .buttonStyle(.plain)

                        if showReasoning {
                            Text(parsed.reasoning)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary.opacity(0.7))
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(backgroundColor)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    .padding(.vertical, 2)
                }

                // Show answer content with normal styling
                if !parsed.answer.isEmpty {
                    Text(parsed.answer)
                        .font(.system(size: 14))
                        .foregroundColor(.primary)
                        .textSelection(.enabled)
                }

                // Manus-style "Thinking" indicator at the bottom
                thinkingIndicator
            }
            .padding(18)
            .manusCardStyle(.assistant)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                pulsePhase = 1.0
            }
        }
    }

    private var avatar: some View {
        ZStack {
            Circle()
                .fill(Color.purple.opacity(0.15))
                .frame(width: 44, height: 44)
                .scaleEffect(1 + pulsePhase * 0.08)
                .opacity(1 - pulsePhase * 0.3)

            Circle()
                .fill(
                    LinearGradient(
                        colors: [.purple.opacity(0.85), .purple.opacity(0.55)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 38, height: 38)

            Image(systemName: "sparkles")
                .font(.system(size: 18, weight: .medium))
                .foregroundColor(.white)
                .symbolRenderingMode(.hierarchical)
        }
    }

    /// Manus-style thinking indicator: pulsing dot + "Thinking" text
    private var thinkingIndicator: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Color.green)
                .frame(width: 8, height: 8)
                .opacity(0.6 + pulsePhase * 0.4)

            Text("Thinking")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.secondary)
        }
        .padding(.top, 4)
    }
}

// Error banner component
struct ErrorBanner: View {
    let message: String
    let onDismiss: () -> Void
    
    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)
            Text(message)
                .font(.system(size: 13, weight: .medium))
            Spacer()
            Button("Dismiss", action: onDismiss)
                .buttonStyle(.plain)
                .foregroundColor(.blue)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.1))
    }
}

// Chat scroll manager for optimized scrolling
class ChatScrollManager: ObservableObject {
    @Published var scrollViewHeight: CGFloat = 0
    @Published var contentHeight: CGFloat = 0
    @Published var scrollOffset: CGFloat = 0
    
    var isNearBottom: Bool {
        let threshold: CGFloat = 100
        return scrollOffset > contentHeight - scrollViewHeight - threshold
    }
}

// Performance monitoring
class PerformanceMonitor: ObservableObject {
    @Published var fps: Double = 60
    @Published var memoryUsage: Double = 0
    @Published var cpuUsage: Double = 0
    
    private var timer: Timer?
    private var lastTimestamp: CFTimeInterval = 0
    private var frameCount = 0
    
    func startMonitoring() {
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            self.updateMetrics()
        }
    }
    
    func stopMonitoring() {
        timer?.invalidate()
        timer = nil
    }
    
    private func updateMetrics() {
        // For macOS, we'll estimate FPS based on frame updates
        fps = 60.0 // Default to 60fps for now
        
        // Update memory usage
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: 1) {
                task_info(mach_task_self_,
                        task_flavor_t(MACH_TASK_BASIC_INFO),
                        $0,
                        &count)
            }
        }
        
        if result == KERN_SUCCESS {
            memoryUsage = Double(info.resident_size) / 1024 / 1024 // Convert to MB
        }
    }
}

private struct ScrollOffsetPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct ScrollContentHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

// Message cache for improved performance
actor MessageCache {
    private var cache: [UUID: NSAttributedString] = [:]
    private let maxCacheSize = 100
    
    func getCachedMessage(_ id: UUID) -> NSAttributedString? {
        return cache[id]
    }
    
    func cacheMessage(_ id: UUID, content: NSAttributedString) {
        cache[id] = content
        
        // Implement LRU eviction if cache gets too large
        if cache.count > maxCacheSize {
            // Simple eviction: remove first entries
            let keysToRemove = Array(cache.keys.prefix(cache.count - maxCacheSize))
            for key in keysToRemove {
                cache.removeValue(forKey: key)
            }
        }
    }
    
    func clearCache() {
        cache.removeAll()
    }
}

// Memoizes grouped messages so SwiftUI re-renders don't repeatedly walk the full transcript.
struct MessageGroupSnapshot {
    let groups: [MessageGroup]
    let indexMap: [UUID: Int]
}

@MainActor
final class MessageGroupCache {
    static let shared = MessageGroupCache()

    private struct CacheEntry {
        let signature: MessageGroupSignature
        let snapshot: MessageGroupSnapshot
    }

    private var cache: [UUID: CacheEntry] = [:]

    func snapshot(for chat: Chat) -> MessageGroupSnapshot {
        let signature = MessageGroupSignature(chat: chat)
        if let cached = cache[chat.id], cached.signature == signature {
            return cached.snapshot
        }

        let grouped = chat.messages.groupedByRole()
        let indexMap = Dictionary(uniqueKeysWithValues: chat.messages.enumerated().map { ($0.element.id, $0.offset) })
        let snapshot = MessageGroupSnapshot(groups: grouped, indexMap: indexMap)
        cache[chat.id] = CacheEntry(signature: signature, snapshot: snapshot)
        return snapshot
    }
}

private struct MessageGroupSignature: Equatable {
    let messageCount: Int
    let lastMessageId: UUID?
    let lastMessageContentHash: Int
    let isStreaming: Bool

    init(chat: Chat) {
        self.messageCount = chat.messages.count
        self.lastMessageId = chat.messages.last?.id
        // During streaming, use a stable hash to prevent constant cache invalidation
        // Only use content hash for non-streaming messages
        let lastMessage = chat.messages.last
        self.isStreaming = lastMessage?.isStreaming ?? false
        // When streaming, use 0 as a stable hash to prevent re-renders on every character
        self.lastMessageContentHash = self.isStreaming ? 0 : (lastMessage?.content.hashValue ?? 0)
    }
}

// MARK: - Resizable Split View

/// A custom horizontal split view with a draggable divider and persistent ratio
struct ResizableSplitView<LeftContent: View, RightContent: View>: View {
    @Binding var ratio: Double
    let minLeftRatio: Double
    let maxLeftRatio: Double
    @ViewBuilder let leftContent: () -> LeftContent
    @ViewBuilder let rightContent: () -> RightContent

    @State private var isDragging = false

    private let dividerWidth: CGFloat = 8

    var body: some View {
        GeometryReader { geometry in
            let totalWidth = geometry.size.width
            // Calculate widths, accounting for divider width
            let availableWidth = totalWidth - dividerWidth
            let leftWidth = availableWidth * ratio
            let rightWidth = availableWidth * (1 - ratio)

            HStack(spacing: 0) {
                // Left pane - use minWidth and ideal width instead of fixed width
                leftContent()
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .frame(width: leftWidth)

                // Draggable divider
                Rectangle()
                    .fill(isDragging ? Color.accentColor.opacity(0.3) : Color.clear)
                    .frame(width: dividerWidth)
                    .contentShape(Rectangle())
                    .overlay(
                        Rectangle()
                            .fill(Color.primary.opacity(isDragging ? 0.2 : 0.08))
                            .frame(width: 1)
                    )
                    .onHover { hovering in
                        if hovering {
                            NSCursor.resizeLeftRight.push()
                        } else {
                            NSCursor.pop()
                        }
                    }
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                isDragging = true
                                let newRatio = value.location.x / totalWidth
                                ratio = min(maxLeftRatio, max(minLeftRatio, newRatio))
                            }
                            .onEnded { _ in
                                isDragging = false
                            }
                    )

                // Right pane - use minWidth and ideal width instead of fixed width
                rightContent()
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .frame(width: rightWidth)
            }
        }
    }
}
