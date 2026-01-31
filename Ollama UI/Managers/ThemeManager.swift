//
//  ThemeManager.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 12/27/24.
//

import SwiftUI
import AppKit

enum ThemeMode: String, CaseIterable, Codable {
    case light = "Light"
    case dark = "Dark"
    case auto = "Auto"
}

enum AccentColor: String, CaseIterable, Codable {
    case blue = "Blue"
    case purple = "Purple"
    case pink = "Pink"
    case red = "Red"
    case orange = "Orange"
    case yellow = "Yellow"
    case green = "Green"
    case mint = "Mint"
    case teal = "Teal"
    case cyan = "Cyan"
    case indigo = "Indigo"
    
    var color: Color {
        switch self {
        case .blue: return .blue
        case .purple: return .purple
        case .pink: return .pink
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .mint: return .mint
        case .teal: return .teal
        case .cyan: return .cyan
        case .indigo: return .indigo
        }
    }
}

enum DensityMode: String, CaseIterable, Codable {
    case compact = "Compact"
    case comfortable = "Comfortable"
    case spacious = "Spacious"
    
    var spacing: CGFloat {
        switch self {
        case .compact: return 4
        case .comfortable: return 8
        case .spacious: return 12
        }
    }
    
    var padding: CGFloat {
        switch self {
        case .compact: return 8
        case .comfortable: return 12
        case .spacious: return 16
        }
    }
    
    var fontSize: CGFloat {
        switch self {
        case .compact: return 12
        case .comfortable: return 14
        case .spacious: return 16
        }
    }
}

struct ThemeSettings: Codable {
    var mode: ThemeMode = .auto
    var accentColor: AccentColor = .blue
    var density: DensityMode = .comfortable
    var fontSize: CGFloat = 14
    var fontFamily: String = "System"
    var useMonospacedDigits: Bool = true
    var animationsEnabled: Bool = true
    var reducedMotion: Bool = false
    var highContrast: Bool = false
}

@MainActor
class ThemeManager: ObservableObject {
    static let shared = ThemeManager()
    
    @Published var settings: ThemeSettings {
        didSet {
            saveSettings()
            applyTheme()
        }
    }
    
    @Published var effectiveColorScheme: ColorScheme = .light
    
    private let userDefaults = UserDefaults.standard
    private let settingsKey = "ThemeSettings"
    
    init() {
        // Load saved settings
        if let data = userDefaults.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(ThemeSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = ThemeSettings()
        }
        
        // Apply theme on init
        applyTheme()
        
        // Observe system appearance changes
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(systemAppearanceChanged),
            name: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil
        )
    }
    
    private func saveSettings() {
        if let encoded = try? JSONEncoder().encode(settings) {
            userDefaults.set(encoded, forKey: settingsKey)
        }
    }
    
    @objc private func systemAppearanceChanged() {
        if settings.mode == .auto {
            updateEffectiveColorScheme()
        }
    }
    
    private func applyTheme() {
        updateEffectiveColorScheme()
        updateAccentColor()
    }
    
    private func updateEffectiveColorScheme() {
        switch settings.mode {
        case .light:
            effectiveColorScheme = .light
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            effectiveColorScheme = .dark
            NSApp.appearance = NSAppearance(named: .darkAqua)
        case .auto:
            let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            effectiveColorScheme = isDark ? .dark : .light
            NSApp.appearance = nil // Use system setting
        }
    }
    
    private func updateAccentColor() {
        // Note: macOS doesn't allow programmatic accent color changes
        // This would need to be handled through SwiftUI modifiers
    }
    
    // Convenience computed properties for common theme values
    var backgroundColor: Color {
        effectiveColorScheme == .dark
            ? Color(red: 0.05, green: 0.06, blue: 0.08)
            : Color(white: 0.98)
    }
    
    var secondaryBackgroundColor: Color {
        effectiveColorScheme == .dark
            ? Color(red: 0.09, green: 0.1, blue: 0.13)
            : Color(white: 0.95)
    }
    
    var tertiaryBackgroundColor: Color {
        effectiveColorScheme == .dark
            ? Color(red: 0.12, green: 0.13, blue: 0.17)
            : Color(white: 0.92)
    }
    
    var primaryTextColor: Color {
        effectiveColorScheme == .dark ? .white : .black
    }
    
    var secondaryTextColor: Color {
        Color.secondary
    }
    
    var dividerColor: Color {
        effectiveColorScheme == .dark ? Color(white: 0.3) : Color(white: 0.85)
    }
    
    var codeBlockBackground: Color {
        effectiveColorScheme == .dark ? Color(white: 0.05) : Color(white: 0.96)
    }
    
    var successColor: Color {
        .green
    }
    
    var warningColor: Color {
        .orange
    }
    
    var errorColor: Color {
        .red
    }
    
    // Animation duration based on settings
    var animationDuration: Double {
        guard settings.animationsEnabled && !settings.reducedMotion else { return 0 }
        return 0.3
    }
    
    // Font with user preferences
    func font(size: CGFloat? = nil, weight: Font.Weight = .regular, monospaced: Bool = false) -> Font {
        let actualSize = size ?? settings.fontSize
        
        if monospaced {
            return .custom("SF Mono", size: actualSize).weight(weight)
        }
        
        switch settings.fontFamily {
        case "System":
            return .system(size: actualSize, weight: weight, design: settings.useMonospacedDigits ? .rounded : .default)
        default:
            return .custom(settings.fontFamily, size: actualSize).weight(weight)
        }
    }
}

