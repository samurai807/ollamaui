//
//  MemoryManager.swift
//  Ollama UI
//
//  Created by Claude on 12/30/25.
//

import Foundation
import SwiftUI

@MainActor
class MemoryManager: ObservableObject {
    static let shared = MemoryManager()

    @Published var memories: [Memory] = []
    @Published var isEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "memoryEnabled")
        }
    }
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let persistence = PersistenceManager.shared

    init() {
        isEnabled = UserDefaults.standard.bool(forKey: "memoryEnabled")
        // Default to true if not set
        if !UserDefaults.standard.bool(forKey: "memoryEnabledSet") {
            isEnabled = true
            UserDefaults.standard.set(true, forKey: "memoryEnabledSet")
        }

        Task {
            await loadMemories()
        }
    }

    // MARK: - CRUD Operations

    func loadMemories() async {
        isLoading = true
        defer { isLoading = false }

        do {
            memories = try await persistence.loadMemories()
        } catch {
            errorMessage = "Failed to load memories: \(error.localizedDescription)"
            print("Error loading memories: \(error)")
        }
    }

    @discardableResult
    func createMemory(content: String, category: MemoryCategory = .other) -> Memory {
        let memory = Memory(content: content, category: category)
        memories.insert(memory, at: 0)

        Task {
            do {
                try await persistence.saveMemory(memory)
            } catch {
                errorMessage = "Failed to save memory: \(error.localizedDescription)"
                print("Error saving memory: \(error)")
            }
        }

        return memory
    }

    func updateMemory(_ memory: Memory) {
        var updatedMemory = memory
        updatedMemory.updatedAt = Date()

        if let index = memories.firstIndex(where: { $0.id == memory.id }) {
            memories[index] = updatedMemory
        }

        Task {
            do {
                try await persistence.saveMemory(updatedMemory)
            } catch {
                errorMessage = "Failed to update memory: \(error.localizedDescription)"
                print("Error updating memory: \(error)")
            }
        }
    }

    func deleteMemory(_ memory: Memory) {
        memories.removeAll { $0.id == memory.id }

        Task {
            do {
                try await persistence.deleteMemory(memory.id)
            } catch {
                errorMessage = "Failed to delete memory: \(error.localizedDescription)"
                print("Error deleting memory: \(error)")
            }
        }
    }

    func toggleMemory(_ memory: Memory) {
        var updatedMemory = memory
        updatedMemory.isActive.toggle()
        updateMemory(updatedMemory)
    }

    func clearAllMemories() {
        memories.removeAll()

        Task {
            do {
                try await persistence.clearAllMemories()
            } catch {
                errorMessage = "Failed to clear memories: \(error.localizedDescription)"
                print("Error clearing memories: \(error)")
            }
        }
    }

    // MARK: - Memory Context Building

    func buildMemoryContext() -> String {
        guard isEnabled else { return "" }

        let activeMemories = memories.filter { $0.isActive }
        guard !activeMemories.isEmpty else { return "" }

        var context = "## What I Know About You\n\n"

        // Group by category
        let grouped = Dictionary(grouping: activeMemories) { $0.category }

        for category in MemoryCategory.allCases {
            guard let categoryMemories = grouped[category], !categoryMemories.isEmpty else { continue }

            context += "**\(category.rawValue):**\n"
            for memory in categoryMemories {
                context += "- \(memory.content)\n"
            }
            context += "\n"
        }

        return context
    }

    // MARK: - Helpers

    func activeMemories() -> [Memory] {
        memories.filter { $0.isActive }
    }

    func memoriesByCategory() -> [MemoryCategory: [Memory]] {
        Dictionary(grouping: memories) { $0.category }
    }

    func searchMemories(query: String) -> [Memory] {
        guard !query.isEmpty else { return memories }
        return memories.filter { $0.content.localizedCaseInsensitiveContains(query) }
    }

    var activeCount: Int {
        memories.filter { $0.isActive }.count
    }

    var totalCount: Int {
        memories.count
    }
}
