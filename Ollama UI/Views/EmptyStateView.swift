//
//  EmptyStateView.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 9/8/25.
//

import SwiftUI
import Combine

struct EmptyStateView: View {
    @ObservedObject var chatManager: ChatManager
    @ObservedObject var modelManager: ModelManager
    @ObservedObject var apiManager: APIManager
    @Binding var selectedChatId: UUID?
    @State private var messageText = ""
    @State private var composerHeight: CGFloat = 48
    @State private var contentOpacity: Double = 0
    @State private var showingModelPicker = false
    @State private var showingPromptLibrary = false
    @StateObject private var voiceInputManager = VoiceInputManager()
    @State private var isVoiceDictating = false
    @State private var voiceErrorMessage: String?
    @State private var isPushToTalkActive = false
    @State private var keyDownMonitor: Any?
    @State private var keyUpMonitor: Any?

    private let quickInsertPrompts: [String] = [
        "Summarize this interview transcript in a concise bullet list.",
        "Turn the notes below into an executive-ready project brief.",
        "Draft outreach emails for this list of leads and highlight next steps."
    ]

    private let quickActionChips: [QuickActionChip] = [
        .init(title: "Create slides", icon: "rectangle.split.3x1.fill"),
        .init(title: "Build website", icon: "globe"),
        .init(title: "Develop apps", icon: "chevron.left.forwardslash.chevron.right"),
        .init(title: "Design", icon: "pencil.and.outline"),
        .init(title: "More", icon: "ellipsis")
    ]

    // Get current model name for display
    private var currentModelName: String {
        let provider = apiManager.configuration.provider
        if provider == .ollama {
            return modelManager.selectedModel?.name.split(separator: ":").first.map(String.init) ?? "Select Model"
        } else {
            return apiManager.configuration.selectedModel ?? provider.models.first ?? provider.rawValue
        }
    }

    // Get cloud provider to show - use current if cloud, otherwise check for API key
    private var cloudProvider: APIProvider? {
        let provider = apiManager.configuration.provider
        if provider != .ollama {
            return provider
        }
        if
            let selectedModel = apiManager.configuration.selectedModel,
            let matchedProvider = APIProvider.provider(forModelName: selectedModel),
            let apiKey = apiManager.configuration.apiKey(for: matchedProvider),
            !apiKey.isEmpty {
            return matchedProvider
        }

        return apiManager.configuration.configuredProviders().first
    }

    // Get available models - always show local Ollama models + cloud models if API key configured
    private var availableModels: [ModelOption] {
        var allModels: [ModelOption] = []

        // Always add local Ollama models first
        allModels += modelManager.models.map { model in
            ModelOption(
                id: model.name,
                name: String(model.name.split(separator: ":").first ?? Substring(model.name)),
                detail: formatSize(model.size),
                isLocal: true,
                provider: nil
            )
        }

        // Add cloud provider models if API key is configured
        if let provider = cloudProvider {
            allModels += provider.models.map { name in
                ModelOption(id: name, name: name, detail: provider.rawValue, isLocal: false, provider: provider)
            }
        }

        return allModels
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top bar with model selector
            HStack {
                // Model dropdown button
                Button(action: { showingModelPicker.toggle() }) {
                    HStack(spacing: 6) {
                        Text(currentModelName)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(.primary)

                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color(NSColor.controlBackgroundColor))
                    )
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showingModelPicker, arrowEdge: .bottom) {
                    ModelPickerPopover(
                        models: availableModels,
                        selectedModelId: currentModelName,
                        onSelect: { model in
                            selectModel(model)
                            showingModelPicker = false
                        }
                    )
                }

                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)

            Spacer()

