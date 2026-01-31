//
//  ChatSettingsView.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 9/8/25.
//

import SwiftUI

struct ChatSettingsView: View {
    let chat: Chat
    @ObservedObject var chatManager: ChatManager
    @ObservedObject var modelManager: ModelManager
    @ObservedObject var apiManager: APIManager
    @Environment(\.dismiss) var dismiss

    @State private var selectedModelName: String = ""
    @State private var systemPrompt: String = ""
    @State private var temperature: Double = 0.7
    @State private var topP: Double = 0.95
    @State private var topK: Int = 40
    @State private var repeatPenalty: Double = 1.1
    @State private var seed: String = ""
    @State private var maxTokens: Int = 2048
    @State private var numCtx: Int = 8192
    @State private var showingResetConfirmation = false
    @State private var hasUnsavedChanges = false

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [.accentColor.opacity(0.2), .accentColor.opacity(0.1)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 36, height: 36)

                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 16))
                            .foregroundColor(.accentColor)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Chat Settings")
                            .font(.system(size: 16, weight: .semibold))

                        Text(chat.title)
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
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
                        saveSettings()
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!hasUnsavedChanges)
                }
            }
            .padding(20)
            .background(Color(NSColor.windowBackgroundColor))

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Model Selection Section
                    SettingsSection(icon: "cpu", title: "Model", color: .accentColor) {
                        VStack(alignment: .leading, spacing: 8) {
                            Picker("Model", selection: $selectedModelName) {
                                if apiManager.configuration.provider == .ollama {
                                    // Ollama: show local models from modelManager
                                    if modelManager.models.isEmpty {
                                        Text("No models available").tag("")
                                    } else {
                                        ForEach(modelManager.models) { model in
                                            HStack {
                                                Text(model.name)
                                                Spacer()
                                                Text(formatSize(model.size))
                                                    .foregroundColor(.secondary)
                                            }
                                            .tag(model.name)
                                        }
                                    }
                                } else {
                                    // External API: show models from APIProvider
                                    let providerModels = apiManager.configuration.provider.models
                                    if providerModels.isEmpty {
                                        Text("No models available").tag("")
                                    } else {
                                        ForEach(providerModels, id: \.self) { modelName in
                                            Text(modelName).tag(modelName)
                                        }
                                    }
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Text("Select which model to use for this chat")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }

                    // System Prompt Section
                    SettingsSection(icon: "text.bubble", title: "System Prompt", color: .blue) {
                        VStack(alignment: .leading, spacing: 8) {
                            TextEditor(text: $systemPrompt)
                                .font(.system(size: 13))
                                .frame(minHeight: 100)
                                .padding(10)
                                .background(Color(NSColor.controlBackgroundColor))
                                .cornerRadius(10)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(Color.gray.opacity(0.2), lineWidth: 1)
                                )

                            Text("Define how the assistant should behave in this chat")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }

                    // Sampling Parameters Section
                    SettingsSection(icon: "dial.medium", title: "Sampling Parameters", color: .purple) {
                        VStack(spacing: 16) {
                            EnhancedParameterSlider(
                                label: "Temperature",
                                value: $temperature,
                                range: 0...2,
                                step: 0.1,
                                format: "%.1f",
                                description: "Higher = more creative, lower = more focused",
                                icon: "thermometer.medium"
                            )

                            EnhancedParameterSlider(
                                label: "Top P",
                                value: $topP,
                                range: 0...1,
                                step: 0.05,
                                format: "%.2f",
                                description: "Nucleus sampling probability threshold",
                                icon: "chart.pie"
                            )

                            EnhancedNumberField(
                                label: "Top K",
                                value: $topK,
                                description: "Limit to top K tokens (0 = disabled)",
                                icon: "number"
                            )

                            EnhancedParameterSlider(
                                label: "Repeat Penalty",
                                value: $repeatPenalty,
                                range: 0.5...2,
                                step: 0.1,
                                format: "%.1f",
                                description: "Penalize repeated tokens",
                                icon: "arrow.triangle.2.circlepath"
                            )

                            EnhancedTextField(
                                label: "Seed",
                                value: $seed,
                                placeholder: "Random",
                                description: "Fixed seed for reproducibility",
                                icon: "leaf"
                            )
                        }
                    }

                    // Token Limits Section
                    SettingsSection(icon: "textformat.123", title: "Token Limits", color: .green) {
                        VStack(spacing: 16) {
                            EnhancedNumberField(
                                label: "Max Tokens",
                                value: $maxTokens,
                                description: "Maximum response length",
                                icon: "text.alignleft"
                            )

                            EnhancedNumberField(
                                label: "Context Window",
                                value: $numCtx,
                                description: "Total context size in tokens",
                                icon: "rectangle.stack"
                            )
                        }
                    }

                    // Reset Section
                    HStack {
                        Spacer()

                        Button(action: { showingResetConfirmation = true }) {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(size: 12))
                                Text("Reset to Defaults")
                                    .font(.system(size: 13))
                            }
                        }
                        .buttonStyle(.bordered)
                        .foregroundColor(.secondary)

                        Spacer()
                    }
                    .padding(.top, 8)
                }
                .padding(24)
            }
        }
        .frame(width: 560, height: 680)
        .onAppear {
            loadSettings()
            ensureValidModelSelection()
        }
        .onChange(of: modelManager.models) { _, _ in
            ensureValidModelSelection()
        }
        .onChange(of: apiManager.configuration.provider) { _, _ in
            ensureValidModelSelection()
        }
        .onChange(of: apiManager.configuration.selectedModel) { _, _ in
            ensureValidModelSelection()
        }
        .onChange(of: selectedModelName) { _, _ in hasUnsavedChanges = true }
        .onChange(of: systemPrompt) { _, _ in hasUnsavedChanges = true }
        .onChange(of: temperature) { _, _ in hasUnsavedChanges = true }
        .onChange(of: topP) { _, _ in hasUnsavedChanges = true }
        .onChange(of: topK) { _, _ in hasUnsavedChanges = true }
        .onChange(of: repeatPenalty) { _, _ in hasUnsavedChanges = true }
        .onChange(of: seed) { _, _ in hasUnsavedChanges = true }
        .onChange(of: maxTokens) { _, _ in hasUnsavedChanges = true }
        .onChange(of: numCtx) { _, _ in hasUnsavedChanges = true }
        .alert("Reset Settings", isPresented: $showingResetConfirmation) {
            Button("Cancel", role: .cancel) { }
            Button("Reset", role: .destructive) {
                resetToDefaults()
            }
        } message: {
            Text("This will reset all settings to their default values.")
        }
    }
    
    private func loadSettings() {
        selectedModelName = chat.model
        systemPrompt = chat.systemPrompt
        temperature = chat.settings.temperature
        topP = chat.settings.topP
        topK = chat.settings.topK
        repeatPenalty = chat.settings.repeatPenalty
        seed = chat.settings.seed.map(String.init) ?? ""
        maxTokens = chat.settings.maxTokens
        numCtx = chat.settings.numCtx
    }
    
    private func saveSettings() {
        var updatedChat = chat
        updatedChat.model = selectedModelName
        updatedChat.systemPrompt = systemPrompt
        updatedChat.settings = ChatSettings(
            temperature: temperature,
            topP: topP,
            topK: topK,
            repeatPenalty: repeatPenalty,
            seed: Int(seed),
            maxTokens: maxTokens,
            numCtx: numCtx
        )
        chatManager.updateChat(updatedChat)
    }

    private func formatSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        return formatter.string(fromByteCount: bytes)
    }

    private func ensureValidModelSelection() {
        let availableNames = currentAvailableModelNames()

        guard !availableNames.isEmpty else {
            if !selectedModelName.isEmpty {
                selectedModelName = ""
            }
            return
        }

        if availableNames.contains(selectedModelName) {
            return
        }

        if !chat.model.isEmpty, availableNames.contains(chat.model) {
            selectedModelName = chat.model
        } else if let preferredModel = apiManager.configuration.selectedModel,
                  availableNames.contains(preferredModel) {
            selectedModelName = preferredModel
        } else if let selectedLocalModel = modelManager.selectedModel?.name,
                  availableNames.contains(selectedLocalModel) {
            selectedModelName = selectedLocalModel
        } else if let fallback = availableNames.first {
            selectedModelName = fallback
        }
    }

    private func currentAvailableModelNames() -> [String] {
        if apiManager.configuration.provider == .ollama {
            return modelManager.models.map { $0.name }
        } else {
            return apiManager.configuration.provider.models
        }
    }
    
    private func resetToDefaults() {
        systemPrompt = ""
        temperature = 0.7
        topP = 0.95
        topK = 40
        repeatPenalty = 1.1
        seed = ""
        maxTokens = 2048
        numCtx = 8192
    }
}

