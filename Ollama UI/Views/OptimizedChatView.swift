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

    var chat: Chat {
        chatManager.getChat(by: chatId) ?? Chat(title: "Unknown", model: "", systemPrompt: "")
    }

    var currentProject: Project? {
        guard let projectId = chat.projectId else { return nil }
        return projectManager?.project(for: projectId)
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

    // Debounced update for streaming messages
    @State private var debouncedStreamingMessage = ""
    @State private var updateTimer: Timer?

    var body: some View {
        Group {
            if agentManager.isAgentModeActive {
                // Split-pane layout for agent mode (Manus-style)
                HSplitView {
                    // Left pane: Chat conversation
                    chatContentView
                        .frame(minWidth: 350, idealWidth: 450)

                    // Right pane: Workspace viewer with tabs
                    WorkspaceFileViewer(
                        agentManager: agentManager,
                        chatManager: chatManager,
                        selectedFilePath: $agentManager.selectedFilePath
                    )
                    .frame(minWidth: 400, idealWidth: 600)
                }
            } else {
                // Standard chat view
                chatContentView
            }
        }
        .sheet(isPresented: $showingSettings) {
            ChatSettingsView(chat: chat, chatManager: chatManager, modelManager: modelManager)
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
        }
        .onChange(of: chatId) { oldValue, newValue in
            // Clear message state when switching chats
            messageText = ""
            messageImages = []
            // Reset streaming state
            debouncedStreamingMessage = ""
            updateTimer?.invalidate()
            // Focus the composer for the new chat
            isComposerFocused = true
            // Deactivate agent mode when switching chats
            Task {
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

    private var chatContentView: some View {
        VStack(spacing: 0) {
            ChatHeaderView(
                chat: chat,
                project: currentProject,
                chatManager: chatManager,
                agentManager: agentManager,
                showingSettings: $showingSettings,
                showingThreadView: $showingThreadView
            )

            Divider()

            // Error banner with animation
            if let error = chatManager.errorMessage {
                ErrorBanner(message: error) {
                    chatManager.errorMessage = nil
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .themedAnimation(error)
            }

            // Agent tasks list (when in agent mode)
            if agentManager.isAgentModeActive && !agentManager.currentTasks.isEmpty {
                AgentTasksListView(agentManager: agentManager)
                Divider()
            }

            // Optimized message list with lazy loading
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 24) {
                            // Virtual scrolling - only render visible messages
                            ForEach(Array(chat.messages.enumerated()), id: \.element.id) { index, message in
                                if message.shouldHideFromTranscript {
                                    EmptyView()
                                        .frame(height: 0)
                                        .id(message.id)
                                } else if shouldRenderMessage(at: index, in: geometry) {
                                    MessageView(
                                        message: message,
                                        isEditing: false,
                                        editingText: .constant(""),
                                        onEdit: {},
                                        onRegenerate: { regenerate(message) },
                                        onCopy: { copyMessage(message) },
                                        onBranch: { branchFromMessage(message) },
                                        onFileSelect: agentManager.isAgentModeActive ? { path in
                                            agentManager.selectedFilePath = path
                                        } : nil
                                    )
                                    .id(message.id)
                                    .onAppear {
                                        updateVisibleRange(index: index)
                                    }
                                }
                            }
                            
                            // Streaming message placeholder
                            if chatManager.isLoading && !debouncedStreamingMessage.isEmpty {
                                StreamingMessageView(content: debouncedStreamingMessage)
                                    .id("streaming")
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 16)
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
                    }
                    .onChange(of: chatManager.currentStreamingMessage) { _, newValue in
                        // Debounce streaming updates
                        updateTimer?.invalidate()
                        updateTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { _ in
                            debouncedStreamingMessage = newValue
                        }
                    }
                    .onAppear {
                        scrollToBottom(proxy: proxy)
                    }
                }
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
                }
            )
            .focused($isComposerFocused)
        }
    }
    
    // Virtual scrolling logic
    private func shouldRenderMessage(at index: Int, in geometry: GeometryProxy) -> Bool {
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
    
    private func updateVisibleRange(index: Int) {
        let buffer = 10 // Pre-render buffer
        let newStart = max(0, index - buffer)
        let newEnd = min(chat.messages.count, index + buffer + 1)
        
        if visibleRange.lowerBound != newStart || visibleRange.upperBound != newEnd {
            visibleRange = newStart..<newEnd
        }
    }
    
    private func scrollToBottom(proxy: ScrollViewProxy) {
        if chatManager.isLoading {
            proxy.scrollTo("streaming", anchor: .bottom)
        } else if let lastMessage = chat.messages.last {
            proxy.scrollTo(lastMessage.id, anchor: .bottom)
        }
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
}

// Lightweight streaming message view with enhanced animation
struct StreamingMessageView: View {
    let content: String
    @State private var pulsePhase = 0.0
    @State private var dotPhase = 0

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            // Animated AI icon with pulse effect
            ZStack {
                Circle()
                    .fill(Color.purple.opacity(0.1))
                    .frame(width: 44, height: 44)
                    .scaleEffect(1 + pulsePhase * 0.1)
                    .opacity(1 - pulsePhase * 0.3)

                Circle()
                    .fill(
                        LinearGradient(
                            colors: [.purple.opacity(0.8), .purple.opacity(0.4)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 36, height: 36)

                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundColor(.white)
                    .symbolRenderingMode(.hierarchical)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("Assistant")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.secondary)

                    // Animated typing indicator
                    HStack(spacing: 4) {
                        ForEach(0..<3) { index in
                            Circle()
                                .fill(Color.green)
                                .frame(width: 5, height: 5)
                                .scaleEffect(dotPhase == index ? 1.3 : 0.8)
                                .opacity(dotPhase == index ? 1.0 : 0.5)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.green.opacity(0.15)))

                    Spacer()
                }

                if !content.isEmpty {
                    Text(content)
                        .font(.system(size: 14))
                        .textSelection(.enabled)
                        .transition(.opacity.combined(with: .move(edge: .leading)))
                }
            }

            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.purple.opacity(0.03))
        )
        .onAppear {
            withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) {
                pulsePhase = 1.0
            }
            startDotAnimation()
        }
    }

    private func startDotAnimation() {
        Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
            withAnimation(.easeInOut(duration: 0.2)) {
                dotPhase = (dotPhase + 1) % 3
            }
        }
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
