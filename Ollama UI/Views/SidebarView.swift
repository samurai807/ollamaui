//
//  SidebarView.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 9/8/25.
//

import SwiftUI

struct SidebarView: View {
    @ObservedObject var chatManager: ChatManager
    @ObservedObject var modelManager: ModelManager
    @ObservedObject var apiManager: APIManager
    @ObservedObject var projectManager: ProjectManager
    @Binding var selectedChatId: UUID?
    @EnvironmentObject private var themeManager: ThemeManager
    @State private var searchText = ""
    @State private var showingModelManager = false
    @State private var showingSettings = false
    @State private var showingPromptLibrary = false
    @State private var showingWorkflows = false
    @State private var showingAPISettings = false
    @State private var showingCreateProject = false
    @State private var showingMemoryManager = false
    @State private var showingNativeApps = false
    @StateObject private var memoryManager = MemoryManager.shared
    @StateObject private var nativeAppMonitor = NativeAppMonitor.shared

    var filteredChats: [Chat] {
        chatManager.searchChats(query: searchText)
    }

    var pinnedChats: [Chat] {
        filteredChats.filter { $0.isPinned }
    }

    var uncategorizedChats: [Chat] {
        projectManager.uncategorizedChats(from: filteredChats)
    }
    
    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                Button(action: createNewChat) {
                    Label("New Chat", systemImage: "plus.circle.fill")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .padding(.horizontal, 12)
                
                Button(action: { showingPromptLibrary.toggle() }) {
                    Label("Prompt Library", systemImage: "book.closed")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.horizontal, 12)
                
                Button(action: { showingWorkflows.toggle() }) {
                    Label("Workflows", systemImage: "flowchart")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .padding(.horizontal, 12)
                
                Button(action: { showingAPISettings.toggle() }) {
                    Label("API Settings", systemImage: "key.fill")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .padding(.horizontal, 12)

                Button(action: { showingCreateProject.toggle() }) {
                    Label("New Project", systemImage: "folder.badge.plus")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .padding(.horizontal, 12)

                SearchField(text: $searchText)
                    .padding(.horizontal, 12)
            }
            .padding(.vertical, 12)

            Divider()

            List(selection: $selectedChatId) {
                // Pinned chats (across all projects)
                if !pinnedChats.isEmpty {
                    Section("Pinned") {
                        ForEach(pinnedChats) { chat in
                            ChatRowView(
                                chat: chat,
                                project: projectManager.project(for: chat.projectId),
                                chatManager: chatManager
                            )
                            .tag(chat.id)
                            .contextMenu {
                                chatContextMenu(for: chat)
                            }
                        }
                    }
                }

                // Projects with their chats
                ForEach(projectManager.projects) { project in
                    ProjectSectionView(
                        project: project,
                        chats: projectManager.chatsForProject(project.id, from: filteredChats),
                        projectManager: projectManager,
                        chatManager: chatManager,
                        selectedChatId: $selectedChatId
                    )
                }

                // Uncategorized chats
                Section(projectManager.projects.isEmpty ? "All Chats" : "Uncategorized") {
                    ForEach(uncategorizedChats) { chat in
                        ChatRowView(chat: chat, chatManager: chatManager)
                            .tag(chat.id)
                            .contextMenu {
                                chatContextMenu(for: chat)
                            }
                    }

                    if uncategorizedChats.isEmpty && projectManager.projects.isEmpty {
                        SidebarEmptyStateView(
                            icon: "bubble.left.and.bubble.right",
                            title: "No chats yet",
                            subtitle: "Start a new conversation",
                            actionLabel: "New Chat",
                            action: createNewChat
                        )
                    }
                }
            }
            .listStyle(.sidebar)
            
            Divider()

            HStack(spacing: 12) {
                SidebarIconButton(
                    icon: "square.stack.3d.up",
                    help: "Manage Models (⌘⇧L)",
                    action: { showingModelManager.toggle() }
                )
                .contextMenu {
                    Button {
                        modelManager.loadModels()
                    } label: {
                        Label("Refresh Models", systemImage: "arrow.clockwise")
                    }

                    Divider()

                    Button {
                        showingModelManager.toggle()
                    } label: {
                        Label("Manage Models...", systemImage: "square.stack.3d.up")
                    }
                }

                SidebarIconButton(
                    icon: "book.closed",
                    help: "Prompt Library",
                    action: { showingPromptLibrary.toggle() }
                )
                .contextMenu {
                    Button {
                        showingPromptLibrary.toggle()
                    } label: {
                        Label("Open Prompt Library", systemImage: "book.closed")
                    }

                    Button {
                        // Create new prompt action
                    } label: {
                        Label("Create New Prompt", systemImage: "plus")
                    }
                }

                SidebarIconButton(
                    icon: "brain",
                    help: "Memory (⌘⇧M) - \(memoryManager.activeCount) active",
                    badge: memoryManager.activeCount > 0 ? "\(memoryManager.activeCount)" : nil,
                    badgeColor: .purple,
                    action: { showingMemoryManager.toggle() }
                )
                .contextMenu {
                    Toggle("Enable Memory", isOn: Binding(
                        get: { memoryManager.isEnabled },
                        set: { memoryManager.isEnabled = $0 }
                    ))

                    Divider()

                    Button {
                        showingMemoryManager.toggle()
                    } label: {
                        Label("Manage Memories...", systemImage: "brain")
                    }

                    if memoryManager.activeCount > 0 {
                        Divider()

                        Text("\(memoryManager.activeCount) active memories")
                            .font(.caption)
                    }
                }

                SidebarIconButton(
                    icon: "app.dashed",
                    help: "Native Apps - \(nativeAppMonitor.monitoredAppsCount) running",
                    badge: nativeAppMonitor.monitoredAppsCount > 0 ? "\(nativeAppMonitor.monitoredAppsCount)" : nil,
                    badgeColor: .green,
                    action: { showingNativeApps.toggle() }
                )
                .contextMenu {
                    Button {
                        showingNativeApps.toggle()
                    } label: {
                        Label("Open Native Apps...", systemImage: "app.dashed")
                    }

                    if nativeAppMonitor.isTerminalRunning {
                        Divider()

                        Button {
                            Task { await nativeAppMonitor.inspectCurrentTerminal() }
                            showingNativeApps = true
                        } label: {
                            Label("Inspect Terminal", systemImage: "terminal")
                        }
                    }

                    Divider()

                    Button {
                        Task { await nativeAppMonitor.refreshDetectedApps() }
                    } label: {
                        Label("Refresh Apps", systemImage: "arrow.clockwise")
                    }
                }

                Spacer()

                SidebarIconButton(
                    icon: "gearshape",
                    help: "Settings (⌘,)",
                    action: { showingSettings.toggle() }
                )
                .contextMenu {
                    Button {
                        showingSettings.toggle()
                    } label: {
                        Label("Open Settings", systemImage: "gearshape")
                    }

                    Divider()

                    Button {
                        showingAPISettings.toggle()
                    } label: {
                        Label("API Settings", systemImage: "key.fill")
                    }

                    Button {
                        showingWorkflows.toggle()
                    } label: {
                        Label("Workflows", systemImage: "flowchart")
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .sheet(isPresented: $showingModelManager) {
            ModelManagerView(modelManager: modelManager)
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView()
        }
        .sheet(isPresented: $showingPromptLibrary) {
            PromptLibraryView()
                .frame(minWidth: 900, minHeight: 600)
        }
        .sheet(isPresented: $showingWorkflows) {
            WorkflowBuilderView()
                .frame(minWidth: 800, minHeight: 500)
        }
        .sheet(isPresented: $showingAPISettings) {
            APISettingsView(apiManager: apiManager, modelManager: modelManager)
        }
        .sheet(isPresented: $showingCreateProject) {
            CreateProjectView(projectManager: projectManager)
        }
        .sheet(isPresented: $showingMemoryManager) {
            MemoryManagementView(memoryManager: memoryManager)
        }
        .sheet(isPresented: $showingNativeApps) {
            NativeAppsView()
                .environmentObject(apiManager)
                .frame(minWidth: 1100, idealWidth: 1400, minHeight: 700, idealHeight: 900)
        }
        .themedBackground()
        // Keyboard shortcut handlers
        .onReceive(NotificationCenter.default.publisher(for: .newChat)) { _ in
            createNewChat()
        }
        .onReceive(NotificationCenter.default.publisher(for: .newProject)) { _ in
            showingCreateProject = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleMemory)) { _ in
            showingMemoryManager.toggle()
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleModels)) { _ in
            showingModelManager.toggle()
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleNativeApps)) { _ in
            showingNativeApps.toggle()
        }
    }

    private func createNewChat() {
        // Determine model based on provider
        let model: String
        let provider = apiManager.configuration.provider

        if provider == .ollama {
            // Use the first available Ollama model if none selected
            if modelManager.selectedModel == nil && !modelManager.models.isEmpty {
                modelManager.selectedModel = modelManager.models.first
            }
            model = modelManager.selectedModel?.name ?? "gpt-oss:latest"
        } else {
            // Use API provider's selected model or default to first model
            model = apiManager.configuration.selectedModel ?? provider.models.first ?? ""
        }

        let chat = chatManager.createNewChat(model: model)
        selectedChatId = chat.id
    }

    @ViewBuilder
    private func chatContextMenu(for chat: Chat) -> some View {
        Button {
            chatManager.togglePin(for: chat)
        } label: {
            Label(chat.isPinned ? "Unpin" : "Pin", systemImage: chat.isPinned ? "pin.slash" : "pin")
        }

        Divider()

        Menu("Move to Project") {
            Button("Uncategorized") {
                Task {
                    await projectManager.moveChat(chat.id, toProject: nil)
                    await chatManager.loadChats()
                }
            }

            if !projectManager.projects.isEmpty {
                Divider()

                ForEach(projectManager.projects) { project in
                    Button {
                        Task {
                            await projectManager.moveChat(chat.id, toProject: project.id)
                            await chatManager.loadChats()
                        }
                    } label: {
                        Label(project.name, systemImage: project.icon)
                    }
                }
            }
        }

        Divider()

        Button(role: .destructive) {
            chatManager.deleteChat(chat)
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }
}

struct ChatRowView: View {
    let chat: Chat
    let project: Project?
    @ObservedObject var chatManager: ChatManager
    @State private var isHovering = false

    init(chat: Chat, project: Project? = nil, chatManager: ChatManager) {
        self.chat = chat
        self.project = project
        self.chatManager = chatManager
    }

    var lastMessage: String {
        if let last = chat.messages.last {
            // Strip <think>...</think> tags from preview
            var content = last.content
            // Remove thinking tags and their content for preview
            if let thinkStart = content.range(of: "<think>"),
               let thinkEnd = content.range(of: "</think>") {
                content = String(content[..<thinkStart.lowerBound]) + String(content[thinkEnd.upperBound...])
            } else if content.hasPrefix("<think>") {
                // Incomplete think tag - show placeholder
                return "Thinking..."
            }
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Thinking..." : String(trimmed.prefix(50))
        }
        return "No messages yet"
    }

    var body: some View {
        HStack(spacing: 10) {
            // Project indicator (colored bar on left)
            if let project = project {
                RoundedRectangle(cornerRadius: 2)
                    .fill(project.swiftUIColor)
                    .frame(width: 3)
                    .transition(.opacity.combined(with: .scale))
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    // Project icon (small)
                    if let project = project {
                        Image(systemName: project.icon)
                            .font(.system(size: 10))
                            .foregroundColor(project.swiftUIColor)
                    }

                    Text(chat.title)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)

                    // Memory indicator
                    if chat.memoryEnabled {
                        Image(systemName: "brain")
                            .font(.system(size: 9))
                            .foregroundColor(.purple.opacity(0.7))
                    }

                    Spacer()

                    if !chat.model.isEmpty {
                        Text(chat.model.split(separator: ":").first ?? "")
                            .font(.system(size: 9, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.12))
                            .foregroundColor(.accentColor)
                            .cornerRadius(4)
                    }
                }

                Text(lastMessage)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)

                HStack(spacing: 8) {
                    Text(chat.updatedAt, style: .relative)
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)

                    if chat.messages.count > 0 {
                        Text("·")
                            .foregroundColor(.secondary)
                        Text("\(chat.messages.count) msgs")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                }
            }

            Spacer()

            if isHovering {
                Button(action: { chatManager.togglePin(for: chat) }) {
                    Image(systemName: chat.isPinned ? "pin.slash" : "pin")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .transition(.opacity)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isHovering ? Color.primary.opacity(0.05) : Color.clear)
        )
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
    }
}

struct SearchField: View {
    @Binding var text: String
    @FocusState private var isFocused: Bool
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(isFocused ? .accentColor : .secondary)
                .font(.system(size: 12))

