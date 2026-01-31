//
//  Memory.swift
//  Ollama UI
//
//  Created by Claude on 12/30/25.
//

import Foundation
import SwiftUI

struct Memory: Identifiable, Codable, Equatable {
    let id: UUID
    var content: String
    var category: MemoryCategory
    var isActive: Bool
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        content: String,
        category: MemoryCategory = .other,
        isActive: Bool = true,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.content = content
        self.category = category
        self.isActive = isActive
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    mutating func touch() {
        updatedAt = Date()
    }
}

// MARK: - Memory Category

enum MemoryCategory: String, Codable, CaseIterable {
    case preference = "Preference"
    case personal = "Personal"
    case project = "Project"
    case technical = "Technical"
    case other = "Other"

    var icon: String {
        switch self {
        case .preference: return "slider.horizontal.3"
        case .personal: return "person.fill"
        case .project: return "folder.fill"
        case .technical: return "hammer.fill"
        case .other: return "ellipsis.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .preference: return .blue
        case .personal: return .purple
        case .project: return .orange
        case .technical: return .green
        case .other: return .gray
        }
    }

    var description: String {
        switch self {
        case .preference: return "User preferences like response style, formatting"
        case .personal: return "Personal information about the user"
        case .project: return "Information about current projects"
        case .technical: return "Technical preferences, languages, frameworks"
        case .other: return "Other relevant information"
        }
    }
}

// MARK: - Sample Memories

extension Memory {
    static let samples: [Memory] = [
        Memory(content: "Prefers concise, direct answers", category: .preference),
        Memory(content: "Is a software developer", category: .personal),
        Memory(content: "Working on an Ollama UI macOS app", category: .project),
        Memory(content: "Uses SwiftUI and Swift", category: .technical)
    ]
}
