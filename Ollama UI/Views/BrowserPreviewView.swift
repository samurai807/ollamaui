//
//  BrowserPreviewView.swift
//  Ollama UI
//
//  Displays live browser preview via screenshot polling
//

import SwiftUI
import AppKit

/// Live browser preview with zoom controls
struct BrowserPreviewView: View {
    @ObservedObject var agentManager: AgentManager
    @ObservedObject var chatManager: ChatManager
    @State private var useInteractiveMode = true

    var body: some View {
        VStack(spacing: 0) {
            // Header with controls
            BrowserPreviewHeader(agentManager: agentManager, chatManager: chatManager)

            Divider()

            // Browser content area
            ZStack {
                // Background
                Color(NSColor.controlBackgroundColor)

                // Native browser mode with interactive view
                if agentManager.dockerManager.useNativeBrowser && agentManager.isAgentModeActive {
                    if useInteractiveMode {
                        // Real-time interactive WKWebView
                        InteractiveWebView(agentManager: agentManager)
                    } else {
                        // Screenshot mode
                        ScreenshotModeView(agentManager: agentManager)
                    }
                }
                // Docker mode
                else if agentManager.containerState == .running {
                    ScreenshotModeView(agentManager: agentManager)
                }
                // Not ready
                else {
                    ContainerStatusView(state: agentManager.containerState, agentManager: agentManager)
                }
            }
            .background(Color(NSColor.controlBackgroundColor))

            Divider()

            AgentConsoleView(agentManager: agentManager)
        }
        .onAppear {
            agentManager.setPreviewVisible(true)
        }
        .onDisappear {
            agentManager.setPreviewVisible(false)
        }
    }
}

/// Screenshot mode view (used by Docker mode or when interactive mode is disabled)
struct ScreenshotModeView: View {
    @ObservedObject var agentManager: AgentManager

    var body: some View {
        if let screenshot = agentManager.browserScreenshot {
            // Screenshot view with zoom
            ScrollView([.horizontal, .vertical], showsIndicators: true) {
                Image(nsImage: screenshot)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .scaleEffect(agentManager.screenshotZoom)
                    .frame(
                        width: screenshot.size.width * agentManager.screenshotZoom,
                        height: screenshot.size.height * agentManager.screenshotZoom
                    )
            }
        } else {
            // Loading state
            LoadingBrowserView()
        }
    }
}

/// Header with URL bar and zoom controls
struct BrowserPreviewHeader: View {
    @ObservedObject var agentManager: AgentManager
    @ObservedObject var chatManager: ChatManager
    @State private var urlInput: String = ""

    var body: some View {
        HStack(spacing: 12) {
            // Container status indicator
            ContainerStatusBadge(state: agentManager.containerState)

            // URL bar (display only for now)
            HStack {
                Image(systemName: "globe")
                    .foregroundColor(.secondary)
                    .font(.system(size: 12))

                Text(agentManager.currentUrl.isEmpty ? "about:blank" : agentManager.currentUrl)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(NSColor.textBackgroundColor))
            .cornerRadius(6)
            .frame(maxWidth: .infinity)

            // Zoom controls
            ZoomControls(agentManager: agentManager)

            // Fullscreen button
            Button(action: {}) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 12))
            }
            .buttonStyle(.plain)
            .help("Enter fullscreen")

            // Close button
            Button(action: { Task { await chatManager.deactivateAgentMode() } }) {
                Image(systemName: "xmark")
                    .font(.system(size: 12))
            }
            .buttonStyle(.plain)
            .help("Exit agent mode")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(NSColor.windowBackgroundColor))
    }
}

/// Zoom controls component
struct ZoomControls: View {
    @ObservedObject var agentManager: AgentManager

    var body: some View {
        HStack(spacing: 4) {
            Button(action: agentManager.zoomOut) {
                Image(systemName: "minus")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.plain)
            .disabled(agentManager.screenshotZoom <= 0.25)

            Button(action: agentManager.resetZoom) {
                Text("\(Int(agentManager.screenshotZoom * 100))%")
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 40)
            }
            .buttonStyle(.plain)

            Button(action: agentManager.zoomIn) {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.plain)
            .disabled(agentManager.screenshotZoom >= 3.0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color(NSColor.controlBackgroundColor))
        .cornerRadius(6)
    }
}

