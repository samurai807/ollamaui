//
//  MessageThreadView.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 12/27/24.
//

import SwiftUI

// Message thread visualization and management view
struct MessageThreadView: View {
    let chat: Chat
    @ObservedObject var chatManager: ChatManager
    @State private var selectedThreadId: UUID?
    @State private var showingNewBranchDialog = false
    @State private var showingComparisonView = false
    @State private var branchingFromMessageId: UUID?
    @State private var newBranchName = ""
    
    var body: some View {
        VStack(spacing: 0) {
            // Thread selector
            if chat.hasThreads {
                ThreadSelectorBar(
                    threads: chat.threads,
                    selectedThreadId: $selectedThreadId,
                    onNewBranch: { messageId in
                        branchingFromMessageId = messageId
                        showingNewBranchDialog = true
                    },
                    onCompare: {
                        showingComparisonView = true
                    }
                )
                .padding()
                
                Divider()
            }
            
            // Thread tree visualization
            ScrollView([.horizontal, .vertical]) {
                if let rootNode = MessageTreeBuilder.buildTree(from: chat) {
                    TreeNodeView(node: rootNode, level: 0)
                        .padding()
                }
            }
            .background(Color(NSColor.controlBackgroundColor))
        }
        .sheet(isPresented: $showingNewBranchDialog) {
            NewBranchDialog(
                branchName: $newBranchName,
                onCreate: createNewBranch,
                onCancel: { showingNewBranchDialog = false }
            )
        }
        .sheet(isPresented: $showingComparisonView) {
            if let threadId = selectedThreadId,
               let thread = chat.threads.first(where: { $0.id == threadId }) {
                BranchComparisonView(thread: thread, chatManager: chatManager)
            }
        }
    }
    
    private func createNewBranch() {
        guard let messageId = branchingFromMessageId,
              !newBranchName.isEmpty else { return }
        
        // Create new branch in chat
        var updatedChat = chat
        if var thread = updatedChat.threads.first(where: { $0.rootMessageId == messageId }) {
            _ = thread.createBranch(from: messageId, name: newBranchName)
        } else {
            var newThread = MessageThread(rootMessageId: messageId)
            _ = newThread.createBranch(from: messageId, name: newBranchName)
            updatedChat.threads.append(newThread)
        }
        
        chatManager.updateChat(updatedChat)
        
        // Reset dialog
        newBranchName = ""
        branchingFromMessageId = nil
        showingNewBranchDialog = false
    }
}

// Thread selector bar
struct ThreadSelectorBar: View {
    let threads: [MessageThread]
    @Binding var selectedThreadId: UUID?
    let onNewBranch: (UUID) -> Void
    let onCompare: () -> Void
    
    var body: some View {
        HStack {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(threads) { thread in
                        ThreadChip(
                            thread: thread,
                            isSelected: selectedThreadId == thread.id,
                            onSelect: { selectedThreadId = thread.id }
                        )
                    }
                }
            }
            
            Spacer()
            
            Button(action: onCompare) {
                Label("Compare", systemImage: "arrow.left.arrow.right")
            }
            .buttonStyle(.bordered)
        }
    }
}

// Individual thread chip
struct ThreadChip: View {
    let thread: MessageThread
    let isSelected: Bool
    let onSelect: () -> Void
    
    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 4) {
                if let activeBranch = thread.getActiveBranch() {
                    Circle()
                        .fill(Color(activeBranch.metadata.color))
                        .frame(width: 8, height: 8)
                    
                    Text(activeBranch.name)
                        .font(.system(size: 12, weight: .medium))
                    
                    Text("(\(thread.branches.count))")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                isSelected ? Color.accentColor.opacity(0.2) : Color.gray.opacity(0.1)
            )
            .cornerRadius(12)
        }
        .buttonStyle(.plain)
    }
}

// Tree node visualization
struct TreeNodeView: View {
    let node: MessageTreeNode
    let level: Int
    @State private var isExpanded = true
    @State private var isHovering = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                // Indentation
                ForEach(0..<level, id: \.self) { _ in
                    Rectangle()
                        .fill(Color.gray.opacity(0.3))
                        .frame(width: 2, height: 20)
                        .padding(.leading, 20)
                }
                
                // Expand/collapse button if has children
                if !node.children.isEmpty {
                    Button(action: { isExpanded.toggle() }) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                
                // Message preview
                MessagePreviewCard(
                    message: node.message,
                    branchInfo: node.branchInfo,
                    isHovering: isHovering
                )
                .onHover { hovering in
                    isHovering = hovering
                }
                
                Spacer()
            }
            
            // Children nodes
            if isExpanded {
                ForEach(node.children, id: \.message.id) { childNode in
                    TreeNodeView(node: childNode, level: level + 1)
                }
            }
        }
    }
}