            // Centered content
            VStack(spacing: 24) {
                HStack(spacing: 12) {
                    Label("Free plan", systemImage: "lock")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            Capsule()
                                .fill(Color.secondary.opacity(0.15))
                        )

                    Button("Start free trial") {
                        chatManager.errorMessage = "Upgrade flow coming soon."
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .buttonStyle(.plain)
                    .foregroundColor(.accentColor)
                }
                .padding(.top, 8)

                // Main heading
                Text("What can I help with?")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundColor(.primary)

                VStack(spacing: 12) {
                    if voiceInputManager.mode == .recording {
                        VoiceRecorderView(
                            waveformLevels: voiceInputManager.waveformLevels,
                            elapsedText: voiceInputManager.formattedElapsed,
                            onCancel: voiceInputManager.cancelRecording,
                            onConfirm: voiceInputManager.finishRecording
                        )
                    } else if voiceInputManager.mode == .finalizing {
                        VoiceProcessingView()
                    } else {
                        VoiceIdleComposer(
                            messageText: $messageText,
                            composerHeight: $composerHeight,
                            onHeightChange: { composerHeight = $0 },
                            onSend: sendMessage
                        )
                    }

                    HStack {
                        HStack(spacing: 10) {
                            Menu {
                                Button("Open Prompt Library") {
                                    showingPromptLibrary = true
                                }
                                Divider()
                                ForEach(quickInsertPrompts, id: \.self) { prompt in
                                    Button(prompt) {
                                        messageText = prompt
                                    }
                                }
                            } label: {
                                CircleButton(icon: "plus")
                            }
                            .menuIndicator(.hidden)
                            .menuStyle(.borderlessButton)

                            Button(action: { showingPromptLibrary = true }) {
                                CircleButton(icon: "sparkles")
                            }
                            .buttonStyle(.plain)
                            .help("Browse prompt templates")
                        }

                        Spacer()

                        Group {
                            if voiceInputManager.mode == .idle {
                                IdleActionCluster(
                                    onVoiceTap: toggleVoiceInput,
                                    onSend: sendMessage,
                                    sendDisabled: isSendDisabled,
                                    sendBackground: sendButtonBackground
                                )
                            } else {
                                VoiceStatusBadge(mode: voiceInputManager.mode)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .background(
                    RoundedRectangle(cornerRadius: 32)
                        .fill(Color.white)
                        .shadow(color: Color.black.opacity(0.05), radius: 20, x: 0, y: 8)
                )
                .frame(maxWidth: 640)

                if !quickActionChips.isEmpty {
                    VStack(spacing: 12) {
                        HStack(spacing: 8) {
                            Image(systemName: "link")
                                .font(.system(size: 12, weight: .semibold))
                            Text("Connect your tools to Manus")
                                .font(.system(size: 12, weight: .semibold))
                            Spacer()
                        }
                        .foregroundColor(.secondary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(quickActionChips) { chip in
                                    Button {
                                        messageText = "Help me \(chip.title.lowercased())..."
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: chip.icon)
                                                .font(.system(size: 12, weight: .medium))
                                            Text(chip.title)
                                                .font(.system(size: 12, weight: .semibold))
                                        }
                                        .foregroundColor(.primary)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(
                                            Capsule()
                                                .fill(Color(NSColor.controlBackgroundColor))
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: 640)
                }
            }
            .opacity(contentOpacity)

            Spacer()

            // Footer
            HStack(spacing: 8) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 11))
                Text("Your conversations stay on your device")
                    .font(.system(size: 11))
            }
            .foregroundColor(.secondary.opacity(0.7))
            .padding(.bottom, 16)
            .opacity(contentOpacity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            withAnimation(.easeOut(duration: 0.4).delay(0.1)) {
                contentOpacity = 1.0
            }
            setupVoiceShortcutMonitors()
        }
        .onDisappear {
            cleanupVoiceShortcutMonitors()
        }
        .background(Color(NSColor.windowBackgroundColor))
        .sheet(isPresented: $showingPromptLibrary) {
            PromptLibraryView()
                .frame(minWidth: 800, minHeight: 600)
        }
        .alert("Voice Input Error", isPresented: .init(
            get: { voiceErrorMessage != nil },
            set: { if !$0 { voiceErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {
                voiceErrorMessage = nil
            }
        } message: {
            Text(voiceErrorMessage ?? "")
        }
        .onReceive(NotificationCenter.default.publisher(for: .usePromptTemplate)) { notification in
            if let prompt = notification.userInfo?["prompt"] as? String {
                messageText = prompt
            }
        }
        .onReceive(voiceInputManager.$transcript) { transcript in
            if isVoiceDictating {
                messageText = transcript
            }
        }
        .onReceive(voiceInputManager.$errorMessage.compactMap { $0 }) { message in
            voiceErrorMessage = message
        }
        .onChange(of: voiceInputManager.mode) { _, newValue in
            isVoiceDictating = voiceInputManager.isActive

            // Auto-submit if using push-to-talk and recording finished
            if newValue == .idle {
                messageText = voiceInputManager.transcript
                if isPushToTalkActive && !messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    isPushToTalkActive = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        sendMessage()
                    }
                } else {
                    isPushToTalkActive = false
                }
            }
        }
    }

    private func selectModel(_ model: ModelOption) {
        if model.isLocal {
            // Select Ollama model and switch provider to Ollama
            if let ollamaModel = modelManager.models.first(where: { $0.name == model.id }) {
                modelManager.selectedModel = ollamaModel
                // Switch provider to Ollama for local models
                if apiManager.configuration.provider != .ollama {
                    apiManager.configuration.provider = .ollama
                    apiManager.saveConfiguration()
                }
            }
        } else {
            // Select cloud API model and switch to cloud provider
            if let provider = model.provider {
                apiManager.configuration.provider = provider
            }
            apiManager.configuration.selectedModel = model.id
            apiManager.saveConfiguration()
        }
    }

    private func sendMessage() {
        guard voiceInputManager.mode == .idle else { return }
        let trimmed = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // Determine model to use
        let model: String
        let provider = apiManager.configuration.provider
        if provider == .ollama {
            model = modelManager.selectedModel?.name ?? ""
        } else {
            model = apiManager.configuration.selectedModel ?? provider.models.first ?? ""
        }

        guard !model.isEmpty else {
            chatManager.errorMessage = "Please select a model first"
            return
        }

        // Create chat and send message
        let chat = chatManager.createNewChat(model: model)
        selectedChatId = chat.id

        let content = messageText
        messageText = ""

        Task {
            await chatManager.sendMessage(to: chat, content: content)
        }
    }

    private func formatSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        return formatter.string(fromByteCount: bytes)
    }

    private func toggleVoiceInput() {
        if voiceInputManager.isActive {
            voiceInputManager.cancelRecording()
        } else {
            voiceInputManager.startRecording()
        }
    }

    private func setupVoiceShortcutMonitors() {
        // Clean up any existing monitors first to prevent memory leaks
        cleanupVoiceShortcutMonitors()

        // Capture references to avoid SwiftUI struct capture issues
        let voiceManager = voiceInputManager

        // Monitor for Cmd+Shift+A key down to start recording
        keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [self] event in
            // Check for Cmd+Shift+A (keyCode 0 is 'A')
            if event.keyCode == 0 &&
               event.modifierFlags.contains(.command) &&
               event.modifierFlags.contains(.shift) &&
               !event.isARepeat {
                // Prevent recording if already active
                if !voiceManager.isActive {
                    // Stop any ongoing generation - user wants to interrupt
                    if chatManager.isLoading {
                        chatManager.stopGeneration()
                    }
                    isPushToTalkActive = true
                    voiceManager.startRecording()
                }
                return nil // Consume the event
            }
            return event
        }

        // Monitor for key up OR modifier release to finish recording
        keyUpMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyUp, .flagsChanged]) { [self] event in
            guard isPushToTalkActive else { return event }

            // Check for A key release (keyCode 0) or modifier keys released
            let shouldStop = event.keyCode == 0 || // A released
                (event.type == .flagsChanged &&
                 (!event.modifierFlags.contains(.command) || !event.modifierFlags.contains(.shift)))

            if shouldStop {
                if voiceManager.mode == .recording {
                    voiceManager.finishRecording()
                } else if voiceManager.mode == .idle {
                    // Recording never started or already finished
                    isPushToTalkActive = false
                }
                return nil // Consume the event
            }
            return event
        }
    }

    private func cleanupVoiceShortcutMonitors() {
        if let monitor = keyDownMonitor {
            NSEvent.removeMonitor(monitor)
            keyDownMonitor = nil
        }
        if let monitor = keyUpMonitor {
            NSEvent.removeMonitor(monitor)
            keyUpMonitor = nil
        }
    }

    private var isSendDisabled: Bool {
        messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || voiceInputManager.mode != .idle
    }

    private var sendButtonBackground: Color {
        isSendDisabled ? Color.secondary.opacity(0.3) : Color.accentColor
    }
}