            TextField("Search chats...", text: $text)
                .textFieldStyle(.plain)
                .focused($isFocused)

            if !text.isEmpty {
                Button(action: {
                    withAnimation(.easeOut(duration: 0.15)) {
                        text = ""
                    }
                }) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(NSColor.controlBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isFocused ? Color.accentColor.opacity(0.5) : Color.clear, lineWidth: 1)
                )
        )
        .scaleEffect(isHovering ? 1.01 : 1.0)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isFocused)
        .animation(.easeInOut(duration: 0.15), value: isHovering)
        .animation(.easeInOut(duration: 0.2), value: text.isEmpty)
        .onHover { isHovering = $0 }
    }
}

struct SidebarEmptyStateView: View {
    let icon: String
    let title: String
    let subtitle: String
    var actionLabel: String? = nil
    var action: (() -> Void)? = nil
    @State private var isHovering = false

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 28))
                .foregroundColor(.secondary.opacity(0.6))
                .padding(.bottom, 4)

            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.secondary)

            Text(subtitle)
                .font(.system(size: 11))
                .foregroundColor(.secondary.opacity(0.7))
                .multilineTextAlignment(.center)

            if let actionLabel = actionLabel, let action = action {
                Button(action: action) {
                    Text(actionLabel)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.accentColor)
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
                .opacity(isHovering ? 1.0 : 0.8)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .onHover { isHovering = $0 }
    }
}

struct SidebarIconButton: View {
    let icon: String
    let help: String
    var badge: String? = nil
    var badgeColor: Color = .accentColor
    let action: () -> Void

    @State private var isHovering = false
    @State private var isPressed = false

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: icon)
                    .font(.system(size: 15))
                    .foregroundColor(isHovering ? .accentColor : .secondary)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(isHovering ? Color.accentColor.opacity(0.1) : Color.clear)
                    )
                    .scaleEffect(isPressed ? 0.9 : (isHovering ? 1.05 : 1.0))

                if let badge = badge {
                    Text(badge)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(badgeColor))
                        .offset(x: 6, y: -4)
                        .transition(.scale.combined(with: .opacity))
                }
            }
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering in
            withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                isHovering = hovering
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    withAnimation(.easeInOut(duration: 0.1)) {
                        isPressed = true
                    }
                }
                .onEnded { _ in
                    withAnimation(.spring(response: 0.2, dampingFraction: 0.6)) {
                        isPressed = false
                    }
                }
        )
    }
}