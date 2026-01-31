//
//  ContentView.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 9/8/25.
//

import SwiftUI
#if DEBUG
import Inject
#endif

struct ContentView: View {
    #if DEBUG
    @ObserveInjection var inject
    #endif

    @StateObject private var chatManager = ChatManager()
    @StateObject private var modelManager = ModelManager()
    @StateObject private var apiManager = APIManager()
    @StateObject private var projectManager = ProjectManager()
    @StateObject private var visionAnalyzer = VisionAnalyzer()
    @StateObject private var agentManager = AgentManager()
    @State private var selectedChatId: UUID?
    @State private var columnVisibility: NavigationSplitViewVisibility = .detailOnly
    @State private var lastNewSessionTime: Date = .distantPast
    @EnvironmentObject private var themeManager: ThemeManager

    var body: some View {
        NavigationSplitView(
            columnVisibility: $columnVisibility,
            sidebar: {
                SidebarView(
                    chatManager: chatManager,
                    modelManager: modelManager,
                    apiManager: apiManager,
                    projectManager: projectManager,
                    selectedChatId: $selectedChatId
                )
                .navigationSplitViewColumnWidth(min: 250, ideal: 300, max: 400)
            },
            detail: {
                if let chatId = selectedChatId,
                   chatManager.getChat(by: chatId) != nil {
                    OptimizedChatView(
                        chatId: chatId,
                        chatManager: chatManager,
                        modelManager: modelManager,
                        visionAnalyzer: visionAnalyzer,
                        projectManager: projectManager,
                        agentManager: agentManager,
                        apiManager: apiManager
                    )
                    .id(chatId) // Force view recreation when chatId changes
                } else {
                    EmptyStateView(
                        chatManager: chatManager,
                        modelManager: modelManager,
                        apiManager: apiManager,
                        selectedChatId: $selectedChatId
                    )
                }
            }
        )
        .navigationSplitViewStyle(.balanced)
        .themedBackground()
        .onAppear {
            chatManager.setAPIManager(apiManager)
            chatManager.setProjectManager(projectManager)
            chatManager.setModelManager(modelManager)
            chatManager.setAgentManager(agentManager)
            agentManager.setModelManager(modelManager)
        }
        .onReceive(NotificationCenter.default.publisher(for: .startNewSession)) { notification in
            handleStartNewSession(notification)
        }
        #if DEBUG
        .enableInjection()
        #endif
    }

    // MARK: - Session Management

    private func handleStartNewSession(_ notification: Notification) {
        // Debounce: ignore if called within 2 seconds of last call
        let now = Date()
        guard now.timeIntervalSince(lastNewSessionTime) > 2.0 else {
            #if DEBUG
            print("[ContentView] startNewSession: Debounced (called too soon)")
            #endif
            return
        }
        lastNewSessionTime = now

        // Get the current chat's model
        guard let currentChatId = selectedChatId,
              var currentChat = chatManager.getChat(by: currentChatId) else {
            #if DEBUG
            print("[ContentView] startNewSession: No current chat selected")
            #endif
            return
        }

        let model = currentChat.model

        #if DEBUG
        let reason = notification.userInfo?["reason"] as? String ?? "unknown"
        print("[ContentView] Starting new session with model: \(model), reason: \(reason)")
        #endif

        // IMPORTANT: Set resetContext flag on CURRENT chat BEFORE creating new one
        // This ensures that when the agent continues processing (with the current chat's context),
        // buildMessages will detect the flag and clear the message history.
        currentChat.resetContext = true
        chatManager.updateChat(currentChat)

        #if DEBUG
        print("[ContentView] Set resetContext flag on chat: \(currentChat.id)")
        #endif

        // Clear agent state before creating new chat
        agentManager.clearToolCallHistory()
        agentManager.consoleEntries.removeAll()
        agentManager.currentActivity = nil
        agentManager.eventStream.clearEvents()

        // Create new chat with the same model
        let newChat = chatManager.createNewChat(model: model)

        // Switch to the new chat (UI shows new chat, agent clears old chat's context)
        selectedChatId = newChat.id

        #if DEBUG
        print("[ContentView] New session created: \(newChat.id)")
        #endif
    }
}

#Preview {
    ContentView()
}
