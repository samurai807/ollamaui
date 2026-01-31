//
//  FileSystemState.swift
//  Ollama UI
//
//  Observable state manager for the file browser
//

import Foundation
import SwiftUI

/// Manages the state of the file browser
@MainActor
class FileSystemState: ObservableObject {
    @Published var rootNode: FileSystemNode? {
        didSet { invalidateFilterCache() }
    }
    @Published var selectedPath: String?
    @Published var currentDirectory: String = ""
    @Published var searchQuery: String = "" {
        didSet { invalidateFilterCache() }
    }
    @Published var sortOrder: FileSortOrder = .name {
        didSet { invalidateFilterCache() }
    }
    @Published var isLoading: Bool = false
    @Published var error: String?
    @Published var fileContent: String = ""
    @Published var isLoadingContent: Bool = false

    private(set) var workspacePath: String
    private(set) var rootDisplayName: String
    private let fileManager = FileManager.default

    // MARK: - Filter Cache
    private var cachedFilteredChildren: [FileSystemNode]?
    private var cacheKey: String = ""

    private func invalidateFilterCache() {
        cachedFilteredChildren = nil
    }

    init(workspacePath: String, rootDisplayName: String = "workspace") {
        self.workspacePath = workspacePath
        self.rootDisplayName = rootDisplayName
    }

    /// Update the workspace path - used when the workspace becomes available after init
    func updateWorkspacePath(_ newPath: String, rootDisplayName: String = "workspace") {
        guard newPath != workspacePath || self.rootDisplayName != rootDisplayName else { return }
        guard !newPath.isEmpty else { return }
        workspacePath = newPath
        self.rootDisplayName = rootDisplayName
        // Reset state when workspace changes
        rootNode = nil
        selectedPath = nil
        currentDirectory = ""
        fileContent = ""
        error = nil
    }

    // MARK: - Breadcrumb

    /// Components for breadcrumb navigation - shows path to selected file or current directory
    var breadcrumbComponents: [(name: String, path: String)] {
        var result: [(String, String)] = [(rootDisplayName, "")]

        // Use selected file's path if available, otherwise use current directory
        let pathToShow = selectedPath ?? currentDirectory
        guard !pathToShow.isEmpty else { return result }

        var currentPath = ""
        for component in pathToShow.components(separatedBy: "/") where !component.isEmpty {
            currentPath = currentPath.isEmpty ? component : "\(currentPath)/\(component)"
            result.append((component, currentPath))
        }
        return result
    }

    // MARK: - Filtered Nodes

    /// Nodes filtered by search query (cached for performance)
    var filteredChildren: [FileSystemNode] {
        // Return cached result if available
        if let cached = cachedFilteredChildren {
            return cached
        }

        guard let root = rootNode, let children = root.children else { return [] }

        let result: [FileSystemNode]
        if searchQuery.isEmpty {
            result = sortNodes(children)
        } else {
            let query = searchQuery.lowercased()
            result = sortNodes(filterNodes(children, query: query))
        }

        // Cache the result (use nonisolated to avoid mutation in getter)
        // We'll set it via a side effect since this is a computed property
        Task { @MainActor [weak self] in
            self?.cachedFilteredChildren = result
        }

        return result
    }

    private func filterNodes(_ nodes: [FileSystemNode], query: String) -> [FileSystemNode] {
        var result: [FileSystemNode] = []

        for node in nodes {
            if node.name.lowercased().contains(query) {
                result.append(node)
            } else if let children = node.children {
                let filteredChildren = filterNodes(children, query: query)
                if !filteredChildren.isEmpty {
                    var nodeCopy = node
                    nodeCopy.children = filteredChildren
                    nodeCopy.isExpanded = true
                    result.append(nodeCopy)
                }
            }
        }

        return result
    }