// Theme-aware view modifiers
struct ThemedBackground: ViewModifier {
    @ObservedObject private var theme = ThemeManager.shared
    let level: Int // 1 = primary, 2 = secondary, 3 = tertiary
    
    func body(content: Content) -> some View {
        content.background(
            level == 1 ? theme.backgroundColor :
            level == 2 ? theme.secondaryBackgroundColor :
            theme.tertiaryBackgroundColor
        )
    }
}

struct ThemedCard: ViewModifier {
    @ObservedObject private var theme = ThemeManager.shared
    
    func body(content: Content) -> some View {
        content
            .padding(theme.settings.density.padding)
            .background(theme.secondaryBackgroundColor)
            .cornerRadius(8)
            .shadow(
                color: theme.effectiveColorScheme == .dark ? .clear : .black.opacity(0.1),
                radius: 4,
                x: 0,
                y: 2
            )
    }
}

struct ThemedButton: ViewModifier {
    @ObservedObject private var theme = ThemeManager.shared
    let style: ButtonStyleType
    
    enum ButtonStyleType {
        case primary, secondary, destructive
    }
    
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, theme.settings.density.padding)
            .padding(.vertical, theme.settings.density.padding / 2)
            .background(buttonBackground)
            .foregroundColor(buttonForeground)
            .cornerRadius(6)
    }
    
    private var buttonBackground: Color {
        switch style {
        case .primary:
            return theme.settings.accentColor.color
        case .secondary:
            return theme.secondaryBackgroundColor
        case .destructive:
            return theme.errorColor
        }
    }
    
    private var buttonForeground: Color {
        switch style {
        case .primary, .destructive:
            return .white
        case .secondary:
            return theme.primaryTextColor
        }
    }
}

// View extensions for easy theme application
extension View {
    func themedBackground(_ level: Int = 1) -> some View {
        modifier(ThemedBackground(level: level))
    }
    
    func themedCard() -> some View {
        modifier(ThemedCard())
    }
    
    func themedButton(_ style: ThemedButton.ButtonStyleType = .primary) -> some View {
        modifier(ThemedButton(style: style))
    }
    
    func themedAnimation<V>(_ value: V) -> some View where V: Equatable {
        self.animation(
            ThemeManager.shared.settings.animationsEnabled ?
                .easeInOut(duration: ThemeManager.shared.animationDuration) : nil,
            value: value
        )
    }
}
