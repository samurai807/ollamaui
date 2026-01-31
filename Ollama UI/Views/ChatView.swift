//
//  ChatView.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 9/8/25.
//

import SwiftUI

struct ChatView: View {
    let chat: Chat
    @ObservedObject var chatManager: ChatManager
    @ObservedObject var modelManager: ModelManager
    @ObservedObject var apiManager: APIManager
    @State private var messageText = ""
    @State private var showingSettings = false
    @State private var isEditing = false
    @State private var editingMessageId: UUID?
    @State private var editingText = ""
    @FocusState private var isComposerFocused: Bool
    
    @ViewBuilder
    var errorBanner: some View {
        if chat.model.isEmpty {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)
                Text("Please select a model to start chatting")
                    .font(.system(size: 13, weight: .medium))
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(Color.orange.opacity(0.1))
        } else if let error = chatManager.errorMessage {
            HStack {
                Image(systemName: "xmark.circle.fill")
                    .foregroundColor(.red)
                Text(error)
                    .font(.system(size: 13, weight: .medium))
                Spacer()
                Button("Dismiss") {
                    chatManager.errorMessage = nil
                }
                .buttonStyle(.plain)
                .foregroundColor(.blue)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(Color.red.opacity(0.1))
        }
    }
    
    // Temporarily commented out due to compilation issues
    // @ViewBuilder
    // var messagesList: some View {
    //     EmptyView()
    // }
    
    var body: some View {
        Text("Chat View Placeholder")
            .sheet(isPresented: $showingSettings) {
                ChatSettingsView(chat: chat, chatManager: chatManager, modelManager: modelManager, apiManager: apiManager)
            }
    }
    
    private func sendMessage() {
        guard !messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        
        // If chat has no model, update it with the current selected model
        var updatedChat = chat
        if chat.model.isEmpty {
            if let selectedModel = modelManager.selectedModel {
                updatedChat.model = selectedModel.name
                chatManager.updateChat(updatedChat)
            }
        }
        
        let content = messageText
        messageText = ""
        
        Task {
            await chatManager.sendMessage(to: updatedChat, content: content)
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
    
    private func startEditing(_ message: Message) {
        if message.role == .user {
            editingMessageId = message.id
            editingText = message.content
        }
    }
    
    private func copyMessage(_ message: Message) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(message.content, forType: .string)
    }
}