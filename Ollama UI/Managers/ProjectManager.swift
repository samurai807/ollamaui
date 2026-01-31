//
//  ProjectManager.swift
//  Ollama UI
//
//  Created by Claude on 12/30/25.
//

import Foundation
import SwiftUI

@MainActor
class ProjectManager: ObservableObject {
    @Published var projects: [Project] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let persistence = PersistenceManager.shared

    init() {
        Task {
            await loadProjects()
        }
    }

    // MARK: - CRUD Operations

    func loadProjects() async {
        isLoading = true
        defer { isLoading = false }

        do {
            projects = try await persistence.loadProjects()
        } catch {
            errorMessage = "Failed to load projects: \(error.localizedDescription)"
            print("Error loading projects: \(error)")
        }
    }

    @discardableResult
    func createProject(name: String, icon: String = "folder.fill", color: String = "#007AFF") -> Project {
        let project = Project(
            name: name,
            icon: icon,
            color: color,
            sortOrder: projects.count
        )

        projects.insert(project, at: 0)

        Task {
            do {
                try await persistence.saveProject(project)
            } catch {
                errorMessage = "Failed to save project: \(error.localizedDescription)"
                print("Error saving project: \(error)")
            }
        }

        return project
    }

    func updateProject(_ project: Project) {
        var updatedProject = project
        updatedProject.updatedAt = Date()

        if let index = projects.firstIndex(where: { $0.id == project.id }) {
            projects[index] = updatedProject
        }

        Task {
            do {
                try await persistence.saveProject(updatedProject)
            } catch {
                errorMessage = "Failed to update project: \(error.localizedDescription)"
                print("Error updating project: \(error)")
            }
        }
    }

    func deleteProject(_ project: Project) {
        projects.removeAll { $0.id == project.id }

        Task {
            do {
                try await persistence.deleteProject(project.id)
            } catch {
                errorMessage = "Failed to delete project: \(error.localizedDescription)"
                print("Error deleting project: \(error)")
            }
        }
    }

    // MARK: - Project-Chat Association

    func chatsForProject(_ projectId: UUID, from chats: [Chat]) -> [Chat] {
        chats.filter { $0.projectId == projectId && !$0.isPinned }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func uncategorizedChats(from chats: [Chat]) -> [Chat] {
        chats.filter { $0.projectId == nil && !$0.isPinned }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func moveChat(_ chatId: UUID, toProject projectId: UUID?) async {
        do {
            try await persistence.updateChatProject(chatId, projectId: projectId)
        } catch {
            errorMessage = "Failed to move chat: \(error.localizedDescription)"
            print("Error moving chat: \(error)")
        }
    }

    // MARK: - Project State Management

    func toggleExpanded(_ project: Project) {
        var updatedProject = project
        updatedProject.isExpanded.toggle()
        updateProject(updatedProject)
    }

    func reorderProjects(from source: IndexSet, to destination: Int) {
        projects.move(fromOffsets: source, toOffset: destination)

        // Update sort orders
        for (index, var project) in projects.enumerated() {
            project.sortOrder = index
            Task {
                try? await persistence.saveProject(project)
            }
        }
    }

    // MARK: - Helpers

    func project(for id: UUID?) -> Project? {
        guard let id = id else { return nil }
        return projects.first { $0.id == id }
    }
}