private struct CircleButton: View {
    let icon: String
    var foreground: Color = .secondary
    var background: Color = Color.secondary.opacity(0.12)

    var body: some View {
        ZStack {
            Circle()
                .fill(background)
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(foreground)
        }
        .frame(width: 36, height: 36)
    }
}

struct VoiceRecorderView: View {
    let waveformLevels: [CGFloat]
    let elapsedText: String
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 12) {
                RecordingWaveformView(levels: waveformLevels, dotColor: Color.blue)
                    .frame(height: 12)

                Spacer()

                Text(elapsedText)
                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                    .foregroundColor(.secondary)
            }

            HStack(alignment: .center, spacing: 18) {
                HStack(spacing: 10) {
                    MinimalActionButton(icon: "plus", style: .secondary)
                    MinimalActionButton(icon: "sparkles", style: .secondary)
                }

                Spacer()

                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 13, weight: .medium))
                    Text("Listening…")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundColor(.secondary)

                HStack(spacing: 8) {
                    MinimalActionButton(icon: "xmark", style: .outlined, action: onCancel)
                    MinimalActionButton(icon: "checkmark", style: .accent, action: onConfirm)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 22)
        .background(
            RoundedRectangle(cornerRadius: 28)
                .fill(Color.white)
                .overlay(
                    RoundedRectangle(cornerRadius: 28)
                        .stroke(Color.black.opacity(0.05), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.07), radius: 18, x: 0, y: 12)
        )
    }
}

