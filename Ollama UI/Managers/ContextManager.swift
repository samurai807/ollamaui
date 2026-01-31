//
//  ContextManager.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 12/27/24.
//

import SwiftUI
import Combine

// Smart context management system for optimal token usage
@MainActor
class ContextManager: ObservableObject {
    @Published var contextWindow: ContextWindow
    @Published var pinnedMessages: Set<UUID> = []
    @Published var compressionEnabled: Bool = true
    @Published var contextStats: ContextStatistics
    
    private let tokenizer = Tokenizer()
    private let compressor = ContextCompressor()
    private var tokenCountCache: [UUID: TokenCacheEntry] = [:]
    private var imageEncodingCache: [UUID: ImageEncodingCacheEntry] = [:]
    
    init(maxTokens: Int = 8192) {
        self.contextWindow = ContextWindow(maxTokens: maxTokens)
        self.contextStats = ContextStatistics()
    }
    
    // Build optimized context for API calls
    func buildContext(
        from messages: [Message],
        systemPrompt: String,
        settings: ChatSettings
    ) -> (messages: [[String: Any]], stats: ContextStatistics) {
        var context: [[String: Any]] = []
        var currentTokenCount = 0
        let maxTokens = settings.numCtx
        
        // Always include system prompt
        if !systemPrompt.isEmpty {
            let systemTokens = tokenizer.countTokens(in: systemPrompt)
            context.append([
                "role": "system",
                "content": systemPrompt
            ])
            currentTokenCount += systemTokens
        }
        
        // Partition pinned messages up front to avoid filtering twice
        var pinnedMessagesArray: [Message] = []
        var unpinnedMessages: [Message] = []
        for message in messages {
            if pinnedMessages.contains(message.id) {
                pinnedMessagesArray.append(message)
            } else {
                unpinnedMessages.append(message)
            }
        }

        // Include pinned messages first
        for message in pinnedMessagesArray {
            let messageTokens = tokenCount(for: message)
            if currentTokenCount + messageTokens < maxTokens {
                var messageDict: [String: Any] = [
                    "role": message.role.rawValue,
                    "content": message.content
                ]
                
                // Add images if present (convert Data to base64 for API)
                if let base64Images = encodedImages(for: message) {
                    messageDict["images"] = base64Images
                }
                
                context.append(messageDict)
                currentTokenCount += messageTokens
            }
        }
        
        // Use sliding window for remaining messages
        let windowResult = applySlidingWindow(
            messages: unpinnedMessages,
            remainingTokens: maxTokens - currentTokenCount
        )
        
        for message in windowResult.messages {
            var messageDict: [String: Any] = [
                "role": message.role.rawValue,
                "content": message.content
            ]
            
            // Add images if present
            if let base64Images = encodedImages(for: message) {
                messageDict["images"] = base64Images
            }
            
            context.append(messageDict)
        }
        currentTokenCount += windowResult.consumedTokens
        
        // Update statistics
        contextStats = ContextStatistics(
            totalTokens: currentTokenCount,
            maxTokens: maxTokens,
            messageCount: context.count,
            compressionRatio: compressionEnabled ? compressor.lastCompressionRatio : 1.0,
            pinnedMessageCount: pinnedMessagesArray.count
        )
        
        return (context, contextStats)
    }
    
    // Sliding window algorithm for context management
    private func applySlidingWindow(messages: [Message], remainingTokens: Int) -> (messages: [Message], consumedTokens: Int) {
        guard remainingTokens > 0 else { return ([], 0) }

        var selectedMessages: [Message] = []
        var consumedTokens = 0
        
        // Prioritize recent messages
        for message in messages.reversed() {
            let messageTokens = tokenCount(for: message)
            if consumedTokens + messageTokens <= remainingTokens {
                selectedMessages.append(message)
                consumedTokens += messageTokens
            } else if compressionEnabled {
                // Try compressing the message
                let compressed = compressor.compress(message.content)
                let compressedTokens = tokenizer.countTokens(in: compressed)
                if consumedTokens + compressedTokens <= remainingTokens {
                    var compressedMessage = message
                    compressedMessage.content = compressed
                    selectedMessages.append(compressedMessage)
                    consumedTokens += compressedTokens
                } else {
                    break
                }
            } else {
                break
            }
        }

        selectedMessages.reverse()

        return (selectedMessages, consumedTokens)
    }
    
    // Pin/unpin messages for permanent context inclusion
    func togglePin(messageId: UUID) {
        if pinnedMessages.contains(messageId) {
            pinnedMessages.remove(messageId)
        } else {
            pinnedMessages.insert(messageId)
        }
    }
    
