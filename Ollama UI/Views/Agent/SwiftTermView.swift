//
//  SwiftTermView.swift
//  Ollama UI
//
//  SwiftUI wrapper for SwiftTerm's LocalProcessTerminalView
//  Provides full PTY terminal emulation with interactive program support
//
//  NOTE: Requires SwiftTerm package. Add via SPM:
//  https://github.com/migueldeicaza/SwiftTerm
//

import SwiftUI
import AppKit

#if canImport(SwiftTerm)
import SwiftTerm

// MARK: - Terminal Configuration

/// Configuration for terminal appearance
struct TerminalConfiguration {
    var fontSize: CGFloat = 12
    var fontFamily: String = "SF Mono"
    var backgroundColor: NSColor = NSColor(red: 0.1, green: 0.1, blue: 0.12, alpha: 1.0)
    var foregroundColor: NSColor = NSColor(white: 0.9, alpha: 1.0)
    var caretColor: NSColor = .systemGreen
    var cursorStyle: CursorStyle = .steadyBlock

    static var `default`: TerminalConfiguration { TerminalConfiguration() }

    /// Light mode configuration
    static var light: TerminalConfiguration {
        var config = TerminalConfiguration()
        config.backgroundColor = NSColor(white: 0.98, alpha: 1.0)
        config.foregroundColor = NSColor(white: 0.1, alpha: 1.0)
        config.caretColor = .systemBlue
        return config
    }

    /// Dark mode configuration (default)
    static var dark: TerminalConfiguration {
        TerminalConfiguration()
    }
}

// MARK: - SwiftTermView

/// SwiftUI wrapper for LocalProcessTerminalView providing full PTY terminal emulation
struct SwiftTermView: NSViewRepresentable {
    @ObservedObject var agentManager: AgentManager
    var initialDirectory: String?
    var configuration: TerminalConfiguration
    var onDirectoryChange: ((String) -> Void)?
    var onProcessExit: ((Int32) -> Void)?

    init(
        agentManager: AgentManager,
        initialDirectory: String? = nil,
        configuration: TerminalConfiguration = .default,
        onDirectoryChange: ((String) -> Void)? = nil,
        onProcessExit: ((Int32) -> Void)? = nil
    ) {
        self.agentManager = agentManager
        self.initialDirectory = initialDirectory
        self.configuration = configuration
        self.onDirectoryChange = onDirectoryChange
        self.onProcessExit = onProcessExit
    }

    func makeNSView(context: Context) -> LocalProcessTerminalView {
        let terminal = LocalProcessTerminalView(frame: .zero)
        terminal.processDelegate = context.coordinator

        // Apply appearance configuration
        configureAppearance(terminal)

        // Start the shell process
        startShell(in: terminal)

        return terminal
    }

    func updateNSView(_ terminal: LocalProcessTerminalView, context: Context) {
        // Update appearance if configuration changes
        configureAppearance(terminal)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    // MARK: - Private Methods

    private func configureAppearance(_ terminal: LocalProcessTerminalView) {
        // Font configuration
        if let font = NSFont(name: configuration.fontFamily, size: configuration.fontSize) {
            terminal.font = font
        } else {
            terminal.font = NSFont.monospacedSystemFont(ofSize: configuration.fontSize, weight: .regular)
        }

        // Color configuration
        terminal.nativeBackgroundColor = configuration.backgroundColor
        terminal.nativeForegroundColor = configuration.foregroundColor
        terminal.caretColor = configuration.caretColor

        // Cursor style
        terminal.getTerminal().setCursorStyle(configuration.cursorStyle)
    }

    private func startShell(in terminal: LocalProcessTerminalView) {
        let shell = getDefaultShell()
        let shellName = "-" + (shell as NSString).lastPathComponent

        // Determine working directory with validation
        let workingDir = getValidWorkingDirectory()

        // Build environment with HOME set to working directory for initial cd
        var environment = buildEnvironment()

        // Add PWD to help shell know the intended directory
        environment.append("PWD=\(workingDir)")

        // Start the shell process
        terminal.startProcess(
            executable: shell,
            args: ["-c", "cd \"\(workingDir)\" && exec \(shell)"],
            environment: environment,
            execName: shellName
        )

        // Log startup to agent manager
        DispatchQueue.main.async {
            self.agentManager.appendConsole(
                "Terminal started in \(workingDir)",
                source: .system
            )
        }
    }

    private func getDefaultShell() -> String {
        // Try to get user's configured shell from environment
        if let shell = ProcessInfo.processInfo.environment["SHELL"],
           FileManager.default.fileExists(atPath: shell) {
            return shell
        }

        // Fallback to common shells in order of preference
        let commonShells = ["/bin/zsh", "/bin/bash", "/bin/sh"]
        for shell in commonShells {
            if FileManager.default.fileExists(atPath: shell) {
                return shell
            }
        }

        return "/bin/sh"
    }

    private func getValidWorkingDirectory() -> String {
        // Priority: initialDirectory > workspaceInfo.hostPath > home directory
        let candidates: [String?] = [
            initialDirectory,
            agentManager.workspaceInfo?.hostPath,
            FileManager.default.homeDirectoryForCurrentUser.path
        ]

        for candidate in candidates {
            guard let path = candidate else { continue }

            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
               isDirectory.boolValue {
                return path
            }
        }

        // Ultimate fallback
        return FileManager.default.homeDirectoryForCurrentUser.path
    }

    private func buildEnvironment() -> [String] {
        var env = ProcessInfo.processInfo.environment

        // Terminal configuration
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"

        // Locale settings (if not already set)
        if env["LANG"] == nil {
            env["LANG"] = "en_US.UTF-8"
        }
        if env["LC_ALL"] == nil {
            env["LC_ALL"] = env["LANG"]
        }

        // Convert to array format for SwiftTerm
        return env.map { "\($0.key)=\($0.value)" }
    }

    // MARK: - Coordinator

    class Coordinator: NSObject, LocalProcessTerminalViewDelegate {
        var parent: SwiftTermView

        init(_ parent: SwiftTermView) {
            self.parent = parent
        }

        func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {
            // Terminal resized - SwiftTerm handles SIGWINCH internally
        }

        func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
            // Could update window title or display in header
            // For now, we don't use this
        }

        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
            // Called when shell reports directory change via OSC 7 escape sequence
            // Modern shells (zsh, bash with config) send this automatically
            if let dir = directory {
                DispatchQueue.main.async {
                    self.parent.onDirectoryChange?(dir)
                }
            }
        }