struct VoiceProcessingView: View {
    var body: some View {
        VStack(spacing: 20) {
            ProgressView()
                .scaleEffect(1.2)

            Text("Transcribing voice input…")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
        .background(
            RoundedRectangle(cornerRadius: 28)
                .fill(Color.white)
                .shadow(color: Color.black.opacity(0.06), radius: 15, x: 0, y: 8)
        )
    }
}

struct RecordingWaveformView: View {
    let levels: [CGFloat]
    var dotColor: Color = Color.blue
    var barWidth: CGFloat = 4
    var spacing: CGFloat = 10

    var body: some View {
        GeometryReader { geometry in
            let dotCount = Int(geometry.size.width / spacing)
            let normalized = Array(levels.suffix(dotCount))

            HStack(spacing: spacing - barWidth) {
                ForEach(0..<dotCount, id: \.self) { index in
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    dotColor.opacity(0.85),
                                    dotColor.opacity(0.4)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(
                            width: barWidth,
                            height: barHeight(for: index, normalized: normalized, containerHeight: geometry.size.height)
                        )
                        .animation(.easeInOut(duration: 0.2), value: normalized)
                }
            }
        }
    }

    private func barHeight(for index: Int, normalized: [CGFloat], containerHeight: CGFloat) -> CGFloat {
        guard !normalized.isEmpty else { return containerHeight * 0.35 }
        let safeIndex = normalized.indices.contains(index) ? index : normalized.endIndex - 1
        let value = normalized[safeIndex]
        return max(containerHeight * 0.2, min(containerHeight, value * containerHeight))
    }
}

private struct MinimalActionButton: View {
    enum Style {
        case secondary
        case outlined
        case accent
    }

    let icon: String
    var style: Style = .secondary
    var action: () -> Void = {}

    private var colors: (Color, Color) {
        switch style {
        case .secondary:
            return (Color.white, Color.secondary.opacity(0.7))
        case .outlined:
            return (Color.white, Color.primary)
        case .accent:
            return (Color.accentColor, Color.white)
        }
    }

    private var overlay: some View {
        Group {
            if style == .outlined || style == .secondary {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.black.opacity(0.08), lineWidth: 1)
            }
        }
    }

    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 14)
                .fill(colors.0)
                .frame(width: 44, height: 44)
                .overlay(overlay)
                .overlay(
                    Image(systemName: icon)
                        .font(.system(size: icon == "checkmark" ? 17 : 15, weight: .semibold))
                        .foregroundColor(colors.1)
                )
        }
        .buttonStyle(.plain)
    }
}

struct CompactVoiceRecorderView: View {
    let waveformLevels: [CGFloat]
    let elapsedText: String
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                RecordingWaveformView(
                    levels: waveformLevels,
                    dotColor: Color.gray.opacity(0.5),
                    barWidth: 2.5,
                    spacing: 7
                )
                .frame(height: 6)

                Spacer()

                Text(elapsedText)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundColor(.secondary)
            }

            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    MinimalActionButton(icon: "plus", style: .secondary)
                    MinimalActionButton(icon: "sparkles", style: .secondary)
                }

                Spacer()

                HStack(spacing: 8) {
                    MinimalActionButton(icon: "xmark", style: .outlined, action: onCancel)
                    MinimalActionButton(icon: "checkmark", style: .accent, action: onConfirm)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.white)
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color.black.opacity(0.05), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 3)
        )
    }
}

struct CompactVoiceProcessingView: View {
    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("Transcribing voice input…")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.white)
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color.black.opacity(0.05), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.05), radius: 6, x: 0, y: 3)
        )
    }
}

struct VoiceStatusBadge: View {
    let mode: VoiceInputManager.Mode

