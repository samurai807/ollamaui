//
//  ComposerView.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 9/8/25.
//

import SwiftUI
import UniformTypeIdentifiers
import Combine

struct ComposerView: View {
    @Binding var text: String
    let isLoading: Bool
    let onSend: () -> Void
    let onStop: () -> Void
    let onRegenerate: () -> Void
    let onAttachmentAdd: ((MediaAttachment) -> Void)?
    let onVoiceComplete: ((String, Bool) -> Void)?  // (transcript, shouldAutoSend)

    @FocusState private var isFocused: Bool
    @StateObject private var mediaProcessor = MediaProcessor()
    @State private var attachments: [MediaAttachment] = []
    @State private var showingFilePicker = false
    @State private var isDragActive = false
    @State private var isHoveringAttach = false
    @State private var isHoveringSend = false
    @State private var isHoveringStop = false
    @State private var isHoveringRegenerate = false
    @State private var sendButtonScale: CGFloat = 1.0
    @StateObject private var voiceInputManager = VoiceInputManager()
    @State private var voiceErrorMessage: String?
    @State private var isPushToTalkActive = false
    @State private var isProcessingVoiceForContext = false  // Prevents transcript updates from overwriting processed content
    @State private var keyDownMonitor: Any?
    @State private var keyUpMonitor: Any?

    private var canSend: Bool {
        guard voiceInputManager.mode == .idle else { return false }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
    }

    init(
        text: Binding<String>,
        isLoading: Bool,
        onSend: @escaping () -> Void,
        onStop: @escaping () -> Void,
        onRegenerate: @escaping () -> Void,
        onAttachmentAdd: ((MediaAttachment) -> Void)? = nil,
        onVoiceComplete: ((String, Bool) -> Void)? = nil
    ) {
        self._text = text
        self.isLoading = isLoading
        self.onSend = onSend
        self.onStop = onStop
        self.onRegenerate = onRegenerate
        self.onAttachmentAdd = onAttachmentAdd
        self.onVoiceComplete = onVoiceComplete
    }
    
