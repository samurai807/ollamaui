//
//  InteractiveWebView.swift
//  Ollama UI
//
//  Real-time interactive WKWebView for agent mode browser tab
//  Allows direct user interaction with the web page
//

import SwiftUI
import WebKit

/// Interactive browser view using the actual WKWebView from WKBrowserAutomationManager
struct InteractiveWebView: View {
    @ObservedObject var agentManager: AgentManager
    @State private var isInteractive = true
    @State private var urlText: String = ""
    @State private var isEditingUrl = false
    @State private var isLoading = false
    @FocusState private var urlFieldFocused: Bool
    @State private var keyMonitor: Any? = nil

    var body: some View {
        VStack(spacing: 0) {
            // Address bar with navigation controls - compact and modern
            HStack(spacing: 12) {
                // Navigation buttons
                HStack(spacing: 4) {
                    NavigationButton(icon: "chevron.left", action: goBack, enabled: canGoBack)
                    NavigationButton(icon: "chevron.right", action: goForward, enabled: canGoForward)
                    NavigationButton(icon: "arrow.clockwise", action: refresh, enabled: true)
                }

                // Address bar - expanded to fill available space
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
                        .onChange(of: agentManager.currentUrl) { _, newUrl in
                            if !isEditingUrl {
                                urlText = newUrl.isEmpty ? "" : newUrl
                            }
                        }

                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                    } else if !urlText.isEmpty {
                        Button(action: { urlText = ""; navigateToUrl() }) {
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

                // Zoom controls - compact
                HStack(spacing: 4) {
                    Button(action: { agentManager.browserZoomOut() }) {
                        Image(systemName: "minus.magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .help("Zoom out (⌘-)")

                    Text("\(Int(agentManager.browserZoom * 100))%")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                        .frame(minWidth: 40)
                        .help("Current zoom level")

                    Button(action: { agentManager.browserZoomIn() }) {
                        Image(systemName: "plus.magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .help("Zoom in (⌘+)")
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(Color(NSColor.controlBackgroundColor))
                .cornerRadius(6)

                // Mode toggle
                Button(action: { isInteractive.toggle() }) {
                    Image(systemName: isInteractive ? "hand.point.up.left.fill" : "camera.fill")
                        .font(.system(size: 13))
                        .foregroundColor(isInteractive ? .accentColor : .secondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .help(isInteractive ? "Interactive mode" : "Screenshot mode")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(NSColor.windowBackgroundColor))

            Divider()

            // Browser content - expanded to fill available space
            ZStack {
                Color(NSColor.controlBackgroundColor)

                if isInteractive {
                    // Real-time interactive WKWebView
                    InteractiveWebViewRepresentable(
                        agentManager: agentManager,
                        isLoading: $isLoading,
                        urlText: $urlText,
                        isEditingUrl: $isEditingUrl
                    )
                    .id(agentManager.webViewUpdateTrigger)  // Force recreation when navigation happens
                    .onAppear {
                        // Set up keyboard monitoring
                        setupKeyboardShortcuts()
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 0))
                } else {
                    // Screenshot mode
                    ScrollView([.horizontal, .vertical], showsIndicators: true) {
                        if let screenshot = agentManager.browserScreenshot {
                            Image(nsImage: screenshot)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .scaleEffect(agentManager.screenshotZoom)
                                .frame(
                                    width: screenshot.size.width * agentManager.screenshotZoom,
                                    height: screenshot.size.height * agentManager.screenshotZoom
                                )
                        } else {
                            Text("Waiting for screenshot...")
                                .font(.system(size: 14))
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            .clipped()
        }
        .onAppear {
            urlText = agentManager.currentUrl.isEmpty ? "" : agentManager.currentUrl
        }
        .onDisappear {
            cleanupKeyboardShortcuts()
        }
    }

    private var isSecure: Bool {
        guard let url = URL(string: urlText) else { return false }
        return url.scheme == "https"
    }

    private var canGoBack: Bool {
        guard let wkManager = agentManager.dockerManager.browserAutomation as? WKBrowserAutomationManager,
              let webView = wkManager.getWebView() else {
            return false
        }
        return webView.canGoBack
    }

    private var canGoForward: Bool {
        guard let wkManager = agentManager.dockerManager.browserAutomation as? WKBrowserAutomationManager,
              let webView = wkManager.getWebView() else {
            return false
        }
        return webView.canGoForward
    }

    private func navigateToUrl() {
        isEditingUrl = false
        urlFieldFocused = false

        var urlString = urlText.trimmingCharacters(in: .whitespacesAndNewlines)

        if urlString.isEmpty {
            return
        }

        // Add https:// if no scheme specified
        if !urlString.contains("://") {
            // Check if it looks like a domain or search query
            if urlString.contains(".") && !urlString.contains(" ") {
                urlString = "https://" + urlString
            } else {
                // Treat as search query
                let encoded = urlString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? urlString
                urlString = "https://www.google.com/search?q=\(encoded)"
            }
        }

        guard let url = URL(string: urlString) else { return }

        isLoading = true
        guard let wkManager = agentManager.dockerManager.browserAutomation as? WKBrowserAutomationManager,
              let webView = wkManager.getWebView() else {
            isLoading = false
            return
        }

        webView.load(URLRequest(url: url))
        agentManager.currentUrl = urlString
        urlText = urlString
    }

    private func goBack() {
        guard let wkManager = agentManager.dockerManager.browserAutomation as? WKBrowserAutomationManager,
              let webView = wkManager.getWebView(),
              webView.canGoBack else { return }
        webView.goBack()
    }

    private func goForward() {
        guard let wkManager = agentManager.dockerManager.browserAutomation as? WKBrowserAutomationManager,
              let webView = wkManager.getWebView(),
              webView.canGoForward else { return }
        webView.goForward()
    }

    private func refresh() {
        guard let wkManager = agentManager.dockerManager.browserAutomation as? WKBrowserAutomationManager,
              let webView = wkManager.getWebView() else { return }
        webView.reload()
    }

    private func setupKeyboardShortcuts() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let cmdKey = event.modifierFlags.contains(.command)

            // When URL field is focused, only intercept specific shortcuts
            if urlFieldFocused {
                // Escape - unfocus the field
                if event.keyCode == 53 {
                    DispatchQueue.main.async {
                        urlFieldFocused = false
                    }
                    return nil
                }
                // Let all other keys pass through to the text field
                return event
            }

            // Cmd+L - Focus address bar
            if cmdKey && event.keyCode == 37 { // L key
                DispatchQueue.main.async {
                    urlFieldFocused = true
                    // Select all text when focusing
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        isEditingUrl = true
                    }
                }
                return nil
            }

            // Cmd+R - Refresh
            if cmdKey && event.keyCode == 15 { // R key
                refresh()
                return nil
            }

            // Cmd+[ - Back (left bracket is on 33 key in US layout)
            if cmdKey && event.keyCode == 33 {
                goBack()
                return nil
            }

            // Cmd+] - Forward (right bracket is on 30 key in US layout)
            if cmdKey && event.keyCode == 30 {
                goForward()
                return nil
            }

            // Cmd++ or Cmd+= - Zoom in (24 is the = key, which is + with shift)
            if cmdKey && (event.keyCode == 24 || event.keyCode == 69) { // = key or numpad +
                DispatchQueue.main.async {
                    self.agentManager.browserZoomIn()
                }
                return nil
            }

            // Cmd+- - Zoom out (27 is the - key)
            if cmdKey && (event.keyCode == 27 || event.keyCode == 78) { // - key or numpad -
                DispatchQueue.main.async {
                    self.agentManager.browserZoomOut()
                }
                return nil
            }

            // Cmd+0 - Reset zoom (29 is the 0 key)
            if cmdKey && event.keyCode == 29 {
                DispatchQueue.main.async {
                    self.agentManager.resetBrowserZoom()
                }
                return nil
            }

            // Escape - Stop loading (if loading) or clear URL
            if event.keyCode == 53 { // Escape
                if isLoading {
                    guard let wkManager = agentManager.dockerManager.browserAutomation as? WKBrowserAutomationManager,
                          let webView = wkManager.getWebView() else { return nil }
                    webView.stopLoading()
                    isLoading = false
                } else {
                    urlText = ""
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
}

/// Navigation button for back/forward/refresh
struct NavigationButton: View {
    let icon: String
    let action: () -> Void
    var enabled: Bool = true

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(enabled ? .secondary : .secondary.opacity(0.4))
                .frame(width: 28, height: 28)
                .background(enabled ? Color(NSColor.controlBackgroundColor) : Color.clear)
                .cornerRadius(6)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// NSViewRepresentable that wraps the WKWebView from WKBrowserAutomationManager
struct InteractiveWebViewRepresentable: NSViewRepresentable {
    @ObservedObject var agentManager: AgentManager
    @Binding var isLoading: Bool
    @Binding var urlText: String
    @Binding var isEditingUrl: Bool

    // Force updates when webViewUpdateTrigger changes
    static func dismantleNSView(_ nsView: WKWebViewContainer, coordinator: Coordinator) {
        // Cleanup when view is removed
    }

    func makeNSView(context: Context) -> WKWebViewContainer {
        let container = WKWebViewContainer()
        container.wantsLayer = true
        return container
    }

    func updateNSView(_ nsView: WKWebViewContainer, context: Context) {
        // Get the WKWebView from the browser automation manager
        guard let wkManager = agentManager.dockerManager.browserAutomation as? WKBrowserAutomationManager else {
            return
        }

        if let webView = wkManager.getWebView() {
            // Check if we need to embed or re-embed the WKWebView
            let needsUpdate = nsView.subviews.isEmpty || nsView.subviews.first !== webView

            if needsUpdate {
                nsView.subviews.forEach { $0.removeFromSuperview() }

                // Add navigation delegate
                webView.navigationDelegate = context.coordinator

                webView.frame = nsView.bounds
                webView.autoresizingMask = [.width, .height]
                nsView.addSubview(webView)

                // Defer layout to avoid recursion if already in layout pass
                DispatchQueue.main.async {
                    nsView.needsLayout = true
                }
            }

            // Apply current zoom level
            webView.pageZoom = agentManager.browserZoom

            // Update URL from current page (every update, not just on embed)
            if let url = webView.url {
                DispatchQueue.main.async {
                    if !self.isEditingUrl {
                        self.urlText = url.absoluteString
                        self.agentManager.currentUrl = url.absoluteString
                    }
                }
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, WKNavigationDelegate {
        var parent: InteractiveWebViewRepresentable

        init(_ parent: InteractiveWebViewRepresentable) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.isLoading = true
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
                if let url = webView.url {
                    self.parent.urlText = url.absoluteString
                    self.parent.agentManager.currentUrl = url.absoluteString
                }
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
            }
        }
    }
}

/// Container view that holds the WKWebView
class WKWebViewContainer: NSView {
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
    }
}

#Preview {
    InteractiveWebView(agentManager: AgentManager())
        .frame(width: 600, height: 400)
}