// Message preview card
struct MessagePreviewCard: View {
    let message: Message
    let branchInfo: MessageTreeNode.BranchInfo?
    let isHovering: Bool
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: message.role == .user ? "person.circle" : "sparkles")
                    .font(.system(size: 16))
                    .foregroundColor(message.role == .user ? .blue : .purple)
                
                Text(message.role == .user ? "You" : "Assistant")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                
                if let branchInfo = branchInfo {
                    Text(branchInfo.branchName)
                        .font(.system(size: 10))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(branchInfo.color).opacity(0.2))
                        .cornerRadius(4)
                }
                
                Spacer()
                
                Text(message.timestamp, style: .time)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
            
            Text(String(message.content.prefix(100)) + (message.content.count > 100 ? "..." : ""))
                .font(.system(size: 12))
                .lineLimit(2)
                .foregroundColor(.primary)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isHovering ? Color.accentColor.opacity(0.1) : Color.gray.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isHovering ? Color.accentColor.opacity(0.3) : Color.clear, lineWidth: 1)
                )
        )
        .frame(width: 300)
    }
}

// New branch creation dialog
struct NewBranchDialog: View {
    @Binding var branchName: String
    let onCreate: () -> Void
    let onCancel: () -> Void
    @State private var selectedColor = "blue"
    
    let colors = ["blue", "purple", "pink", "green", "orange", "red", "yellow"]
    
    var body: some View {
        VStack(spacing: 20) {
            Text("Create New Branch")
                .font(.title2)
                .bold()
            
            VStack(alignment: .leading, spacing: 8) {
                Text("Branch Name")
                    .font(.caption)
                    .foregroundColor(.secondary)
                
                TextField("Enter branch name", text: $branchName)
                    .textFieldStyle(.roundedBorder)
            }
            
            VStack(alignment: .leading, spacing: 8) {
                Text("Branch Color")
                    .font(.caption)
                    .foregroundColor(.secondary)
                
                HStack(spacing: 12) {
                    ForEach(colors, id: \.self) { color in
                        Circle()
                            .fill(Color(color))
                            .frame(width: 30, height: 30)
                            .overlay(
                                Circle()
                                    .stroke(selectedColor == color ? Color.primary : Color.clear, lineWidth: 2)
                            )
                            .onTapGesture {
                                selectedColor = color
                            }
                    }
                }
            }
            
            HStack(spacing: 12) {
                Button("Cancel", action: onCancel)
                    .buttonStyle(.bordered)
                
                Button("Create Branch", action: onCreate)
                    .buttonStyle(.borderedProminent)
                    .disabled(branchName.isEmpty)
            }
        }
        .padding()
        .frame(width: 400)
    }
}

// Branch comparison view
struct BranchComparisonView: View {
    let thread: MessageThread
    @ObservedObject var chatManager: ChatManager
    @StateObject private var viewModel = ThreadComparisonViewModel()
    @State private var selectedLeftBranch: UUID?
    @State private var selectedRightBranch: UUID?
    
    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Compare Branches")
                    .font(.title)
                    .bold()
                
                Spacer()
                
                Toggle("Highlight Differences", isOn: $viewModel.highlightDifferences)
                    .toggleStyle(.switch)
            }
            .padding()
            
            Divider()
            
            // Branch selectors
            HStack(spacing: 20) {
                VStack(alignment: .leading) {
                    Text("Left Branch")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    
                    Picker("", selection: $selectedLeftBranch) {
                        ForEach(thread.branches) { branch in
                            Text(branch.name).tag(branch.id as UUID?)
                        }
                    }
                    .labelsHidden()
                }
                
                VStack(alignment: .leading) {
                    Text("Right Branch")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    
                    Picker("", selection: $selectedRightBranch) {
                        ForEach(thread.branches) { branch in
                            Text(branch.name).tag(branch.id as UUID?)
                        }
                    }
                    .labelsHidden()
                }
                
                Spacer()
            }
            .padding()
            
            Divider()
            
            // Comparison view
            ScrollView {
                HStack(alignment: .top, spacing: 20) {
                    // Left branch messages
                    VStack(alignment: .leading, spacing: 12) {
                        if let leftBranch = viewModel.leftBranch {
                            ForEach(leftBranch.messages) { message in
                                ComparisonMessageCard(
                                    message: message,
                                    highlightDifferences: viewModel.highlightDifferences
                                )
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    
                    Divider()
                    
                    // Right branch messages
                    VStack(alignment: .leading, spacing: 12) {
                        if let rightBranch = viewModel.rightBranch {
                            ForEach(rightBranch.messages) { message in
                                ComparisonMessageCard(
                                    message: message,
                                    highlightDifferences: viewModel.highlightDifferences
                                )
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding()
            }
        }
        .frame(width: 800, height: 600)
        .onChange(of: selectedLeftBranch) { _, newValue in
            if let branchId = newValue {
                viewModel.leftBranch = thread.branches.first { $0.id == branchId }
            }
        }
        .onChange(of: selectedRightBranch) { _, newValue in
            if let branchId = newValue {
                viewModel.rightBranch = thread.branches.first { $0.id == branchId }
            }
        }
    }
}

// Message card for comparison view
struct ComparisonMessageCard: View {
    let message: Message
    let highlightDifferences: Bool
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: message.role == .user ? "person.circle" : "sparkles")
                    .font(.system(size: 20))
                    .foregroundColor(message.role == .user ? .blue : .purple)
                
                Text(message.role == .user ? "You" : "Assistant")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
                
                Spacer()
            }
            
            Text(message.content)
                .font(.system(size: 13))
                .textSelection(.enabled)
        }
        .padding()
        .background(Color.gray.opacity(0.05))
        .cornerRadius(8)
    }
}