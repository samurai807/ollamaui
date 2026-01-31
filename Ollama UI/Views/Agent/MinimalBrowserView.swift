//
//  MinimalBrowserView.swift
//  Ollama UI
//
//  Multi-tab browser view with tab bar and interactive browsing
//

import SwiftUI
import WebKit

/// Multi-tab browser view with tab management
struct MinimalBrowserView: View {
    @ObservedObject var agentManager: AgentManager
    @StateObject private var tabManager = BrowserTabManager()
    @State private var useInteractiveMode = true

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color(NSColor.controlBackgroundColor)

                // Native browser mode with interactive view
                if agentManager.dockerManager.useNativeBrowser && agentManager.isAgentModeActive {
                    VStack(spacing: 0) {
                        // Tab bar - use compact version for narrow widths
                        if geometry.size.width < 500 {
                            CompactBrowserTabBar(tabManager: tabManager)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color(NSColor.windowBackgroundColor))
                        } else {
                            BrowserTabBar(tabManager: tabManager)
                        }

                        Divider()

                        // Browser content
                        if useInteractiveMode {
                            TabbedInteractiveWebView(
                                agentManager: agentManager,
                                tabManager: tabManager
                            )
                        } else {
                            ScreenshotModeView(agentManager: agentManager)
                        }
                    }
                    .frame(minWidth: 300)
                    .onAppear {
                        setupTabManager()
                    }
                }
                // Docker mode
                else if agentManager.containerState == .running {
                    ScreenshotModeView(agentManager: agentManager)
                }
                // Not ready - show minimal status
                else {
                    MinimalContainerStatusView(state: agentManager.containerState, agentManager: agentManager)
                }
            }
        }
        .background(Color(NSColor.controlBackgroundColor))
    }

    private func setupTabManager() {
        // Ensure at least one tab exists
        if tabManager.tabs.isEmpty {
            // If we have a current URL from agent, use it for first tab
            if !agentManager.currentUrl.isEmpty,
               let url = URL(string: agentManager.currentUrl) {
                tabManager.createTab(url: url)
            } else {
                tabManager.createTab()
            }
        }
    }
}

/// Interactive web view that works with BrowserTabManager
struct TabbedInteractiveWebView: View {
    @ObservedObject var agentManager: AgentManager
    @ObservedObject var tabManager: BrowserTabManager
    @State private var urlText: String = ""
    @State private var isEditingUrl = false
    @State private var isLoading = false
    @FocusState private var urlFieldFocused: Bool
    @State private var keyMonitor: Any? = nil
    @State private var blockingMode: BlockingMode = .balanced

