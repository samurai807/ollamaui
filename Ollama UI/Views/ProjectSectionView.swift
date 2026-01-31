//
//  ProjectSectionView.swift
//  Ollama UI
//
//  Created by Claude on 12/30/25.
//

import SwiftUI

struct ProjectSectionView: View {
    let project: Project
    let chats: [Chat]
    @ObservedObject var projectManager: ProjectManager
    @ObservedObject var chatManager: ChatManager
    @Binding var selectedChatId: UUID?

    @State private var isHovering = false
    @State private var showingProjectSettings = false
    @State private var showingDeleteConfirmation = false

    var body: some View {
        DisclosureGroup(
            isExpanded: Binding(
                get: { project.isExpanded },
                set: { newValue in
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        projectManager.toggleExpanded(project)
                    }
                }
            )
        ) {
            ForEach(Array(chats.enumerated()), id: \.element.id) { index, chat in
                ChatRowView(chat: chat, project: project, chatManager: chatManager)
                    .tag(chat.id)
                    .contextMenu {
                        chatContextMenu(for: chat)
                    }
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .move(edge: .top)).animation(.easeOut(duration: 0.2).delay(Double(index) * 0.03)),
                        removal: .opacity.animation(.easeIn(duration: 0.15))
                    ))
            }

            // New chat in project button
            Button(action: createChatInProject) {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 10))
                    Text("New Chat")
                        .font(.system(size: 12))
                }
                .foregroundColor(.secondary)
                .padding(.vertical, 4)
                .padding(.leading, 4)
            }
            .buttonStyle(.plain)
            .transition(.opacity.combined(with: .scale(scale: 0.95)))
        } label: {
            ProjectHeaderView(
                project: project,
                chatCount: chats.count,
                isHovering: isHovering,
                onSettings: { showingProjectSettings = true },
                onDelete: { showingDeleteConfirmation = true }
            )
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: project.isExpanded)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
        .sheet(isPresented: $showingProjectSettings) {
            ProjectSettingsView(
                project: project,
                projectManager: projectManager
            )
        }
        .confirmationDialog(
            "Delete Project",
            isPresented: $showingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                projectManager.deleteProject(project)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Are you sure you want to delete \"\(project.name)\"? Chats in this project will be moved to Uncategorized.")
        }
    }

    private func createChatInProject() {
        let chat = chatManager.createNewChat(projectId: project.id)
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

            Divider()

            ForEach(projectManager.projects) { proj in
                if proj.id != project.id {
                    Button {
                        Task {
                            await projectManager.moveChat(chat.id, toProject: proj.id)
                            await chatManager.loadChats()
                        }
                    } label: {
                        Label(proj.name, systemImage: proj.icon)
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

struct ProjectHeaderView: View {
    let project: Project
    let chatCount: Int
    let isHovering: Bool
    let onSettings: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: project.icon)
                .foregroundColor(project.swiftUIColor)
                .font(.system(size: 14))

            Text(project.name)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)

            Text("\(chatCount)")
                .font(.system(size: 10))
                .foregroundColor(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.15))
                .cornerRadius(4)

            Spacer()

            if isHovering {
                HStack(spacing: 4) {
                    Button(action: onSettings) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                    .help("Project Settings")
                }
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .padding(.vertical, 2)
        .animation(.easeInOut(duration: 0.15), value: isHovering)
    }
}

// MARK: - Project Settings View

struct ProjectSettingsView: View {
    let project: Project
    @ObservedObject var projectManager: ProjectManager
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var icon: String
    @State private var color: String
    @State private var customInstructions: String
    @State private var hasUnsavedChanges = false

    private var projectColor: Color {
        Color(hex: color) ?? .blue
    }

    init(project: Project, projectManager: ProjectManager) {
        self.project = project
        self.projectManager = projectManager
        _name = State(initialValue: project.name)
        _icon = State(initialValue: project.icon)
        _color = State(initialValue: project.color)
        _customInstructions = State(initialValue: project.customInstructions)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [projectColor.opacity(0.3), projectColor.opacity(0.1)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 40, height: 40)

                        Image(systemName: icon)
                            .font(.system(size: 18))
                            .foregroundColor(projectColor)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Project Settings")
                            .font(.system(size: 16, weight: .semibold))

                        Text(name.isEmpty ? "Untitled" : name)
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                }

                Spacer()

                HStack(spacing: 12) {
                    if hasUnsavedChanges {
                        Text("Unsaved")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.orange.opacity(0.1))
                            .cornerRadius(4)
                    }

                    Button("Cancel") {
                        dismiss()
                    }
                    .buttonStyle(.bordered)

                    Button("Save") {
                        saveChanges()
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!hasUnsavedChanges || name.isEmpty)
                }
            }
            .padding(20)
            .background(Color(NSColor.windowBackgroundColor))

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // General Settings
                    ProjectSettingsSection(icon: "folder", title: "General", color: projectColor) {
                        VStack(spacing: 16) {
                            // Name field
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Project Name")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(.secondary)

                                TextField("Enter project name", text: $name)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 14))
                                    .padding(12)
                                    .background(Color(NSColor.controlBackgroundColor))
                                    .cornerRadius(8)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(Color.gray.opacity(0.2), lineWidth: 1)
                                    )
                            }

                            // Icon and Color row
                            HStack(spacing: 24) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Icon")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundColor(.secondary)

                                    IconPickerButton(selectedIcon: $icon, color: projectColor)
                                }

                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Color")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundColor(.secondary)

                                    ColorPickerButton(selectedColor: $color)
                                }

                                Spacer()
                            }
                        }
                    }

                    // Custom Instructions
                    ProjectSettingsSection(icon: "text.bubble", title: "Custom Instructions", color: .purple) {
                        VStack(alignment: .leading, spacing: 8) {
                            TextEditor(text: $customInstructions)
                                .font(.system(size: 13))
                                .frame(minHeight: 120)
                                .padding(10)
                                .background(Color(NSColor.controlBackgroundColor))
                                .cornerRadius(10)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(Color.gray.opacity(0.2), lineWidth: 1)
                                )

                            Text("These instructions will be automatically included as a system prompt for all chats in this project.")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }

                    // Preview
                    ProjectSettingsSection(icon: "eye", title: "Preview", color: .green) {
                        HStack(spacing: 12) {
                            Image(systemName: icon)
                                .font(.system(size: 16))
                                .foregroundColor(projectColor)
                                .frame(width: 32, height: 32)
                                .background(projectColor.opacity(0.15))
                                .cornerRadius(6)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(name.isEmpty ? "Untitled Project" : name)
                                    .font(.system(size: 14, weight: .medium))

                                Text("How it will appear in the sidebar")
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                            }

                            Spacer()
                        }
                        .padding(12)
                        .background(Color(NSColor.controlBackgroundColor).opacity(0.5))
                        .cornerRadius(8)
                    }
                }
                .padding(24)
            }
        }
        .frame(width: 500, height: 580)
        .onChange(of: name) { _, _ in hasUnsavedChanges = true }
        .onChange(of: icon) { _, _ in hasUnsavedChanges = true }
        .onChange(of: color) { _, _ in hasUnsavedChanges = true }
        .onChange(of: customInstructions) { _, _ in hasUnsavedChanges = true }
    }

    private func saveChanges() {
        var updatedProject = project
        updatedProject.name = name
        updatedProject.icon = icon
        updatedProject.color = color
        updatedProject.customInstructions = customInstructions
        projectManager.updateProject(updatedProject)
    }
}

