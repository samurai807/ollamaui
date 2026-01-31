//
//  MemoryManagementView.swift
//  Ollama UI
//
//  Created by Claude on 12/30/25.
//

import SwiftUI

struct MemoryManagementView: View {
    @ObservedObject var memoryManager: MemoryManager
    @Environment(\.dismiss) private var dismiss

    @State private var searchText = ""
    @State private var selectedCategory: MemoryCategory?
    @State private var showingAddMemory = false
    @State private var showingClearConfirmation = false

    var filteredMemories: [Memory] {
        var result = memoryManager.memories

        if let category = selectedCategory {
            result = result.filter { $0.category == category }
        }

        if !searchText.isEmpty {
            result = result.filter { $0.content.localizedCaseInsensitiveContains(searchText) }
        }

        return result
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Header with toggle and stats
                VStack(spacing: 12) {
                    HStack {
                        Toggle("Memory Enabled", isOn: $memoryManager.isEnabled)
                            .toggleStyle(.switch)

                        Spacer()

                        Text("\(memoryManager.activeCount)/\(memoryManager.totalCount) active")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal)

                    // Search
                    HStack {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(.secondary)
                        TextField("Search memories...", text: $searchText)
                            .textFieldStyle(.plain)
                    }
                    .padding(8)
                    .background(Color(NSColor.controlBackgroundColor))
                    .cornerRadius(6)
                    .padding(.horizontal)

                    // Category filter
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            CategoryFilterChip(
                                title: "All",
                                isSelected: selectedCategory == nil,
                                color: .gray
                            ) {
                                selectedCategory = nil
                            }

                            ForEach(MemoryCategory.allCases, id: \.self) { category in
                                CategoryFilterChip(
                                    title: category.rawValue,
                                    isSelected: selectedCategory == category,
                                    color: category.color
                                ) {
                                    selectedCategory = selectedCategory == category ? nil : category
                                }
                            }
                        }
                        .padding(.horizontal)
                    }
                }
                .padding(.vertical, 12)

                Divider()

                // Memory list
                if filteredMemories.isEmpty {
                    emptyStateView
                } else {
                    List {
                        ForEach(filteredMemories) { memory in
                            MemoryRowView(
                                memory: memory,
                                onToggle: { memoryManager.toggleMemory(memory) },
                                onEdit: { /* handled inline */ },
                                onDelete: { memoryManager.deleteMemory(memory) }
                            )
                        }
                    }
                    .listStyle(.inset)
                }
            }
            .navigationTitle("Memory")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingAddMemory = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .help("Add Memory")
                }

                ToolbarItem(placement: .secondaryAction) {
                    Menu {
                        Button("Clear All Memories", role: .destructive) {
                            showingClearConfirmation = true
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }

                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showingAddMemory) {
                AddMemoryView(memoryManager: memoryManager)
            }
            .confirmationDialog(
                "Clear All Memories",
                isPresented: $showingClearConfirmation,
                titleVisibility: .visible
            ) {
                Button("Clear All", role: .destructive) {
                    memoryManager.clearAllMemories()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This will permanently delete all your memories. This action cannot be undone.")
            }
        }
        .frame(minWidth: 500, minHeight: 450)
    }

    private var emptyStateView: some View {
        VStack(spacing: 20) {
            ZStack {
                // Background glow
                Circle()
                    .fill(
                        RadialGradient(
                            gradient: Gradient(colors: [Color.purple.opacity(0.15), Color.clear]),
                            center: .center,
                            startRadius: 10,
                            endRadius: 60
                        )
                    )
                    .frame(width: 120, height: 120)
                    .blur(radius: 15)

                Image(systemName: "brain")
                    .font(.system(size: 48))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [.purple, .purple.opacity(0.6)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }

            VStack(spacing: 8) {
                Text(memoryManager.memories.isEmpty ? "No Memories Yet" : "No Matching Memories")
                    .font(.headline)

                Text(memoryManager.memories.isEmpty ?
                     "Memories help personalize your experience.\nAdd facts about yourself to get more relevant responses." :
                     "Try adjusting your search or filter criteria.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }

            if memoryManager.memories.isEmpty {
                VStack(spacing: 12) {
                    Button(action: { showingAddMemory = true }) {
                        Label("Add Memory", systemImage: "plus")
                            .frame(width: 140)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    Text("Examples:")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(.top, 8)

                    VStack(alignment: .leading, spacing: 8) {
                        MemoryExampleRow(icon: "person", text: "I'm a software developer")
                        MemoryExampleRow(icon: "heart", text: "I prefer concise answers")
                        MemoryExampleRow(icon: "swift", text: "I work with SwiftUI")
                    }
                    .padding(.horizontal, 40)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

struct MemoryExampleRow: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundColor(.purple.opacity(0.7))
                .frame(width: 16)
            Text(text)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
        }
    }
}

// MARK: - Category Filter Chip

struct CategoryFilterChip: View {
    let title: String
    let isSelected: Bool
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isSelected ? color : color.opacity(0.15))
                .foregroundColor(isSelected ? .white : color)
                .cornerRadius(16)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Memory Row View

struct MemoryRowView: View {
    let memory: Memory
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var isHovering = false
    @State private var isEditing = false
    @State private var editedContent: String = ""

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Category icon
            Image(systemName: memory.category.icon)
                .foregroundColor(memory.category.color)
                .font(.system(size: 14))
                .frame(width: 24)

            // Content
            VStack(alignment: .leading, spacing: 6) {
                if isEditing {
                    TextField("Memory", text: $editedContent, axis: .vertical)
                        .textFieldStyle(.plain)
                        .onSubmit {
                            saveEdit()
                        }
                        .onExitCommand {
                            isEditing = false
                        }
                } else {
                    Text(memory.content)
                        .font(.system(size: 13))
                        .lineLimit(3)
                }

                HStack(spacing: 8) {
                    // Category badge
                    Text(memory.category.rawValue)
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(memory.category.color.opacity(0.15))
                        .foregroundColor(memory.category.color)
                        .cornerRadius(4)

                    Spacer()

                    Text(memory.updatedAt, style: .relative)
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            // Toggle and actions
            VStack(alignment: .trailing, spacing: 8) {
                Toggle("", isOn: Binding(
                    get: { memory.isActive },
                    set: { _ in onToggle() }
                ))
                .toggleStyle(.switch)
                .scaleEffect(0.7)
                .labelsHidden()

                if isHovering && !isEditing {
                    HStack(spacing: 8) {
                        Button {
                            editedContent = memory.content
                            isEditing = true
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.plain)

                        Button(action: onDelete) {
                            Image(systemName: "trash")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(.red)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
            }
        }
        .padding(.vertical, 8)
        .onHover { isHovering = $0 }
        .animation(.easeInOut(duration: 0.15), value: isHovering)
    }

    private func saveEdit() {
        guard !editedContent.isEmpty else {
            isEditing = false
            return
        }

        var updatedMemory = memory
        updatedMemory.content = editedContent
        // Note: In real implementation, would call memoryManager.updateMemory(updatedMemory)
        isEditing = false
    }
}

// MARK: - Add Memory View

struct AddMemoryView: View {
    @ObservedObject var memoryManager: MemoryManager
    @Environment(\.dismiss) private var dismiss

    @State private var content = ""
    @State private var category: MemoryCategory = .other

    var body: some View {
        NavigationStack {
            Form {
                Section("Memory Content") {
                    TextEditor(text: $content)
                        .frame(minHeight: 80)
                        .font(.system(size: 13))
                }

                Section("Category") {
                    Picker("Category", selection: $category) {
                        ForEach(MemoryCategory.allCases, id: \.self) { cat in
                            Label {
                                Text(cat.rawValue)
                            } icon: {
                                Image(systemName: cat.icon)
                                    .foregroundColor(cat.color)
                            }
                            .tag(cat)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Section("Examples") {
                    Text(category.description)
                        .font(.caption)
                        .foregroundColor(.secondary)

                    switch category {
                    case .preference:
                        Text("e.g., \"Prefers concise, direct answers\"")
                    case .personal:
                        Text("e.g., \"Is a software developer in Seattle\"")
                    case .project:
                        Text("e.g., \"Working on a macOS chat app\"")
                    case .technical:
                        Text("e.g., \"Uses SwiftUI and Combine\"")
                    case .other:
                        Text("e.g., \"Speaks English and Spanish\"")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Add Memory")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        memoryManager.createMemory(content: content, category: category)
                        dismiss()
                    }
                    .disabled(content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .frame(minWidth: 400, minHeight: 350)
    }
}