    var body: some View {
        VStack(spacing: 0) {
            // Address bar with navigation controls
            HStack(spacing: 8) {
                navigationButtonsSection

                blockingModeMenuButton

                // Address bar
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10))
                        .foregroundColor(isSecure ? .green : .orange)
                        .frame(width: 16)

                    TextField("Search or enter website name", text: $urlText)
                        .font(.system(size: 13))
                        .textFieldStyle(.plain)
                        .focused($urlFieldFocused)
                        .onSubmit {
                            navigateToUrl()
                        }
                        .onChange(of: urlText) { _, newValue in
                            if !isEditingUrl {
                                isEditingUrl = true
                            }
                        }

                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                    } else if !urlText.isEmpty {
                        Button(action: { urlText = "" }) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                        .buttonBorderShape(.circle)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(NSColor.textBackgroundColor))
                .cornerRadius(8)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(urlFieldFocused ? Color.accentColor.opacity(0.5) : Color.gray.opacity(0.2), lineWidth: 1)
                )

                // Zoom controls
                HStack(spacing: 4) {
                    Button(action: { agentManager.browserZoomOut() }) {
                        Image(systemName: "minus.magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .help("Zoom out")

                    Text("\(Int(agentManager.browserZoom * 100))%")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                        .frame(minWidth: 40)

                    Button(action: { agentManager.resetBrowserZoom() }) {
                        Image(systemName: "plus.magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .help("Zoom in")
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(Color(NSColor.controlBackgroundColor))
                .cornerRadius(6)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(NSColor.windowBackgroundColor))

            Divider()

            // Browser content - show active tab's webview
            ZStack {
                Color(NSColor.controlBackgroundColor)

                if let activeTab = tabManager.activeTab {
                    TabbedWebViewRepresentable(
                        tabManager: tabManager,
                        tabId: activeTab.id,
                        browserZoom: agentManager.browserZoom,
                        isLoading: $isLoading,
                        urlText: $urlText,
                        isEditingUrl: $isEditingUrl
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 0))
                } else {
                    VStack(spacing: 16) {
                        Image(systemName: "globe")
                            .font(.system(size: 48))
                            .foregroundColor(.secondary.opacity(0.4))
                        Text("No tab open")
                            .font(.system(size: 15))
                            .foregroundColor(.secondary)
                        Button("New Tab") {
                            tabManager.createTab()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    }
                }
            }
            .clipped()
        }
        .onAppear {
            setupKeyboardShortcuts()
            // Initialize blocking mode from manager
            if let wkManager = agentManager.browserManager as? WKBrowserAutomationManager {
                blockingMode = wkManager.blockingMode
            }
            // Sync URL from active tab
            if let url = tabManager.activeTab?.url {
                urlText = url.absoluteString
            }
        }
        .onDisappear {
            cleanupKeyboardShortcuts()
        }
        .onChange(of: tabManager.activeTabId) { _, newId in
            // Update URL bar when switching tabs
            if let newId = newId,
               let tab = tabManager.tabs.first(where: { $0.id == newId }) {
                isEditingUrl = false
                urlText = tab.url?.absoluteString ?? ""
            }
        }
    }

    private var isSecure: Bool {
        guard let url = URL(string: urlText) else { return false }
        return url.scheme == "https"
    }

    private func navigateToUrl() {
        isEditingUrl = false
        urlFieldFocused = false

        let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return }

        tabManager.navigate(to: trimmed)
    }

    private func setupKeyboardShortcuts() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let cmdKey = event.modifierFlags.contains(.command)

            // When URL field is focused, only intercept specific shortcuts
            if urlFieldFocused {
                if event.keyCode == 53 { // Escape
                    DispatchQueue.main.async { urlFieldFocused = false }
                    return nil
                }
                return event
            }

            // Cmd+L - Focus address bar
            if cmdKey && event.keyCode == 37 {
                DispatchQueue.main.async {
                    urlFieldFocused = true
                    isEditingUrl = true
                }
                return nil
            }

            // Cmd+T - New tab
            if cmdKey && event.keyCode == 17 {
                DispatchQueue.main.async {
                    tabManager.createTab()
                }
                return nil
            }

            // Cmd+W - Close current tab
            if cmdKey && event.keyCode == 13 {
                DispatchQueue.main.async {
                    if let activeId = tabManager.activeTabId, tabManager.tabs.count > 1 {
                        tabManager.closeTab(id: activeId)
                    }
                }
                return nil
            }

            // Cmd+R - Refresh
            if cmdKey && event.keyCode == 15 {
                tabManager.reload()
                return nil
            }

            // Cmd+[ - Back
            if cmdKey && event.keyCode == 33 {
                tabManager.goBack()
                return nil
            }

            // Cmd+] - Forward
            if cmdKey && event.keyCode == 30 {
                tabManager.goForward()
                return nil
            }

            // Cmd+= - Zoom in
            if cmdKey && (event.keyCode == 24 || event.keyCode == 69) {
                DispatchQueue.main.async { agentManager.browserZoomIn() }
                return nil
            }

            // Cmd+- - Zoom out
            if cmdKey && (event.keyCode == 27 || event.keyCode == 78) {
                DispatchQueue.main.async { agentManager.browserZoomOut() }
                return nil
            }

            // Cmd+0 - Reset zoom
            if cmdKey && event.keyCode == 29 {
                DispatchQueue.main.async { agentManager.resetBrowserZoom() }
                return nil
            }

            // Escape - Stop loading
            if event.keyCode == 53 {
                if isLoading {
                    tabManager.stopLoading()
                }
                return nil
            }

            // Cmd+1-9 - Switch to tab N
            if cmdKey && event.keyCode >= 18 && event.keyCode <= 26 {
                let tabIndex = Int(event.keyCode) - 18
                if tabIndex < tabManager.tabs.count {
                    tabManager.switchToTab(at: tabIndex)
                }
                return nil
            }

            return event
        }
    }

    private func cleanupKeyboardShortcuts() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    // MARK: - View Components

    private var navigationButtonsSection: some View {
        HStack(spacing: 4) {
            BrowserNavButton(
                icon: "chevron.left",
                isEnabled: tabManager.activeTab?.canGoBack ?? false,
                action: { tabManager.goBack() }
            )
            BrowserNavButton(
                icon: "chevron.right",
                isEnabled: tabManager.activeTab?.canGoForward ?? false,
                action: { tabManager.goForward() }
            )
            BrowserNavButton(
                icon: isLoading ? "xmark" : "arrow.clockwise",
                isEnabled: true,
                action: {
                    if isLoading {
                        tabManager.stopLoading()
                    } else {
                        tabManager.reload()
                    }
                }
            )
        }
    }

    private var blockingModeMenuButton: some View {
        Menu {
            ForEach(BlockingMode.allCases) { mode in
                Button(action: {
                    Task {
                        blockingMode = mode
                        await changeBlockingMode(mode)
                    }
                }) {
                    HStack {
                        Text(mode.displayName)
                        if blockingMode == mode {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 2) {
                Image(systemName: blockingModeIcon)
                    .font(.system(size: 8))
                Text(blockingMode.displayName.uppercased())
                    .font(.system(size: 8, weight: .semibold))
            }
            .foregroundColor(blockingModeColor)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(blockingModeColor.opacity(0.15))
            .cornerRadius(3)
        }
        .menuStyle(.borderlessButton)
        .help("Content blocking: \(blockingMode.description)\nClick to change mode")
    }

    // MARK: - Helpers

    private var blockingModeIcon: String {
        switch blockingMode {
        case .off: return "circle.slash"
        case .balanced: return "shield.lefthalf.filled"
        case .fast: return "shield.fill"
        }
    }

    private var blockingModeColor: Color {
        switch blockingMode {
        case .off: return .gray
        case .balanced: return .blue
        case .fast: return .green
        }
    }

    private func changeBlockingMode(_ mode: BlockingMode) async {
        guard let wkManager = agentManager.browserManager as? WKBrowserAutomationManager else {
            return
        }

        do {
            try await wkManager.setBlockingMode(mode)
            print("[TabbedWebView] Changed blocking mode to: \(mode.displayName)")
        } catch {
            print("[TabbedWebView] Failed to change blocking mode: \(error.localizedDescription)")
        }
    }
}

/// NSViewRepresentable for displaying a tab's WKWebView
struct TabbedWebViewRepresentable: NSViewRepresentable {
    @ObservedObject var tabManager: BrowserTabManager
    let tabId: UUID
    let browserZoom: Double
    @Binding var isLoading: Bool
    @Binding var urlText: String
    @Binding var isEditingUrl: Bool

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let webView = tabManager.webView(for: tabId) else { return }

        // Check if we need to embed the webview
        let needsUpdate = nsView.subviews.isEmpty || nsView.subviews.first !== webView

        if needsUpdate {
            nsView.subviews.forEach { $0.removeFromSuperview() }

            webView.navigationDelegate = context.coordinator
            webView.uiDelegate = context.coordinator
            webView.frame = nsView.bounds
            webView.autoresizingMask = [.width, .height]
            nsView.addSubview(webView)

            // Defer layout to avoid recursion if already in layout pass
            DispatchQueue.main.async {
                nsView.needsLayout = true
            }
        }

        // Apply zoom
        webView.pageZoom = browserZoom

        // Update URL from current page
        if let url = webView.url {
            DispatchQueue.main.async {
                if !self.isEditingUrl {
                    self.urlText = url.absoluteString
                }
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: TabbedWebViewRepresentable

        init(_ parent: TabbedWebViewRepresentable) {
            self.parent = parent
        }

        // MARK: - WKNavigationDelegate

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.isLoading = true
                self.parent.tabManager.setLoading(true, for: self.parent.tabId)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
                self.parent.tabManager.setLoading(false, for: self.parent.tabId)
                self.parent.tabManager.updateTabFromWebView(tabId: self.parent.tabId)

                if let url = webView.url {
                    self.parent.urlText = url.absoluteString
                }
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
                self.parent.tabManager.setLoading(false, for: self.parent.tabId)
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
                self.parent.tabManager.setLoading(false, for: self.parent.tabId)
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            decisionHandler(.allow)
        }

        // MARK: - WKUIDelegate

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url {
                DispatchQueue.main.async {
                    self.parent.tabManager.createTab(url: url, makeActive: true)
                }
            }
            return nil
        }

        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
            let alert = NSAlert()
            alert.messageText = "Alert"
            alert.informativeText = message
            alert.addButton(withTitle: "OK")
            alert.runModal()
            completionHandler()
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
            let alert = NSAlert()
            alert.messageText = "Confirm"
            alert.informativeText = message
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            let result = alert.runModal()
            completionHandler(result == .alertFirstButtonReturn)
        }

        func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
            let alert = NSAlert()
            alert.messageText = "Input"
            alert.informativeText = prompt
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")

            let textField = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
            textField.stringValue = defaultText ?? ""
            alert.accessoryView = textField

            let result = alert.runModal()
            if result == .alertFirstButtonReturn {
                completionHandler(textField.stringValue)
            } else {
                completionHandler(nil)
            }
        }
    }
}