// Project settings section
struct ProjectSettingsSection<Content: View>: View {
    let icon: String
    let title: String
    let color: Color
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(color)
                    .frame(width: 28, height: 28)
                    .background(color.opacity(0.12))
                    .cornerRadius(6)

                Text(title)
                    .font(.system(size: 14, weight: .semibold))
            }

            content
                .padding(.leading, 38)
        }
        .padding(16)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.5))
        .cornerRadius(12)
    }
}

// MARK: - Icon Picker

struct IconPickerButton: View {
    @Binding var selectedIcon: String
    let color: Color
    @State private var showingPicker = false
    @State private var isHovering = false

    var body: some View {
        Button {
            showingPicker = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: selectedIcon)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(color)
                    .frame(width: 36, height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(color.opacity(0.12))
                    )

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(.secondary)
            }
            .padding(.trailing, 4)
        }
        .buttonStyle(.plain)
        .scaleEffect(isHovering ? 1.03 : 1.0)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isHovering)
        .onHover { isHovering = $0 }
        .popover(isPresented: $showingPicker) {
            IconPickerGrid(selectedIcon: $selectedIcon, color: color, onDismiss: { showingPicker = false })
                .frame(width: 320, height: 280)
        }
    }
}

struct IconPickerGrid: View {
    @Binding var selectedIcon: String
    let color: Color
    var onDismiss: (() -> Void)? = nil

