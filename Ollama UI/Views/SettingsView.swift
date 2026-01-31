//
//  SettingsView.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 12/27/24.
//

import SwiftUI

struct SettingsView: View {
    @StateObject private var themeManager = ThemeManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab = "appearance"
    
    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Settings")
                    .font(.largeTitle)
                    .bold()
                
                Spacer()
                
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding()
            
            Divider()
            
            // Tab Selection
            HStack(spacing: 20) {
                SettingsTab(
                    icon: "paintbrush",
                    title: "Appearance",
                    isSelected: selectedTab == "appearance",
                    action: { selectedTab = "appearance" }
                )
                
                SettingsTab(
                    icon: "textformat",
                    title: "Typography",
                    isSelected: selectedTab == "typography",
                    action: { selectedTab = "typography" }
                )
                
                SettingsTab(
                    icon: "gearshape",
                    title: "General",
                    isSelected: selectedTab == "general",
                    action: { selectedTab = "general" }
                )
                
                Spacer()
            }
            .padding()
            
            Divider()
            
            // Content
            ScrollView {
                VStack(spacing: 24) {
                    switch selectedTab {
                    case "appearance":
                        AppearanceSettings(themeManager: themeManager)
                    case "typography":
                        TypographySettings(themeManager: themeManager)
                    case "general":
                        GeneralSettings(themeManager: themeManager)
                    default:
                        EmptyView()
                    }
                }
                .padding()
            }
        }
        .frame(width: 600, height: 500)
        .themedBackground()
    }
}

struct SettingsTab: View {
    let icon: String
    let title: String
    let isSelected: Bool
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.title2)
                Text(title)
                    .font(.caption)
            }
            .foregroundColor(isSelected ? .accentColor : .secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                isSelected ? Color.accentColor.opacity(0.1) : Color.clear
            )
            .cornerRadius(8)
        }
        .buttonStyle(.plain)
    }
}

struct AppearanceSettings: View {
    @ObservedObject var themeManager: ThemeManager
    
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            GroupBox("Theme") {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Appearance", selection: $themeManager.settings.mode) {
                        ForEach(ThemeMode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    
                    Text("Choose between light and dark appearance, or use automatic to match your system settings.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 8)
            }
            
            GroupBox("Accent Color") {
                VStack(alignment: .leading, spacing: 12) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 80))], spacing: 12) {
                        ForEach(AccentColor.allCases, id: \.self) { color in
                            Button(action: { themeManager.settings.accentColor = color }) {
                                VStack {
                                    Circle()
                                        .fill(color.color)
                                        .frame(width: 40, height: 40)
                                        .overlay(
                                            Circle()
                                                .stroke(
                                                    themeManager.settings.accentColor == color ? Color.primary : Color.clear,
                                                    lineWidth: 2
                                                )
                                        )
                                    Text(color.rawValue)
                                        .font(.caption)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    
                    Text("Select an accent color for buttons and interactive elements.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 8)
            }
            
            GroupBox("Layout Density") {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Density", selection: $themeManager.settings.density) {
                        ForEach(DensityMode.allCases, id: \.self) { density in
                            Text(density.rawValue).tag(density)
                        }
                    }
                    .pickerStyle(.segmented)
                    
                    Text("Adjust the spacing and padding throughout the interface.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 8)
            }
            
            GroupBox("Accessibility") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("High Contrast", isOn: $themeManager.settings.highContrast)
                    Toggle("Reduce Motion", isOn: $themeManager.settings.reducedMotion)
                    
                    Text("Enable accessibility features for better visibility and reduced animations.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 8)
            }
        }
    }
}

struct TypographySettings: View {
    @ObservedObject var themeManager: ThemeManager
    @State private var previewText = "The quick brown fox jumps over the lazy dog.\n1234567890"
    
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            GroupBox("Font Settings") {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("Font Size")
                        Slider(value: $themeManager.settings.fontSize, in: 10...20, step: 1)
                        Text("\(Int(themeManager.settings.fontSize)) pt")
                            .monospacedDigit()
                            .frame(width: 50)
                    }
                    
                    Picker("Font Family", selection: $themeManager.settings.fontFamily) {
                        Text("System").tag("System")
                        Text("SF Pro").tag("SF Pro Text")
                        Text("New York").tag("New York")
                        Text("Helvetica Neue").tag("Helvetica Neue")
                        Text("Arial").tag("Arial")
                    }
                    
                    Toggle("Use Monospaced Digits", isOn: $themeManager.settings.useMonospacedDigits)
                        .help("Makes numbers align vertically for better readability")
                }
                .padding(.vertical, 8)
            }
            
            GroupBox("Preview") {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Regular Text")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    
                    Text(previewText)
                        .font(themeManager.font())
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(themeManager.secondaryBackgroundColor)
                        .cornerRadius(8)
                    
                    Text("Code Block")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    
                    Text("func hello() -> String {\n    return \"Hello, World!\"\n}")
                        .font(themeManager.font(monospaced: true))
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(themeManager.codeBlockBackground)
                        .cornerRadius(8)
                }
                .padding(.vertical, 8)
            }
        }
    }
}

struct GeneralSettings: View {
    @ObservedObject var themeManager: ThemeManager
    @AppStorage("autoSaveInterval") private var autoSaveInterval = 30
    @AppStorage("confirmDelete") private var confirmDelete = true
    @AppStorage("soundEffects") private var soundEffects = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            GroupBox("Animations") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Enable Animations", isOn: $themeManager.settings.animationsEnabled)
                    
                    if themeManager.settings.animationsEnabled {
                        HStack {
                            Text("Animation Speed")
                            Slider(value: .constant(1.0), in: 0.5...2.0)
                                .disabled(true)
                            Text("Normal")
                                .foregroundColor(.secondary)
                        }
                    }
                    
                    Text("Control interface animations and transitions.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 8)
            }
            
            GroupBox("Chat Settings") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Auto-save Interval")
                        Picker("", selection: $autoSaveInterval) {
                            Text("10 seconds").tag(10)
                            Text("30 seconds").tag(30)
                            Text("1 minute").tag(60)
                            Text("5 minutes").tag(300)
                        }
                        .labelsHidden()
                    }
                    
                    Toggle("Confirm Before Deleting Chats", isOn: $confirmDelete)
                    Toggle("Sound Effects", isOn: $soundEffects)
                    
                    Text("Configure chat behavior and safety features.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 8)
            }
            
            GroupBox("About") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text("1.0.0")
                            .foregroundColor(.secondary)
                    }
                    
                    HStack {
                        Text("Build")
                        Spacer()
                        Text("100")
                            .foregroundColor(.secondary)
                    }
                    
                    HStack {
                        Text("Storage Location")
                        Spacer()
                        Button("Show in Finder") {
                            showStorageInFinder()
                        }
                        .buttonStyle(.link)
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }
    
    private func showStorageInFinder() {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("OllamaChat")
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: url.path)
    }
}