    // Analyze context usage and provide optimization suggestions
    func analyzeContextUsage(messages: [Message]) -> ContextAnalysis {
        guard !messages.isEmpty else {
            return ContextAnalysis(
                totalTokens: 0,
                averageTokensPerMessage: 0,
                contextUtilization: 0,
                suggestions: [],
                messageDistribution: MessageDistribution(
                    userCount: 0,
                    assistantCount: 0,
                    systemCount: 0,
                    userTokens: 0,
                    assistantTokens: 0,
                    systemTokens: 0
                )
            )
        }

        var tokenInfo: [(role: MessageRole, tokens: Int)] = []
        tokenInfo.reserveCapacity(messages.count)
        var totalTokens = 0
        var userCount = 0
        var assistantCount = 0
        var systemCount = 0
        var userTokens = 0
        var assistantTokens = 0
        var systemTokens = 0

        for message in messages {
            let tokens = tokenCount(for: message)
            tokenInfo.append((message.role, tokens))
            totalTokens += tokens

            switch message.role {
            case .user:
                userCount += 1
                userTokens += tokens
            case .assistant:
                assistantCount += 1
                assistantTokens += tokens
            case .system:
                systemCount += 1
                systemTokens += tokens
            }
        }
        
        let averageTokensPerMessage = totalTokens / max(tokenInfo.count, 1)
        let longMessageThreshold = averageTokensPerMessage * 2
        let longMessages = tokenInfo.reduce(into: 0) { count, entry in
            if entry.tokens > longMessageThreshold {
                count += 1
            }
        }
        
        var suggestions: [String] = []
        
        if totalTokens > contextWindow.maxTokens {
            suggestions.append("Context exceeds maximum window. Consider enabling compression or unpinning some messages.")
        }
        
        if longMessages > 0 {
            suggestions.append("\(longMessages) messages are significantly longer than average. Consider summarizing.")
        }
        
        if pinnedMessages.count > 5 {
            suggestions.append("Many pinned messages may reduce available context for new conversations.")
        }
        
        return ContextAnalysis(
            totalTokens: totalTokens,
            averageTokensPerMessage: averageTokensPerMessage,
            contextUtilization: Double(totalTokens) / Double(contextWindow.maxTokens),
            suggestions: suggestions,
            messageDistribution: MessageDistribution(
                userCount: userCount,
                assistantCount: assistantCount,
                systemCount: systemCount,
                userTokens: userTokens,
                assistantTokens: assistantTokens,
                systemTokens: systemTokens
            )
        )
    }
    
    private func tokenCount(for message: Message) -> Int {
        let contentHash = message.content.hashValue
        if let cached = tokenCountCache[message.id], cached.contentHash == contentHash {
            return cached.tokenCount
        }

        let tokens = tokenizer.countTokens(in: message.content)
        tokenCountCache[message.id] = TokenCacheEntry(contentHash: contentHash, tokenCount: tokens)
        return tokens
    }

    private func encodedImages(for message: Message) -> [String]? {
        guard let images = message.images, !images.isEmpty else {
            imageEncodingCache.removeValue(forKey: message.id)
            return nil
        }

        let signature = fingerprint(for: images)
        if let cached = imageEncodingCache[message.id], cached.fingerprint == signature {
            return cached.encodedImages
        }

        let encoded = images.map { $0.base64EncodedString() }
        imageEncodingCache[message.id] = ImageEncodingCacheEntry(fingerprint: signature, encodedImages: encoded)
        return encoded
    }

    private func fingerprint(for images: [Data]) -> Int {
        var hasher = Hasher()
        hasher.combine(images.count)
        for data in images {
            hasher.combine(data.count)
            hasher.combine(data.hashValue)
        }
        return hasher.finalize()
    }
}

private struct TokenCacheEntry {
    let contentHash: Int
    let tokenCount: Int
}

private struct ImageEncodingCacheEntry {
    let fingerprint: Int
    let encodedImages: [String]
}

// Context window management
struct ContextWindow {
    let maxTokens: Int
    var currentTokens: Int = 0
    var messages: [UUID] = []
    
    var utilizationPercentage: Double {
        Double(currentTokens) / Double(maxTokens) * 100
    }
    
    var remainingTokens: Int {
        maxTokens - currentTokens
    }
    
    var isFull: Bool {
        currentTokens >= maxTokens
    }
}

// Context statistics
struct ContextStatistics {
    var totalTokens: Int = 0
    var maxTokens: Int = 8192
    var messageCount: Int = 0
    var compressionRatio: Double = 1.0
    var pinnedMessageCount: Int = 0
    
    var utilizationPercentage: Double {
        Double(totalTokens) / Double(maxTokens) * 100
    }
    
    var averageTokensPerMessage: Int {
        messageCount > 0 ? totalTokens / messageCount : 0
    }
}

// Context analysis results
struct ContextAnalysis {
    let totalTokens: Int
    let averageTokensPerMessage: Int
    let contextUtilization: Double
    let suggestions: [String]
    let messageDistribution: MessageDistribution
}

struct MessageDistribution {
    let userCount: Int
    let assistantCount: Int
    let systemCount: Int
    let userTokens: Int
    let assistantTokens: Int
    let systemTokens: Int
}