    let columns = Array(repeating: GridItem(.fixed(44)), count: 6)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Choose Icon", systemImage: "star.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.secondary)

                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)

            ScrollView {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(Project.presetIcons, id: \.self) { icon in
                        IconPickerItem(
                            icon: icon,
                            isSelected: selectedIcon == icon,
                            color: color,
                            action: {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                                    selectedIcon = icon
                                }
                                onDismiss?()
                            }
                        )
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 12)
        }
    }
}

struct IconPickerItem: View {
    let icon: String
    let isSelected: Bool
    let color: Color
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundColor(isSelected ? .white : (isHovering ? color : .primary))
                .frame(width: 40, height: 40)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(
                            isSelected
                            ? color
                            : (isHovering ? color.opacity(0.12) : Color(NSColor.controlBackgroundColor))
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isSelected ? color : Color.clear, lineWidth: 2)
                )
                .shadow(color: isSelected ? color.opacity(0.3) : Color.clear, radius: 4, x: 0, y: 2)
        }
        .buttonStyle(.plain)
        .scaleEffect(isHovering ? 1.08 : 1.0)
        .animation(.spring(response: 0.2, dampingFraction: 0.7), value: isHovering)
        .animation(.spring(response: 0.2, dampingFraction: 0.7), value: isSelected)
        .onHover { isHovering = $0 }
    }
}

// MARK: - Color Picker

struct ColorPickerButton: View {
    @Binding var selectedColor: String
    @State private var showingPicker = false
    @State private var isHovering = false

    private var color: Color {
        Color(hex: selectedColor) ?? .blue
    }

    var body: some View {
        Button {
            showingPicker = true
        } label: {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(color)
                        .frame(width: 28, height: 28)
                        .shadow(color: color.opacity(0.4), radius: isHovering ? 4 : 2, x: 0, y: isHovering ? 2 : 1)

                    Circle()
                        .stroke(Color.white.opacity(0.3), lineWidth: 2)
                        .frame(width: 28, height: 28)
                }

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(.secondary)
            }
        }
        .buttonStyle(.plain)
        .scaleEffect(isHovering ? 1.05 : 1.0)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isHovering)
        .onHover { isHovering = $0 }
        .popover(isPresented: $showingPicker) {
            ColorPickerGrid(selectedColor: $selectedColor, onDismiss: { showingPicker = false })
                .frame(width: 260, height: 160)
        }
    }
}

struct ColorPickerGrid: View {
    @Binding var selectedColor: String
    var onDismiss: (() -> Void)? = nil