    private func sortNodes(_ nodes: [FileSystemNode]) -> [FileSystemNode] {
        nodes.sorted { lhs, rhs in
            // Directories first
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory
            }

            switch sortOrder {
            case .name:
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case .date:
                let lhsDate = lhs.modificationDate ?? .distantPast
                let rhsDate = rhs.modificationDate ?? .distantPast
                return lhsDate > rhsDate
            case .size:
                return (lhs.fileSize ?? 0) > (rhs.fileSize ?? 0)
            case .type:
                return lhs.fileExtension.localizedCaseInsensitiveCompare(rhs.fileExtension) == .orderedAscending
            }
        }
    }

    // MARK: - Directory Operations

    /// Load the root directory
    func loadRootDirectory() async {
        await loadDirectory(at: "")
    }

    /// Load contents of a directory
    func loadDirectory(at path: String) async {
        isLoading = true
        error = nil

        let fullPath = path.isEmpty
            ? workspacePath
            : (workspacePath as NSString).appendingPathComponent(path)

        do {
            let contents = try fileManager.contentsOfDirectory(atPath: fullPath)
            var nodes: [FileSystemNode] = []

            for item in contents where !item.hasPrefix(".") {
                let itemPath = (fullPath as NSString).appendingPathComponent(item)
                let relativePath = path.isEmpty ? item : "\(path)/\(item)"

                var isDirectory: ObjCBool = false
                fileManager.fileExists(atPath: itemPath, isDirectory: &isDirectory)

                let attributes = try? fileManager.attributesOfItem(atPath: itemPath)

                nodes.append(FileSystemNode(
                    id: relativePath,
                    name: item,
                    relativePath: relativePath,
                    isDirectory: isDirectory.boolValue,
                    fileSize: attributes?[.size] as? Int64,
                    modificationDate: attributes?[.modificationDate] as? Date,
                    fileExtension: (item as NSString).pathExtension,
                    children: isDirectory.boolValue ? nil : []
                ))
            }

            if path.isEmpty {
                rootNode = FileSystemNode(
                    id: "",
                    name: "workspace",
                    relativePath: "",
                    isDirectory: true,
                    children: nodes,
                    isExpanded: true
                )
            } else {
                updateNodeChildren(at: path, with: nodes)
            }

            currentDirectory = path
            isLoading = false

        } catch {
            self.error = error.localizedDescription
            isLoading = false
        }
    }

    /// Expand a directory node to show its contents
    func expandNode(_ node: FileSystemNode) async {
        guard node.isDirectory else { return }

        // Mark as loading
        updateNodeLoading(at: node.relativePath, isLoading: true)

        let fullPath = (workspacePath as NSString).appendingPathComponent(node.relativePath)

        do {
            let contents = try fileManager.contentsOfDirectory(atPath: fullPath)
            var children: [FileSystemNode] = []

            for item in contents where !item.hasPrefix(".") {
                let itemPath = (fullPath as NSString).appendingPathComponent(item)
                let relativePath = node.relativePath.isEmpty ? item : "\(node.relativePath)/\(item)"

                var isDirectory: ObjCBool = false
                fileManager.fileExists(atPath: itemPath, isDirectory: &isDirectory)

                let attributes = try? fileManager.attributesOfItem(atPath: itemPath)

                children.append(FileSystemNode(
                    id: relativePath,
                    name: item,
                    relativePath: relativePath,
                    isDirectory: isDirectory.boolValue,
                    fileSize: attributes?[.size] as? Int64,
                    modificationDate: attributes?[.modificationDate] as? Date,
                    fileExtension: (item as NSString).pathExtension,
                    children: isDirectory.boolValue ? nil : []
                ))
            }

            updateNodeChildren(at: node.relativePath, with: children)
            updateNodeExpanded(at: node.relativePath, isExpanded: true)

        } catch {
            self.error = error.localizedDescription
        }

        updateNodeLoading(at: node.relativePath, isLoading: false)
    }

    /// Collapse a directory node
    func collapseNode(_ node: FileSystemNode) {
        updateNodeExpanded(at: node.relativePath, isExpanded: false)
    }

    /// Toggle expand/collapse for a node
    func toggleNode(_ node: FileSystemNode) async {
        if node.isExpanded {
            collapseNode(node)
        } else {
            await expandNode(node)
        }
    }

    /// Navigate to a specific path and expand ancestor folders
    func navigateTo(_ path: String) {
        let fullPath = (workspacePath as NSString).appendingPathComponent(path)

        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: fullPath, isDirectory: &isDirectory) else {
            error = "Path not found: \(path)"
            return
        }

        if isDirectory.boolValue {
            // Navigate to directory
            Task {
                await loadDirectory(at: path)
            }
            selectedPath = nil
            fileContent = ""
        } else {
            // Expand ancestor folders and select file
            Task {
                await expandToPath(path)
                selectedPath = path
                loadFileContent(at: path)
            }
        }
    }

    /// Expand all ancestor folders to reveal a path
    func expandToPath(_ path: String) async {
        // Get all ancestor folder paths
        let components = path.components(separatedBy: "/")
        guard components.count > 1 else {
            // File is at root level, no expansion needed
            return
        }

        // Build ancestor paths: ["folder1", "folder1/folder2", ...]
        var ancestorPaths: [String] = []
        var currentPath = ""

        for (index, component) in components.enumerated() {
            // Skip the last component (the file itself)
            if index == components.count - 1 { break }

            currentPath = currentPath.isEmpty ? component : "\(currentPath)/\(component)"
            ancestorPaths.append(currentPath)
        }

        // Expand each ancestor sequentially
        for ancestorPath in ancestorPaths {
            if let node = findNode(at: ancestorPath) {
                if !node.isExpanded {
                    await expandNode(node)
                }
            }
        }
    }

    /// Find a node at the given path
    func findNode(at path: String) -> FileSystemNode? {
        guard let root = rootNode else { return nil }

        if path.isEmpty {
            return root
        }

        return findNodeRecursive(in: root.children ?? [], path: path)
    }

    private func findNodeRecursive(in nodes: [FileSystemNode], path: String) -> FileSystemNode? {
        for node in nodes {
            if node.relativePath == path {
                return node
            }
            if let children = node.children, path.hasPrefix(node.relativePath + "/") {
                if let found = findNodeRecursive(in: children, path: path) {
                    return found
                }
            }
        }
        return nil
    }

    /// Refresh the current directory
    func refresh() async {
        await loadDirectory(at: currentDirectory)
    }

    // MARK: - File Content

    /// Load content of a file
    func loadFileContent(at path: String) {
        isLoadingContent = true

        let fullPath = (workspacePath as NSString).appendingPathComponent(path)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let content = try String(contentsOfFile: fullPath, encoding: .utf8)
                DispatchQueue.main.async {
                    self?.fileContent = content
                    self?.isLoadingContent = false
                }
            } catch {
                DispatchQueue.main.async {
                    self?.fileContent = "Error loading file: \(error.localizedDescription)"
                    self?.isLoadingContent = false
                }
            }
        }
    }

    // MARK: - File Operations

    /// Delete a file or directory
    func deleteItem(at path: String) throws {
        let fullPath = (workspacePath as NSString).appendingPathComponent(path)
        try fileManager.removeItem(atPath: fullPath)

        // Refresh to update the view
        Task {
            await refresh()
        }
    }

    /// Get full path for a relative path
    func fullPath(for relativePath: String) -> String {
        (workspacePath as NSString).appendingPathComponent(relativePath)
    }

    // MARK: - Node Updates (Private)

    private func updateNodeChildren(at path: String, with children: [FileSystemNode]) {
        guard var root = rootNode else { return }

        if path.isEmpty {
            root.children = children
            rootNode = root
            return
        }

        root.children = updateChildrenRecursive(in: root.children ?? [], path: path, children: children)
        rootNode = root
    }

    private func updateChildrenRecursive(in nodes: [FileSystemNode], path: String, children: [FileSystemNode]) -> [FileSystemNode] {
        nodes.map { node in
            var nodeCopy = node
            if node.relativePath == path {
                nodeCopy.children = children
            } else if let nodeChildren = node.children, path.hasPrefix(node.relativePath + "/") {
                nodeCopy.children = updateChildrenRecursive(in: nodeChildren, path: path, children: children)
            }
            return nodeCopy
        }
    }

    private func updateNodeExpanded(at path: String, isExpanded: Bool) {
        guard var root = rootNode else { return }

        if path.isEmpty {
            root.isExpanded = isExpanded
            rootNode = root
            return
        }

        root.children = updateExpandedRecursive(in: root.children ?? [], path: path, isExpanded: isExpanded)
        rootNode = root
    }

    private func updateExpandedRecursive(in nodes: [FileSystemNode], path: String, isExpanded: Bool) -> [FileSystemNode] {
        nodes.map { node in
            var nodeCopy = node
            if node.relativePath == path {
                nodeCopy.isExpanded = isExpanded
            } else if let nodeChildren = node.children {
                nodeCopy.children = updateExpandedRecursive(in: nodeChildren, path: path, isExpanded: isExpanded)
            }
            return nodeCopy
        }
    }

    private func updateNodeLoading(at path: String, isLoading: Bool) {
        guard var root = rootNode else { return }

        if path.isEmpty {
            root.isLoading = isLoading
            rootNode = root
            return
        }

        root.children = updateLoadingRecursive(in: root.children ?? [], path: path, isLoading: isLoading)
        rootNode = root
    }

    private func updateLoadingRecursive(in nodes: [FileSystemNode], path: String, isLoading: Bool) -> [FileSystemNode] {
        nodes.map { node in
            var nodeCopy = node
            if node.relativePath == path {
                nodeCopy.isLoading = isLoading
            } else if let nodeChildren = node.children {
                nodeCopy.children = updateLoadingRecursive(in: nodeChildren, path: path, isLoading: isLoading)
            }
            return nodeCopy
        }
    }
}

// MARK: - Preview Helper

extension FileSystemState {
    static var preview: FileSystemState {
        let state = FileSystemState(workspacePath: "/tmp/preview")
        state.rootNode = FileSystemNode(
            id: "",
            name: "workspace",
            relativePath: "",
            isDirectory: true,
            children: [
                FileSystemNode(id: "plan", name: "plan", relativePath: "plan", isDirectory: true, children: nil),
                FileSystemNode(id: "code", name: "code", relativePath: "code", isDirectory: true, children: nil),
                FileSystemNode(id: "README.md", name: "README.md", relativePath: "README.md", isDirectory: false, fileSize: 1024, modificationDate: Date(), fileExtension: "md"),
                FileSystemNode(id: "script.py", name: "script.py", relativePath: "script.py", isDirectory: false, fileSize: 2048, modificationDate: Date().addingTimeInterval(-3600), fileExtension: "py")
            ],
            isExpanded: true
        )
        return state
    }
}
