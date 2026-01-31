//
//  Project.swift
//  Ollama UI
//
//  Created by Claude on 12/30/25.
//

import Foundation
import SwiftUI

struct Project: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var icon: String           // SF Symbol name
    var color: String          // Hex color string
    var customInstructions: String
    var isExpanded: Bool
    var sortOrder: Int
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        name: String = "New Project",
        icon: String = "folder.fill",
        color: String = "#007AFF",
        customInstructions: String = "",
        isExpanded: Bool = true,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.color = color
        self.customInstructions = customInstructions
        self.isExpanded = isExpanded
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    // Convert hex color string to SwiftUI Color
    var swiftUIColor: Color {
        Color(hex: color) ?? .blue
    }

    // Mutating update helper
    mutating func touch() {
        updatedAt = Date()
    }
}

// MARK: - Color Extension for Hex Support

extension Color {
    init?(hex: String) {
        var hexSanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        hexSanitized = hexSanitized.replacingOccurrences(of: "#", with: "")

        var rgb: UInt64 = 0

        guard Scanner(string: hexSanitized).scanHexInt64(&rgb) else {
            return nil
        }

        let length = hexSanitized.count

        switch length {
        case 6:
            self.init(
                red: Double((rgb & 0xFF0000) >> 16) / 255.0,
                green: Double((rgb & 0x00FF00) >> 8) / 255.0,
                blue: Double(rgb & 0x0000FF) / 255.0
            )
        case 8:
            self.init(
                red: Double((rgb & 0xFF000000) >> 24) / 255.0,
                green: Double((rgb & 0x00FF0000) >> 16) / 255.0,
                blue: Double((rgb & 0x0000FF00) >> 8) / 255.0,
                opacity: Double(rgb & 0x000000FF) / 255.0
            )
        default:
            return nil
        }
    }

    func toHex() -> String? {
        guard let components = NSColor(self).cgColor.components else { return nil }

        let r = components.count > 0 ? components[0] : 0
        let g = components.count > 1 ? components[1] : 0
        let b = components.count > 2 ? components[2] : 0

        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

// MARK: - Preset Colors for Projects

extension Project {
    static let presetColors: [(name: String, hex: String)] = [
        ("Blue", "#007AFF"),
        ("Purple", "#AF52DE"),
        ("Pink", "#FF2D55"),
        ("Red", "#FF3B30"),
        ("Orange", "#FF9500"),
        ("Yellow", "#FFCC00"),
        ("Green", "#34C759"),
        ("Teal", "#5AC8FA"),
        ("Indigo", "#5856D6"),
        ("Gray", "#8E8E93")
    ]

    static let presetIcons: [String] = [
        "folder.fill",
        "doc.text.fill",
        "brain.head.profile",
        "lightbulb.fill",
        "hammer.fill",
        "wrench.and.screwdriver.fill",
        "graduationcap.fill",
        "book.fill",
        "terminal.fill",
        "laptopcomputer",
        "iphone",
        "globe",
        "chart.bar.fill",
        "paintbrush.fill",
        "music.note",
        "photo.fill",
        "video.fill",
        "gamecontroller.fill",
        "cart.fill",
        "heart.fill",
        "star.fill",
        "flag.fill"
    ]
}