    let columns = Array(repeating: GridItem(.fixed(40)), count: 5)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Choose Color", systemImage: "paintpalette.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.secondary)

                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)

            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(Project.presetColors, id: \.hex) { preset in
                    ColorPickerItem(
                        preset: preset,
                        isSelected: selectedColor == preset.hex,
                        action: {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                                selectedColor = preset.hex
                            }
                            onDismiss?()
                        }
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }
}

struct ColorPickerItem: View {
    let preset: (name: String, hex: String)
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovering = false

    private var color: Color {
        Color(hex: preset.hex) ?? .blue
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(color)
                    .frame(width: 32, height: 32)
                    .shadow(color: color.opacity(isHovering || isSelected ? 0.5 : 0.2), radius: isHovering ? 6 : 3, x: 0, y: isHovering ? 3 : 1)

                if isSelected {
                    Circle()
                        .stroke(Color.white, lineWidth: 3)
                        .frame(width: 32, height: 32)

                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                }
            }
        }
        .buttonStyle(.plain)
        .scaleEffect(isSelected ? 1.15 : (isHovering ? 1.1 : 1.0))
        .animation(.spring(response: 0.2, dampingFraction: 0.7), value: isHovering)
        .animation(.spring(response: 0.2, dampingFraction: 0.7), value: isSelected)
        .onHover { isHovering = $0 }
        .help(preset.name)
    }
}

// MARK: - Create Project View

struct CreateProjectView: View {
    @ObservedObject var projectManager: ProjectManager
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var icon = "folder.fill"
    @State private var color = "#007AFF"
    @State private var appearAnimation = false

    private var projectColor: Color {
        Color(hex: color) ?? .blue
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [projectColor.opacity(0.3), projectColor.opacity(0.1)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 40, height: 40)
                            .scaleEffect(appearAnimation ? 1.0 : 0.5)
                            .opacity(appearAnimation ? 1.0 : 0)

                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 18))
                            .foregroundColor(projectColor)
                    }

                    Text("New Project")
                        .font(.system(size: 16, weight: .semibold))
                }

                Spacer()

                HStack(spacing: 12) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .buttonStyle(.bordered)

                    Button("Create") {
                        projectManager.createProject(name: name, icon: icon, color: color)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(name.isEmpty)
                }
            }
            .padding(20)
            .background(Color(NSColor.windowBackgroundColor))

            Divider()

            VStack(alignment: .leading, spacing: 24) {
                // Name field
                VStack(alignment: .leading, spacing: 8) {
                    Label("Project Name", systemImage: "textformat")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)

                    TextField("Enter a name for your project", text: $name)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .padding(14)
                        .background(Color(NSColor.controlBackgroundColor))
                        .cornerRadius(10)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(name.isEmpty ? Color.gray.opacity(0.2) : projectColor.opacity(0.5), lineWidth: 1)
                        )
                }

                // Icon and Color
                HStack(spacing: 32) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Icon", systemImage: "star")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.secondary)

                        IconPickerButton(selectedIcon: $icon, color: projectColor)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Label("Color", systemImage: "paintpalette")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.secondary)

                        ColorPickerButton(selectedColor: $color)
                    }

                    Spacer()
                }

                Divider()

                // Preview
                VStack(alignment: .leading, spacing: 12) {
                    Label("Preview", systemImage: "eye")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)

                    HStack(spacing: 12) {
                        Image(systemName: icon)
                            .font(.system(size: 16))
                            .foregroundColor(projectColor)
                            .frame(width: 36, height: 36)
                            .background(projectColor.opacity(0.15))
                            .cornerRadius(8)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(name.isEmpty ? "New Project" : name)
                                .font(.system(size: 14, weight: .medium))

                            Text("0 chats")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    .padding(14)
                    .background(Color(NSColor.controlBackgroundColor))
                    .cornerRadius(10)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.gray.opacity(0.15), lineWidth: 1)
                    )
                }
            }
            .padding(24)

            Spacer()
        }
        .frame(width: 420, height: 380)
        .onAppear {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) {
                appearAnimation = true
            }
        }
    }
}