        func processTerminated(source: TerminalView, exitCode: Int32?) {
            let code = exitCode ?? -1

            DispatchQueue.main.async {
                // Notify callback
                self.parent.onProcessExit?(code)

                // Log to agent manager
                self.parent.agentManager.appendConsole(
                    "Shell process exited with code \(code)",
                    source: .system
                )
            }
        }
    }
}

// MARK: - Convenience Extensions

extension SwiftTermView {
    /// Create a terminal view with automatic dark/light mode configuration
    static func automatic(
        agentManager: AgentManager,
        initialDirectory: String? = nil,
        onDirectoryChange: ((String) -> Void)? = nil
    ) -> SwiftTermView {
        let appearance = NSApp.effectiveAppearance
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        return SwiftTermView(
            agentManager: agentManager,
            initialDirectory: initialDirectory,
            configuration: isDark ? .dark : .light,
            onDirectoryChange: onDirectoryChange
        )
    }
}

// MARK: - Preview

#Preview {
    SwiftTermView(
        agentManager: AgentManager(),
        initialDirectory: FileManager.default.homeDirectoryForCurrentUser.path
    )
    .frame(width: 600, height: 400)
}

#else

// MARK: - Stub when SwiftTerm is not available

/// Placeholder configuration when SwiftTerm is not available
struct TerminalConfiguration {
    var fontSize: CGFloat = 12
    var fontFamily: String = "SF Mono"
    var backgroundColor: NSColor = NSColor(red: 0.1, green: 0.1, blue: 0.12, alpha: 1.0)
    var foregroundColor: NSColor = NSColor(white: 0.9, alpha: 1.0)
    var caretColor: NSColor = .systemGreen

    static var `default`: TerminalConfiguration { TerminalConfiguration() }
    static var light: TerminalConfiguration { TerminalConfiguration() }
    static var dark: TerminalConfiguration { TerminalConfiguration() }
}

/// Stub view when SwiftTerm package is not available
struct SwiftTermView: View {
    @ObservedObject var agentManager: AgentManager
    var initialDirectory: String?
    var configuration: TerminalConfiguration
    var onDirectoryChange: ((String) -> Void)?
    var onProcessExit: ((Int32) -> Void)?

    init(
        agentManager: AgentManager,
        initialDirectory: String? = nil,
        configuration: TerminalConfiguration = .default,
        onDirectoryChange: ((String) -> Void)? = nil,
        onProcessExit: ((Int32) -> Void)? = nil
    ) {
        self.agentManager = agentManager
        self.initialDirectory = initialDirectory
        self.configuration = configuration
        self.onDirectoryChange = onDirectoryChange
        self.onProcessExit = onProcessExit
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "terminal")
                .font(.system(size: 48))
                .foregroundColor(.secondary)

            Text("Terminal Not Available")
                .font(.headline)
                .foregroundColor(.primary)

            Text("Add SwiftTerm package to enable terminal:\nhttps://github.com/migueldeicaza/SwiftTerm")
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: configuration.backgroundColor))
    }

    /// Create a terminal view with automatic dark/light mode configuration
    static func automatic(
        agentManager: AgentManager,
        initialDirectory: String? = nil,
        onDirectoryChange: ((String) -> Void)? = nil
    ) -> SwiftTermView {
        let appearance = NSApp.effectiveAppearance
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        return SwiftTermView(
            agentManager: agentManager,
            initialDirectory: initialDirectory,
            configuration: isDark ? .dark : .light,
            onDirectoryChange: onDirectoryChange
        )
    }
}

#endif
