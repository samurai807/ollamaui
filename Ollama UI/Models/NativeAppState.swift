//
//  NativeAppState.swift
//  Ollama UI
//
//  Created by Claude on 1/30/26.
//

import Foundation
import AppKit
import SwiftUI

// MARK: - Native App Type

enum NativeAppType: String, Codable, CaseIterable {
    case terminal = "Terminal"
    case browser = "Browser"
    case ide = "IDE"
    case editor = "Editor"
    case other = "Other"

    var icon: String {
        switch self {
        case .terminal: return "terminal"
        case .browser: return "safari"
        case .ide: return "hammer"
        case .editor: return "doc.text"
        case .other: return "app"
        }
    }

    var color: AppColor {
        switch self {
        case .terminal: return .green
        case .browser: return .blue
        case .ide: return .purple
        case .editor: return .orange
        case .other: return .gray
        }
    }

    static func type(for bundleIdentifier: String) -> NativeAppType {
        switch bundleIdentifier {
        case "com.apple.Terminal":
            return .terminal
        case let id where id.contains("terminal") || id.contains("iterm"):
            return .terminal
        case "com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox", "com.microsoft.edgemac":
            return .browser
        case "com.apple.dt.Xcode", "com.jetbrains.intellij", "com.microsoft.VSCode":
            return .ide
        case "com.sublimetext.3", "com.sublimetext.4", "com.macromates.TextMate":
            return .editor
        default:
            return .other
        }
    }
}

// MARK: - Terminal Content

struct TerminalContent: Codable, Identifiable {
    let id: UUID
    let windowTitle: String
    let shellType: String
    let bufferContent: String
    let cursorPosition: CursorPosition?
    let cwd: String?
    let timestamp: Date
    let processId: pid_t

    init(
        id: UUID = UUID(),
        windowTitle: String,
        shellType: String,
        bufferContent: String,
        cursorPosition: CursorPosition? = nil,
        cwd: String? = nil,
        timestamp: Date = Date(),
        processId: pid_t
    ) {
        self.id = id
        self.windowTitle = windowTitle
        self.shellType = shellType
        self.bufferContent = bufferContent
        self.cursorPosition = cursorPosition
        self.cwd = cwd
        self.timestamp = timestamp
        self.processId = processId
    }

    private enum CodingKeys: String, CodingKey {
        case id, windowTitle, shellType, bufferContent, cursorPosition, cwd, timestamp, processId
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        windowTitle = try container.decode(String.self, forKey: .windowTitle)
        shellType = try container.decode(String.self, forKey: .shellType)
        bufferContent = try container.decode(String.self, forKey: .bufferContent)
        cursorPosition = try container.decodeIfPresent(CursorPosition.self, forKey: .cursorPosition)
        cwd = try container.decodeIfPresent(String.self, forKey: .cwd)
        timestamp = try container.decode(Date.self, forKey: .timestamp)
        // Decode pid_t as Int
        let pidInt = try container.decode(Int.self, forKey: .processId)
        processId = pid_t(pidInt)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(windowTitle, forKey: .windowTitle)
        try container.encode(shellType, forKey: .shellType)
        try container.encode(bufferContent, forKey: .bufferContent)
        try container.encodeIfPresent(cursorPosition, forKey: .cursorPosition)
        try container.encodeIfPresent(cwd, forKey: .cwd)
        try container.encode(timestamp, forKey: .timestamp)
        try container.encode(Int(processId), forKey: .processId)
    }
}

struct CursorPosition: Codable, Hashable {
    let row: Int
    let column: Int
}

// MARK: - Native App State

struct NativeAppState: Identifiable, Codable, Equatable {
    let id: String
    let bundleIdentifier: String
    let appName: String
    let pid: pid_t
    var isRunning: Bool
    var lastDetected: Date
    var appType: NativeAppType
    var contentSnapshot: String?
    var iconData: Data?

    init(
        id: String = UUID().uuidString,
        bundleIdentifier: String,
        appName: String,
        pid: pid_t,
        isRunning: Bool = true,
        lastDetected: Date = Date(),
        appType: NativeAppType,
        contentSnapshot: String? = nil,
        iconData: Data? = nil
    ) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.pid = pid
        self.isRunning = isRunning
        self.lastDetected = lastDetected
        self.appType = appType
        self.contentSnapshot = contentSnapshot
        self.iconData = iconData
    }

    var icon: NSImage? {
        guard let iconData = iconData else { return nil }
        return NSImage(data: iconData)
    }

    static func from(_ runningApp: NSRunningApplication) -> NativeAppState? {
        guard let bundleId = runningApp.bundleIdentifier,
              let localizedName = runningApp.localizedName else {
            return nil
        }

        let appType = NativeAppType.type(for: bundleId)
        let pid = runningApp.processIdentifier

        // Try to get app icon
        var iconData: Data?
        if let icon = runningApp.icon,
           let tiffData = icon.tiffRepresentation {
            iconData = tiffData
        }

        return NativeAppState(
            bundleIdentifier: bundleId,
            appName: localizedName,
            pid: pid,
            isRunning: true,
            appType: appType,
            iconData: iconData
        )
    }

    // MARK: - Equatable

    static func == (lhs: NativeAppState, rhs: NativeAppState) -> Bool {
        lhs.id == rhs.id &&
        lhs.bundleIdentifier == rhs.bundleIdentifier &&
        lhs.pid == rhs.pid &&
        lhs.isRunning == rhs.isRunning
    }
}

// MARK: - Helper Extensions

struct AppColor: Codable {
    let red: Double
    let green: Double
    let blue: Double
    let alpha: Double

    init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init(_ nsColor: NSColor) {
        // Convert to calibrated RGB color space
        let rgbColor = nsColor.usingColorSpace(.deviceRGB) ?? nsColor
        self.red = Double(rgbColor.redComponent)
        self.green = Double(rgbColor.greenComponent)
        self.blue = Double(rgbColor.blueComponent)
        self.alpha = Double(rgbColor.alphaComponent)
    }

    func toNSColor() -> NSColor {
        NSColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    func toSwiftUIColor() -> Color {
        Color(red: red, green: green, blue: blue, opacity: alpha)
    }

    static var green: AppColor { AppColor(red: 0.2, green: 0.8, blue: 0.4) }
    static var blue: AppColor { AppColor(red: 0.2, green: 0.5, blue: 1.0) }
    static var purple: AppColor { AppColor(red: 0.6, green: 0.3, blue: 0.9) }
    static var orange: AppColor { AppColor(red: 1.0, green: 0.6, blue: 0.2) }
    static var gray: AppColor { AppColor(red: 0.5, green: 0.5, blue: 0.5) }
}