/// Navigation button with enabled/disabled state
struct BrowserNavButton: View {
    let icon: String
    var isEnabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(isEnabled ? .secondary : .secondary.opacity(0.4))
                .frame(width: 28, height: 28)
                .background(isEnabled ? Color(NSColor.controlBackgroundColor) : Color.clear)
                .cornerRadius(6)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }
}

/// Minimal container status view when browser is not ready
struct MinimalContainerStatusView: View {
    let state: ContainerState
    @ObservedObject var agentManager: AgentManager

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: iconName)
                .font(.system(size: 32))
                .foregroundColor(iconColor)

            Text(statusMessage)
                .font(.system(size: 14))
                .foregroundColor(.secondary)

            if state == .none || state == .stopped {
                Button(action: startContainer) {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 11))
                        Text("Start Browser")
                            .font(.system(size: 13))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        case .none: return "Browser not ready"
        case .creating: return "Creating browser..."
        case .starting: return "Starting browser..."
        case .running: return "Browser ready"
        case .stopping: return "Stopping..."
        case .stopped: return "Browser stopped"
        case .error: return "Browser error"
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

#Preview("Minimal Browser with Tabs") {
    let manager = AgentManager()
    return MinimalBrowserView(agentManager: manager)
        .frame(width: 800, height: 600)
}