/// Container status badge
struct ContainerStatusBadge: View {
    let state: ContainerState

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)

            if state == .running {
                // Pulse animation for running state
                Circle()
                    .fill(statusColor.opacity(0.3))
                    .frame(width: 8, height: 8)
                    .scaleEffect(1.5)
                    .opacity(0.5)
            }
        }
        .help(state.displayName)
    }

    private var statusColor: Color {
        switch state {
        case .none, .stopped:
            return .gray
        case .creating, .starting, .stopping:
            return .orange
        case .running:
            return .green
        case .error:
            return .red
        }
    }
}

/// Loading state view
struct LoadingBrowserView: View {
    @State private var isAnimating = false

    var body: some View {
        VStack(spacing: 16) {
            ProgressView()
                .scaleEffect(1.2)

            Text("Loading browser view...")
                .font(.system(size: 14))
                .foregroundColor(.secondary)
        }
    }
}

/// Container status view when not running
struct ContainerStatusView: View {
    let state: ContainerState
    @ObservedObject var agentManager: AgentManager

    var body: some View {
        VStack(spacing: 20) {
            // Icon
            Image(systemName: iconName)
                .font(.system(size: 48))
                .foregroundColor(iconColor)

            // Status text
            Text(statusMessage)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(.primary)

            // Description
            Text(statusDescription)
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)

            // Action button
            if state == .none || state == .stopped {
                Button(action: startContainer) {
                    HStack {
                        Image(systemName: "play.fill")
                        Text("Start Browser Sandbox")
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
            } else if state == .creating || state == .starting {
                ProgressView()
                    .scaleEffect(1.2)
            }

            // Error message
            if let error = agentManager.errorMessage {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundColor(.red)
                    .padding(.top, 8)
            }

            // Docker availability check
            if !agentManager.dockerManager.isDockerAvailable {
                VStack(spacing: 8) {
                    Text("Docker Required")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.orange)

                    Text("Please install and start Docker Desktop to use Agent Mode")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)

                    Link("Download Docker Desktop", destination: URL(string: "https://www.docker.com/products/docker-desktop/")!)
                        .font(.system(size: 12))
                }
                .padding(.top, 12)
            }
        }
        .padding(40)
    }

    private var iconName: String {
        switch state {
        case .none: return "globe"
        case .creating, .starting: return "arrow.clockwise"
        case .stopped: return "stop.circle"
        case .stopping: return "hourglass"
        case .running: return "checkmark.circle"
        case .error: return "exclamationmark.triangle"
        }
    }

    private var iconColor: Color {
        switch state {
        case .none, .stopped: return .secondary
        case .creating, .starting, .stopping: return .orange
        case .running: return .green
        case .error: return .red
        }
    }

    private var statusMessage: String {
        switch state {
        case .none: return "Browser Sandbox Not Created"
        case .creating: return "Creating Browser Sandbox..."
        case .starting: return "Starting Browser Sandbox..."
        case .running: return "Browser Ready"
        case .stopping: return "Stopping Browser Sandbox..."
        case .stopped: return "Browser Sandbox Stopped"
        case .error: return "Browser Sandbox Error"
        }
    }

    private var statusDescription: String {
        switch state {
        case .none:
            return "Click the button below to create a browser sandbox container. This requires Docker to be installed and running."
        case .creating:
            return "Setting up the browser environment. This may take a moment on first run..."
        case .starting:
            return "Starting the browser sandbox..."
        case .running:
            return "Browser sandbox is ready for automation tasks."
        case .stopping:
            return "Gracefully shutting down the browser sandbox..."
        case .stopped:
            return "The browser sandbox has been stopped. Click below to restart."
        case .error:
            return "An error occurred with the browser sandbox. Please check Docker status."
        }
    }

    private func startContainer() {
        Task {
            do {
                _ = try await agentManager.dockerManager.createContainer()
            } catch {
                agentManager.errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - Preview

#Preview("Browser Preview - Running") {
    let manager = AgentManager()
    let chatManager = ChatManager()
    return BrowserPreviewView(agentManager: manager, chatManager: chatManager)
        .frame(width: 600, height: 400)
}