    var body: some View {
        VStack(spacing: 0) {
            // Attachments section
            if !attachments.isEmpty {
                AttachmentsPreviewView(
                    attachments: attachments,
                    onRemove: removeAttachment
                )
                .padding(.horizontal, 20)
                .padding(.top, 12)
            }
            HStack(alignment: .bottom, spacing: 12) {
                composerInputArea
                actionButtons
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            
            HStack(spacing: 16) {
                // Keyboard shortcuts hint
                HStack(spacing: 8) {
                    KeyboardHint(key: "↵", label: "send")
                    KeyboardHint(key: "⇧↵", label: "new line")
                    KeyboardHint(key: "⌘V", label: "paste image")
                    KeyboardHint(key: "⌘⇧A", label: "hold to talk")
                }

                Spacer()

                HStack(spacing: 12) {
                    if !attachments.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "paperclip")
                                .font(.system(size: 10))
                            Text("\(attachments.count) file\(attachments.count == 1 ? "" : "s")")
                                .font(.system(size: 10, weight: .medium))
                        }
                        .foregroundColor(.accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.1))
                        .cornerRadius(4)
                        .transition(.scale.combined(with: .opacity))
                    }

                    if !text.isEmpty {
                        Text("\(text.count)")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
            .animation(.easeInOut(duration: 0.2), value: attachments.count)
            .animation(.easeInOut(duration: 0.15), value: text.isEmpty)
        }
        .onAppear {
            isFocused = true
            setupVoiceShortcutMonitors()
        }
        .onDisappear {
            cleanupVoiceShortcutMonitors()
        }
        .onReceive(voiceInputManager.$transcript) { transcript in
            // Only update text during active recording, NOT when processing for context
            if voiceInputManager.isActive && !isProcessingVoiceForContext {
                text = transcript
            }
        }
        .onReceive(voiceInputManager.$errorMessage.compactMap { $0 }) { message in
            voiceErrorMessage = message
        }
        .onChange(of: voiceInputManager.mode) { _, newValue in
            if newValue == .idle {
                let transcript = voiceInputManager.transcript

                print("[ComposerView] Voice finished, transcript: '\(transcript)', hasCallback: \(onVoiceComplete != nil)")

                // Always process voice through the callback when available
                // The callback will handle browser context injection for agent mode
                if let onVoiceComplete, !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    isProcessingVoiceForContext = true  // Mark that we're processing - prevents transcript updates

                    if isPushToTalkActive {
                        // Push-to-talk: callback handles sending immediately
                        isPushToTalkActive = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                            print("[ComposerView] Calling voice complete (auto-send)")
                            onVoiceComplete(transcript, true)  // true = auto-send
                            isProcessingVoiceForContext = false
                        }
                    } else {
                        // Regular voice: callback processes and returns text for composer
                        isPushToTalkActive = false
                        print("[ComposerView] Calling voice complete (manual send)")
                        onVoiceComplete(transcript, false)  // false = just get processed content
                        // Clear the flag after async processing completes (0.5s should be enough)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            isProcessingVoiceForContext = false
                        }
                    }
                } else {
                    // Fallback: just put text in composer
                    isPushToTalkActive = false
                    text = transcript
                }
            }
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
        .fileImporter(
            isPresented: $showingFilePicker,
            allowedContentTypes: [
                .image, .pdf, .plainText, .audio, .video,
                .zip, .data, .content
            ],
            allowsMultipleSelection: true
        ) { result in
            handleFileSelection(result)
        }
        .onDrop(of: [.fileURL], isTargeted: $isDragActive) { providers in
            handleFileDrop(providers)
        }
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(isDragActive ? Color.accentColor.opacity(0.08) : Color.clear)
                .animation(.easeInOut(duration: 0.2), value: isDragActive)
        )
        .overlay(
            Group {
                if isDragActive {
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 4]))
                        .background(
                            VStack(spacing: 8) {
                                Image(systemName: "arrow.down.doc.fill")
                                    .font(.system(size: 32))
                                    .foregroundColor(.accentColor)

                                Text("Drop files to attach")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundColor(.accentColor)

                                Text("Images, PDFs, and more")
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color.accentColor.opacity(0.03))
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: isDragActive)
        )
    }
    
    @ViewBuilder
    private var actionButtons: some View {
        HStack(alignment: .center, spacing: 8) {
            if voiceInputManager.mode == .idle {
                Button(action: {
                    showingFilePicker = true
                }) {
                    ZStack {
                        Circle()
                            .fill(isHoveringAttach ? Color.accentColor.opacity(0.12) : Color.clear)
                            .frame(width: 36, height: 36)

                        Image(systemName: "paperclip")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(isHoveringAttach ? .accentColor : .secondary)
                    }
                    .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .help("Attach files (images, PDFs, etc.)")
                .scaleEffect(isHoveringAttach ? 1.08 : 1.0)
                .onHover { hovering in
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                        isHoveringAttach = hovering
                    }
                }

                if isLoading {
                    Button(action: onStop) {
                        ZStack {
                            Circle()
                                .fill(Color.red.opacity(0.15))
                                .frame(width: 36, height: 36)

                            Image(systemName: "stop.circle.fill")
                                .font(.system(size: 24))
                                .foregroundColor(.red)
                        }
                        .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .help("Stop generation")
                    .scaleEffect(isHoveringStop ? 1.1 : 1.0)
                    .onHover { hovering in
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                            isHoveringStop = hovering
                        }
                    }
                } else {
                    Button(action: {
                        withAnimation(.spring(response: 0.15, dampingFraction: 0.5)) {
                            sendButtonScale = 0.85
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                            withAnimation(.spring(response: 0.2, dampingFraction: 0.6)) {
                                sendButtonScale = 1.0
                            }
                        }
                        onSend()
                    }) {
                        ZStack(alignment: .topTrailing) {
                            ZStack {
                                Circle()
                                    .fill(
                                        canSend
                                        ? LinearGradient(
                                            colors: [.accentColor, .accentColor.opacity(0.8)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                        : LinearGradient(
                                            colors: [Color.gray.opacity(0.3), Color.gray.opacity(0.2)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 36, height: 36)
                                    .shadow(color: canSend ? Color.accentColor.opacity(0.3) : Color.clear, radius: 4, x: 0, y: 2)

                                Image(systemName: "arrow.up")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundColor(.white)
                            }
                            .frame(width: 36, height: 36)

                            if !attachments.isEmpty {
                                Text("\(attachments.count)")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 16, height: 16)
                                    .background(
                                        Circle()
                                            .fill(Color.orange)
                                            .shadow(color: Color.orange.opacity(0.4), radius: 2, x: 0, y: 1)
                                    )
                                    .offset(x: 6, y: -6)
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .scaleEffect(sendButtonScale * (isHoveringSend ? 1.08 : 1.0))
                    .help(canSend ? "Send message" : "Type a message to send")
                    .onHover { hovering in
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                            isHoveringSend = hovering
                        }
                    }

                    Button(action: onRegenerate) {
                        ZStack {
                            Circle()
                                .fill(isHoveringRegenerate ? Color.secondary.opacity(0.12) : Color.clear)
                                .frame(width: 36, height: 36)

                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundColor(isHoveringRegenerate ? .accentColor : .secondary)
                        }
                        .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .help("Regenerate last response")
                    .scaleEffect(isHoveringRegenerate ? 1.1 : 1.0)
                    .onHover { hovering in
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                            isHoveringRegenerate = hovering
                        }
                    }
                }

                Button(action: toggleVoiceInput) {
                    ZStack {
                        Circle()
                            .fill(Color.accentColor.opacity(0.15))
                            .frame(width: 36, height: 36)

                        Image(systemName: "mic.fill")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(.accentColor)
                    }
                    .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .help("Record voice input")
            } else {
                VoiceStatusBadge(mode: voiceInputManager.mode)
            }
        }
    }

    @ViewBuilder
    private var composerInputArea: some View {
        switch voiceInputManager.mode {
        case .recording:
            CompactVoiceRecorderView(
                waveformLevels: voiceInputManager.waveformLevels,
                elapsedText: voiceInputManager.formattedElapsed,
                onCancel: voiceInputManager.cancelRecording,
                onConfirm: voiceInputManager.finishRecording
            )
            .frame(maxWidth: .infinity)
        case .finalizing:
            CompactVoiceProcessingView()
                .frame(maxWidth: .infinity)
        case .idle:
            RobustTextEditor(
                text: $text,
                onSend: onSend,
                onImagePaste: handleImagePaste,
                isEnabled: !isLoading
            )
            .frame(minHeight: 44, maxHeight: 120)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(
                        isFocused ? Color.accentColor.opacity(0.5) : Color.gray.opacity(0.25),
                        lineWidth: isFocused ? 2 : 1
                    )
            )
            .shadow(color: isFocused ? Color.accentColor.opacity(0.1) : Color.clear, radius: 4, x: 0, y: 2)
            .animation(.easeInOut(duration: 0.2), value: isFocused)
        }
    }
    
    private func handleFileSelection(_ result: Result<[URL], Error>) {
        print("📎 handleFileSelection called")
        switch result {
        case .success(let urls):
            print("📎 Selected \(urls.count) files: \(urls)")
            processFiles(urls)
        case .failure(let error):
            print("📎 File selection error: \(error)")
        }
    }
    
    private func handleFileDrop(_ providers: [NSItemProvider]) -> Bool {
        let group = DispatchGroup()
        var urls: [URL] = []
        
        for provider in providers {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, error in
                defer { group.leave() }
                if let url = url {
                    urls.append(url)
                }
            }
        }
        
        group.notify(queue: .main) {
            processFiles(urls)
        }
        
        return true
    }
    
    private func processFiles(_ urls: [URL]) {
        print("📎 processFiles called with \(urls.count) URLs")
        for url in urls {
            print("📎 Processing URL: \(url)")

            // Start accessing security-scoped resource (required for sandboxed apps)
            let didStartAccess = url.startAccessingSecurityScopedResource()
            print("📎 Started security-scoped access: \(didStartAccess)")

            Task {
                defer {
                    if didStartAccess {
                        url.stopAccessingSecurityScopedResource()
                        print("📎 Stopped security-scoped access for: \(url.lastPathComponent)")
                    }
                }

                do {
                    // Copy file to temp directory to avoid sandbox issues
                    let tempDir = FileManager.default.temporaryDirectory
                    let tempURL = tempDir.appendingPathComponent(url.lastPathComponent)

                    // Remove existing temp file if it exists
                    if FileManager.default.fileExists(atPath: tempURL.path) {
                        try FileManager.default.removeItem(at: tempURL)
                    }

                    // Copy file to temp location
                    try FileManager.default.copyItem(at: url, to: tempURL)
                    print("📎 Copied file to temp: \(tempURL)")

                    let attachment = try await mediaProcessor.processFile(
                        at: tempURL,
                        for: UUID()
                    )
                    await MainActor.run {
                        print("📎 Attachment created: \(attachment.fileName), type: \(attachment.type)")
                        attachments.append(attachment)
                        print("📎 Attachments count now: \(attachments.count)")
                        onAttachmentAdd?(attachment)
                    }
                } catch {
                    print("📎 Failed to process file: \(error)")
                }
            }
        }
    }
    
    private func removeAttachment(_ attachment: MediaAttachment) {
        attachments.removeAll { $0.id == attachment.id }
    }
    
    private func handleImagePaste(_ image: NSImage) {
        print("🖼️ handleImagePaste called with image size: \(image.size)")
        Task {
            do {
                // Save the image to a temporary file
                let tempDir = FileManager.default.temporaryDirectory
                let fileName = "pasted_image_\(UUID().uuidString).png"
                let fileURL = tempDir.appendingPathComponent(fileName)

                print("🖼️ Saving to: \(fileURL)")

                // Convert NSImage to PNG data
                guard let tiffData = image.tiffRepresentation,
                      let bitmapImage = NSBitmapImageRep(data: tiffData),
                      let pngData = bitmapImage.representation(using: .png, properties: [:]) else {
                    print("🖼️ Failed to convert image to PNG")
                    return
                }

                // Write to temporary file
                try pngData.write(to: fileURL)
                print("🖼️ Image saved, processing as attachment...")

                // Process as attachment
                let attachment = try await mediaProcessor.processFile(
                    at: fileURL,
                    for: UUID()
                )

                await MainActor.run {
                    print("🖼️ Pasted image attachment created: \(attachment.fileName)")
                    attachments.append(attachment)
                    print("🖼️ Attachments count now: \(attachments.count)")
                    onAttachmentAdd?(attachment)
                }
            } catch {
                print("🖼️ Failed to process pasted image: \(error)")
            }
        }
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
                    if isLoading {
                        onStop()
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
}

// Preview view for attachments in composer
struct AttachmentsPreviewView: View {
    let attachments: [MediaAttachment]
    let onRemove: (MediaAttachment) -> Void
    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header with count and clear all button
            HStack {
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(Color.accentColor.opacity(0.15))
                            .frame(width: 24, height: 24)

                        Image(systemName: "paperclip")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.accentColor)
                    }

                    Text("\(attachments.count) attachment\(attachments.count == 1 ? "" : "s")")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                }

                Spacer()

                if attachments.count > 1 && isHovering {
                    Button(action: {
                        // Clear all attachments
                        attachments.forEach { onRemove($0) }
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .medium))
                            Text("Clear all")
                                .font(.system(size: 11))
                        }
                        .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }

            // Attachments scroll view
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(attachments.enumerated()), id: \.element.id) { index, attachment in
                        AttachmentPreviewCard(
                            attachment: attachment,
                            onRemove: { onRemove(attachment) }
                        )
                        .transition(.asymmetric(
                            insertion: .scale(scale: 0.8).combined(with: .opacity).animation(.spring(response: 0.3, dampingFraction: 0.7).delay(Double(index) * 0.05)),
                            removal: .scale(scale: 0.8).combined(with: .opacity).animation(.easeOut(duration: 0.2))
                        ))
                    }
                }
                .padding(.horizontal, 2)
                .padding(.vertical, 2)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.accentColor.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.accentColor.opacity(0.15), lineWidth: 1)
                )
        )
        .onHover { isHovering = $0 }
        .animation(.easeInOut(duration: 0.2), value: isHovering)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: attachments.count)
    }
}

