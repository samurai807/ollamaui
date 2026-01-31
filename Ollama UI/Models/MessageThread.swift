//
//  MessageThread.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 12/27/24.
//

import Foundation

// Message threading and branching system
struct MessageThread: Identifiable, Codable {
    let id: UUID
    let rootMessageId: UUID
    var branches: [MessageBranch]
    var activeBranchId: UUID
    var createdAt: Date
    var updatedAt: Date
    
    init(rootMessageId: UUID) {
        self.id = UUID()
        self.rootMessageId = rootMessageId
        let mainBranch = MessageBranch(name: "Main", parentMessageId: rootMessageId)
        self.branches = [mainBranch]
        self.activeBranchId = mainBranch.id
        self.createdAt = Date()
        self.updatedAt = Date()
    }
    
    mutating func createBranch(from messageId: UUID, name: String) -> MessageBranch {
        let newBranch = MessageBranch(name: name, parentMessageId: messageId)
        branches.append(newBranch)
        updatedAt = Date()
        return newBranch
    }
    
    mutating func switchToBranch(_ branchId: UUID) {
        if branches.contains(where: { $0.id == branchId }) {
            activeBranchId = branchId
            updatedAt = Date()
        }
    }
    
    func getActiveBranch() -> MessageBranch? {
        branches.first { $0.id == activeBranchId }
    }
    
    mutating func mergeBranches(_ sourceBranchId: UUID, into targetBranchId: UUID) {
        guard let sourceBranch = branches.first(where: { $0.id == sourceBranchId }),
              let targetIndex = branches.firstIndex(where: { $0.id == targetBranchId }) else {
            return
        }
        
        // Merge messages from source into target
        branches[targetIndex].messages.append(contentsOf: sourceBranch.messages)
        
        // Remove source branch
        branches.removeAll { $0.id == sourceBranchId }
        updatedAt = Date()
    }
}

struct MessageBranch: Identifiable, Codable {
    let id: UUID
    var name: String
    let parentMessageId: UUID
    var messages: [Message]
    let createdAt: Date
    var updatedAt: Date
    var metadata: BranchMetadata
    
    init(name: String, parentMessageId: UUID, messages: [Message] = []) {
        self.id = UUID()
        self.name = name
        self.parentMessageId = parentMessageId
        self.messages = messages
        self.createdAt = Date()
        self.updatedAt = Date()
        self.metadata = BranchMetadata()
    }
    
    mutating func addMessage(_ message: Message) {
        messages.append(message)
        updatedAt = Date()
    }
    
    mutating func updateMessage(_ message: Message) {
        if let index = messages.firstIndex(where: { $0.id == message.id }) {
            messages[index] = message
            updatedAt = Date()
        }
    }
}

struct BranchMetadata: Codable {
    var description: String = ""
    var tags: [String] = []
    var isFavorite: Bool = false
    var color: String = "blue"
}

// Extended Chat model with threading support
extension Chat {
    var hasThreads: Bool {
        threads.count > 0
    }
    
    var threads: [MessageThread] {
        get {
            // This would be loaded from persistence
            []
        }
        set {
            // This would save to persistence
        }
    }
    
    func getMessagesForActiveBranch(threadId: UUID) -> [Message] {
        guard let thread = threads.first(where: { $0.id == threadId }),
              let activeBranch = thread.getActiveBranch() else {
            return messages
        }
        
        // Combine messages up to branch point with branch-specific messages
        let branchPoint = messages.firstIndex(where: { $0.id == activeBranch.parentMessageId }) ?? 0
        let baseMessages = Array(messages.prefix(branchPoint + 1))
        return baseMessages + activeBranch.messages
    }
}

// Message tree visualization support
struct MessageTreeNode {
    let message: Message
    var children: [MessageTreeNode]
    let branchInfo: BranchInfo?
    
    struct BranchInfo {
        let branchId: UUID
        let branchName: String
        let color: String
    }
}

class MessageTreeBuilder {
    static func buildTree(from chat: Chat) -> MessageTreeNode? {
        guard let firstMessage = chat.messages.first else { return nil }
        
        var nodeMap: [UUID: MessageTreeNode] = [:]
        
        // Build initial nodes
        for message in chat.messages {
            let node = MessageTreeNode(
                message: message,
                children: [],
                branchInfo: nil
            )
            nodeMap[message.id] = node
        }
        
        // Connect parent-child relationships
        for message in chat.messages {
            if let parentId = message.parentId,
               var parentNode = nodeMap[parentId],
               let childNode = nodeMap[message.id] {
                parentNode.children.append(childNode)
                nodeMap[parentId] = parentNode
            }
        }
        
        // Add branch information
        for thread in chat.threads {
            for branch in thread.branches {
                if let branchRoot = nodeMap[branch.parentMessageId] {
                    var updatedNode = branchRoot
                    let branchInfo = MessageTreeNode.BranchInfo(
                        branchId: branch.id,
                        branchName: branch.name,
                        color: branch.metadata.color
                    )
                    
                    // Add branch messages as children
                    for branchMessage in branch.messages {
                        let branchNode = MessageTreeNode(
                            message: branchMessage,
                            children: [],
                            branchInfo: branchInfo
                        )
                        updatedNode.children.append(branchNode)
                    }
                    
                    nodeMap[branch.parentMessageId] = updatedNode
                }
            }
        }
        
        return nodeMap[firstMessage.id]
    }
}

// Thread comparison view model
class ThreadComparisonViewModel: ObservableObject {
    @Published var leftBranch: MessageBranch?
    @Published var rightBranch: MessageBranch?
    @Published var highlightDifferences: Bool = true
    
    func compareResponses() -> [(left: Message?, right: Message?)] {
        guard let left = leftBranch, let right = rightBranch else { return [] }
        
        let maxCount = max(left.messages.count, right.messages.count)
        var comparison: [(Message?, Message?)] = []
        
        for i in 0..<maxCount {
            let leftMessage = i < left.messages.count ? left.messages[i] : nil
            let rightMessage = i < right.messages.count ? right.messages[i] : nil
            comparison.append((leftMessage, rightMessage))
        }
        
        return comparison
    }
    
    func findDifferences(between left: String, and right: String) -> [DifferenceRange] {
        // Simple diff algorithm - could be enhanced with more sophisticated diffing
        var differences: [DifferenceRange] = []
        
        let leftWords = left.split(separator: " ")
        let rightWords = right.split(separator: " ")
        
        // Basic word-level comparison
        let minCount = min(leftWords.count, rightWords.count)
        for i in 0..<minCount {
            if leftWords[i] != rightWords[i] {
                differences.append(DifferenceRange(
                    start: i,
                    end: i + 1,
                    type: .changed
                ))
            }
        }
        
        if leftWords.count != rightWords.count {
            differences.append(DifferenceRange(
                start: minCount,
                end: max(leftWords.count, rightWords.count),
                type: leftWords.count > rightWords.count ? .removed : .added
            ))
        }
        
        return differences
    }
}

struct DifferenceRange {
    let start: Int
    let end: Int
    let type: DifferenceType
    
    enum DifferenceType {
        case added, removed, changed
    }
}