// Token counting utility
class Tokenizer {
    // Simplified token counting - in production, use proper tokenizer
    func countTokens(in text: String) -> Int {
        // Rough approximation: 1 token ≈ 4 characters
        return text.count / 4
    }
    
    func estimateTokens(for messages: [Message]) -> Int {
        messages.reduce(0) { sum, message in
            sum + countTokens(in: message.content)
        }
    }
}

// Context compression utility
class ContextCompressor {
    var lastCompressionRatio: Double = 1.0
    
    func compress(_ text: String) -> String {
        let original = text
        var compressed = text
        
        // Remove extra whitespace
        compressed = compressed.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        
        // Summarize very long passages
        if compressed.count > 1000 {
            compressed = summarize(compressed)
        }
        
        lastCompressionRatio = Double(compressed.count) / Double(original.count)
        return compressed
    }
    
    private func summarize(_ text: String) -> String {
        // Simple summarization - in production, use LLM-based summarization
        let sentences = text.components(separatedBy: ". ")
        let importantSentences = sentences.prefix(5) + sentences.suffix(2)
        return importantSentences.joined(separator: ". ")
    }
}

// Context visualization view
struct ContextVisualizationView: View {
    @ObservedObject var contextManager: ContextManager
    let messages: [Message]
    
    var body: some View {
        VStack(spacing: 16) {
            // Context usage bar
            ContextUsageBar(stats: contextManager.contextStats)
            
            // Message timeline with token counts
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(messages) { message in
                        MessageContextCard(
                            message: message,
                            isPinned: contextManager.pinnedMessages.contains(message.id),
                            onTogglePin: {
                                contextManager.togglePin(messageId: message.id)
                            }
                        )
                    }
                }
                .padding()
            }
            
            // Optimization suggestions
            let analysis = contextManager.analyzeContextUsage(messages: messages)
            if !analysis.suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Optimization Suggestions", systemImage: "lightbulb")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    
                    ForEach(analysis.suggestions, id: \.self) { suggestion in
                        HStack {
                            Image(systemName: "arrow.right")
                                .font(.caption)
                                .foregroundColor(.orange)
                            Text(suggestion)
                                .font(.caption)
                        }
                    }
                }
                .padding()
                .background(Color.orange.opacity(0.1))
                .cornerRadius(8)
            }
        }
    }
}

// Context usage visualization bar
struct ContextUsageBar: View {
    let stats: ContextStatistics
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Context Usage")
                    .font(.caption)
                    .foregroundColor(.secondary)
                
                Spacer()
                
                Text("\(stats.totalTokens) / \(stats.maxTokens) tokens")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
                
                Text("(\(Int(stats.utilizationPercentage))%)")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(colorForUtilization(stats.utilizationPercentage))
            }
            
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.gray.opacity(0.2))
                        .frame(height: 8)
                    
                    RoundedRectangle(cornerRadius: 4)
                        .fill(colorForUtilization(stats.utilizationPercentage))
                        .frame(
                            width: geometry.size.width * (stats.utilizationPercentage / 100),
                            height: 8
                        )
                }
            }
            .frame(height: 8)
            
            HStack(spacing: 16) {
                Label("\(stats.messageCount) messages", systemImage: "message")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                
                if stats.pinnedMessageCount > 0 {
                    Label("\(stats.pinnedMessageCount) pinned", systemImage: "pin")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                
                if stats.compressionRatio < 1.0 {
                    Label("\(Int((1 - stats.compressionRatio) * 100))% compressed", systemImage: "arrow.down.right.and.arrow.up.left")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding()
        .background(Color(NSColor.controlBackgroundColor))
        .cornerRadius(8)
    }
    
    private func colorForUtilization(_ percentage: Double) -> Color {
        switch percentage {
        case 0..<50:
            return .green
        case 50..<75:
            return .yellow
        case 75..<90:
            return .orange
        default:
            return .red
        }
    }
}

// Message context card
struct MessageContextCard: View {
    let message: Message
    let isPinned: Bool
    let onTogglePin: () -> Void
    @State private var showingTokenCount = false
    
    private var tokenCount: Int {
        Tokenizer().countTokens(in: message.content)
    }
    
    var body: some View {
        HStack {
            Image(systemName: message.role == .user ? "person.circle" : "sparkles")
                .font(.system(size: 16))
                .foregroundColor(message.role == .user ? .blue : .purple)
            
            VStack(alignment: .leading, spacing: 4) {
                Text(String(message.content.prefix(50)) + (message.content.count > 50 ? "..." : ""))
                    .font(.caption)
                    .lineLimit(1)
                
                Text("\(tokenCount) tokens")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            
            Spacer()
            
            Button(action: onTogglePin) {
                Image(systemName: isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 12))
                    .foregroundColor(isPinned ? .accentColor : .secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(8)
        .background(isPinned ? Color.accentColor.opacity(0.1) : Color.gray.opacity(0.05))
        .cornerRadius(6)
    }
}