// Individual attachment preview card
struct AttachmentPreviewCard: View {
    let attachment: MediaAttachment
    let onRemove: () -> Void
    @State private var thumbnailImage: NSImage?
    @State private var isHovering = false

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                // Thumbnail or icon
                Group {
                    if let image = thumbnailImage {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 76, height: 76)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    } else if attachment.type == .image, let image = NSImage(contentsOfFile: attachment.localPath) {
                        // Fall back to loading the actual image if no thumbnail
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 76, height: 76)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    } else {
                        // File type icon
                        VStack(spacing: 6) {
                            ZStack {
                                Circle()
                                    .fill(attachment.type.color.opacity(0.15))
                                    .frame(width: 40, height: 40)

                                Image(systemName: attachment.type.icon)
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundColor(attachment.type.color)
                            }

                            Text(attachment.type.rawValue.uppercased())
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(attachment.type.color.opacity(0.8))
                        }
                        .frame(width: 76, height: 76)
                        .background(
                            RoundedRectangle(cornerRadius: 10)
                                .fill(
                                    LinearGradient(
                                        colors: [attachment.type.color.opacity(0.08), attachment.type.color.opacity(0.04)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        )
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(isHovering ? attachment.type.color.opacity(0.4) : Color.gray.opacity(0.2), lineWidth: 1)
                )
                .shadow(color: isHovering ? attachment.type.color.opacity(0.15) : Color.clear, radius: 4, x: 0, y: 2)

                // Remove button
                Button(action: onRemove) {
                    ZStack {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 20, height: 20)
                            .shadow(color: Color.red.opacity(0.3), radius: 2, x: 0, y: 1)

                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.white)
                    }
                }
                .buttonStyle(.plain)
                .offset(x: 6, y: -6)
                .scaleEffect(isHovering ? 1.0 : 0.8)
                .opacity(isHovering ? 1.0 : 0.7)
            }

            // File name with truncation
            Text(attachment.fileName)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 76)
                .foregroundColor(isHovering ? .primary : .secondary)
        }
        .help(attachment.fileName)
        .scaleEffect(isHovering ? 1.03 : 1.0)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isHovering)
        .onHover { isHovering = $0 }
        .onAppear {
            loadThumbnail()
        }
    }

    private func loadThumbnail() {
        if let thumbnailPath = attachment.thumbnailPath,
           let image = NSImage(contentsOfFile: thumbnailPath) {
            thumbnailImage = image
        }
    }
}

// Keyboard hint component for showing shortcuts
struct KeyboardHint: View {
    let key: String
    let label: String

    var body: some View {
        HStack(spacing: 3) {
            Text(key)
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundColor(.secondary)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(NSColor.controlBackgroundColor))
                        .overlay(
                            RoundedRectangle(cornerRadius: 3)
                                .stroke(Color.gray.opacity(0.2), lineWidth: 0.5)
                        )
                )

            Text(label)
                .font(.system(size: 10))
                .foregroundColor(.secondary.opacity(0.8))
        }
    }
}