// Settings section with icon header
struct SettingsSection<Content: View>: View {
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

// Enhanced parameter slider with description
struct EnhancedParameterSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: String
    let description: String
    let icon: String

    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)

                    Text(label)
                        .font(.system(size: 13, weight: .medium))
                }

                Spacer()

                Text(String(format: format, value))
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundColor(.accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.1))
                    .cornerRadius(4)
            }

            Slider(value: $value, in: range, step: step)
                .tint(.accentColor)

            Text(description)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isHovering ? Color.primary.opacity(0.03) : Color.clear)
        )
        .onHover { isHovering = $0 }
    }
}

// Enhanced number field
struct EnhancedNumberField: View {
    let label: String
    @Binding var value: Int
    let description: String
    let icon: String

    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)

                    Text(label)
                        .font(.system(size: 13, weight: .medium))
                }

                Spacer()

                TextField("", value: $value, format: .number)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .frame(width: 80)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color(NSColor.controlBackgroundColor))
                    .cornerRadius(6)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.gray.opacity(0.2), lineWidth: 1)
                    )
            }

            Text(description)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isHovering ? Color.primary.opacity(0.03) : Color.clear)
        )
        .onHover { isHovering = $0 }
    }
}

// Enhanced text field
struct EnhancedTextField: View {
    let label: String
    @Binding var value: String
    let placeholder: String
    let description: String
    let icon: String

    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)

                    Text(label)
                        .font(.system(size: 13, weight: .medium))
                }

                Spacer()

                TextField(placeholder, text: $value)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, design: .monospaced))
                    .frame(width: 100)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color(NSColor.controlBackgroundColor))
                    .cornerRadius(6)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.gray.opacity(0.2), lineWidth: 1)
                    )
            }

            Text(description)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isHovering ? Color.primary.opacity(0.03) : Color.clear)
        )
        .onHover { isHovering = $0 }
    }
}