    var body: some View {
        HStack(spacing: 6) {
            if mode == .recording {
                Image(systemName: "waveform")
                    .foregroundColor(.accentColor)
                Text("Listening…")
            } else {
                ProgressView()
                    .scaleEffect(0.8)
                Text("Transcribing…")
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(Color(NSColor.controlBackgroundColor))
        )
    }
}

private struct VoiceIdleComposer: View {
    @Binding var messageText: String
    @Binding var composerHeight: CGFloat
    let onHeightChange: (CGFloat) -> Void
    let onSend: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            RobustTextEditor(
                text: $messageText,
                onSend: onSend,
                onImagePaste: nil,
                isEnabled: true,
                autoFocus: true,
                minHeight: 48,
                maxHeight: 170,
                onHeightChange: onHeightChange
            )
            .frame(height: composerHeight)
            .padding(.horizontal, 4)

            if messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Assign a task or ask anything")
                    .font(.system(size: 15))
                    .foregroundColor(.secondary)
                    .padding(.top, 12)
                    .padding(.leading, 12)
                    .allowsHitTesting(false)
            }
        }
    }
}

private struct IdleActionCluster: View {
    let onVoiceTap: () -> Void
    let onSend: () -> Void
    let sendDisabled: Bool
    let sendBackground: Color

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onVoiceTap) {
                CircleButton(
                    icon: "mic.fill",
                    foreground: .white,
                    background: Color.accentColor
                )
            }
            .buttonStyle(.plain)
            .help("Start voice input")

            Button(action: onSend) {
                CircleButton(
                    icon: "arrow.up.circle.fill",
                    foreground: .white,
                    background: sendBackground
                )
            }
            .buttonStyle(.plain)
            .disabled(sendDisabled)
        }
    }
}

private struct QuickActionChip: Identifiable {
    let id = UUID()
    let title: String
    let icon: String
}

// Model option for picker
struct ModelOption: Identifiable {
    let id: String
    let name: String
    let detail: String
    let isLocal: Bool
    let provider: APIProvider?
}

// Model picker popover
struct ModelPickerPopover: View {
    let models: [ModelOption]
    let selectedModelId: String
    let onSelect: (ModelOption) -> Void
    @State private var searchText = ""

    private var filteredModels: [ModelOption] {
        if searchText.isEmpty {
            return models
        }
        return models.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    private var localModels: [ModelOption] {
        filteredModels.filter { $0.isLocal }
    }

    private var cloudModels: [ModelOption] {
        filteredModels.filter { !$0.isLocal }
    }

    private var cloudSectionTitle: String {
        cloudModels.first?.provider?.rawValue ?? "Cloud API"
    }

    var body: some View {
        VStack(spacing: 0) {
            // Search field
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)

                TextField("Search models", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
            }
            .padding(10)
            .background(Color(NSColor.controlBackgroundColor))

            Divider()

            // Model list
            ScrollView {
                LazyVStack(spacing: 0) {
                    // Local models section
                    if !localModels.isEmpty {
                        HStack {
                            Image(systemName: "cpu")
                                .font(.system(size: 10))
                            Text("Local (Ollama)")
                                .font(.system(size: 11, weight: .medium))
                            Spacer()
                        }
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)

                        ForEach(localModels) { model in
                            ModelPickerRow(
                                model: model,
                                isSelected: model.name == selectedModelId || model.id == selectedModelId
                            ) {
                                onSelect(model)
                            }
                        }
                    }

                    // Cloud models section
                    if !cloudModels.isEmpty {
                        if !localModels.isEmpty {
                            Divider()
                                .padding(.vertical, 4)
                        }

                        HStack {
                            Image(systemName: "cloud")
                                .font(.system(size: 10))
                            Text(cloudSectionTitle)
                                .font(.system(size: 11, weight: .medium))
                            Spacer()
                        }
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)

                        ForEach(cloudModels) { model in
                            ModelPickerRow(
                                model: model,
                                isSelected: model.name == selectedModelId || model.id == selectedModelId
                            ) {
                                onSelect(model)
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 350)
        }
        .frame(width: 280)
    }
}

struct ModelPickerRow: View {
    let model: ModelOption
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                // Model icon
                Image(systemName: model.isLocal ? "cpu" : "cloud")
                    .font(.system(size: 12))
                    .foregroundColor(model.isLocal ? .blue : .purple)
                    .frame(width: 20)

                // Model info
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.primary)

                    Text(model.detail)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }

                Spacer()

                // Selected indicator
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(isHovering ? Color.accentColor.opacity(0.1) : Color.clear)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}
