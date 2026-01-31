//
//  Ollama_UIApp.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 9/8/25.
//

import SwiftUI

@main
struct Ollama_UIApp: App {
    @StateObject private var themeManager = ThemeManager.shared

    init() {
        // Print outside DEBUG to verify init runs
        print("🚀 [App] Ollama_UIApp init started")

        #if DEBUG
        print("⚡️ [HotReload] DEBUG mode is ACTIVE")

        // Load InjectionIII bundle directly via dlopen
        let bundlePath = "/Applications/InjectionIII.app/Contents/Resources/macOSInjection.bundle/Contents/MacOS/macOSInjection"
        if let handle = dlopen(bundlePath, RTLD_NOW) {
            print("⚡️ [HotReload] ✅ InjectionIII loaded successfully!")
        } else if let error = dlerror() {
            print("⚡️ [HotReload] ❌ dlopen error: \(String(cString: error))")
        } else {
            print("⚡️ [HotReload] ❌ dlopen failed (unknown error)")
        }
        #else
        print("⚠️ [App] Running in RELEASE mode - hot reload disabled")
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(themeManager)
                .preferredColorScheme(themeManager.effectiveColorScheme == .dark ? .dark : .light)
                .accentColor(themeManager.settings.accentColor.color)
        }
        .windowStyle(.automatic)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Chat") {
                    NotificationCenter.default.post(name: .newChat, object: nil)
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("New Project") {
                    NotificationCenter.default.post(name: .newProject, object: nil)
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])

                Divider()
            }

            CommandGroup(after: .newItem) {
                Button("Search Chats") {
                    NotificationCenter.default.post(name: .searchChats, object: nil)
                }
                .keyboardShortcut("f", modifiers: .command)
            }

            CommandMenu("View") {
                Button("Toggle Memory Panel") {
                    NotificationCenter.default.post(name: .toggleMemory, object: nil)
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])

                Button("Toggle Models") {
                    NotificationCenter.default.post(name: .toggleModels, object: nil)
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])

                Button("Toggle Native Apps") {
                    NotificationCenter.default.post(name: .toggleNativeApps, object: nil)
                }
                .keyboardShortcut("a", modifiers: [.command, .shift])

                Divider()

                Button("Focus Chat Input") {
                    NotificationCenter.default.post(name: .focusChatInput, object: nil)
                }
                .keyboardShortcut("i", modifiers: .command)
            }

            CommandGroup(after: .appSettings) {
                Button("Settings...") {
                    NotificationCenter.default.post(name: .openSettings, object: nil)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}

extension Notification.Name {
    static let newChat = Notification.Name("newChat")
    static let newProject = Notification.Name("newProject")
    static let searchChats = Notification.Name("searchChats")
    static let openSettings = Notification.Name("openSettings")
    static let toggleMemory = Notification.Name("toggleMemory")
    static let toggleModels = Notification.Name("toggleModels")
    static let toggleNativeApps = Notification.Name("toggleNativeApps")
    static let focusChatInput = Notification.Name("focusChatInput")
}
