//
//  ChatManager.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 9/8/25.
//

import Foundation
import Combine

@MainActor
class ChatManager: ObservableObject {
    @Published var chats: [Chat] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var currentStreamingMessage: String = ""
    @Published var contextStats: ContextStatistics?
    
    private var apiManager: APIManager?
    private let ollamaAPI = OllamaAPI() // Fallback for compatibility
    private var streamingTask: Task<Void, Never>?
    private let persistence = PersistenceManager.shared
    private let contextManager = ContextManager()
    private let visionAnalyzer = VisionAnalyzer()
    private var projectManager: ProjectManager?
    private var modelManager: ModelManager?
    private let memoryManager = MemoryManager.shared
    private weak var agentManager: AgentManager?
    private var fullyLoadedChats: Set<UUID> = []
    private let promptClassificationService = PromptClassificationService()
    private let messagePreviewLimit = 5

    // MARK: - Performance: Debounced Persistence
    private var pendingSaveTask: Task<Void, Never>?
    private var pendingSaveChat: Chat?
    private let saveDebounceNanoseconds: UInt64 = 1_200_000_000 // 1.2s to batch disk writes
    private var streamingUpdateTask: Task<Void, Never>?
    private var accumulatedStreamContent: String = ""

    // MARK: - Circuit Breaker: Stop after repeated tool failures
    private var consecutiveToolFailures = 0
    private let maxConsecutiveToolFailures = 3

    func setAPIManager(_ manager: APIManager) {
        self.apiManager = manager
    }

    func setProjectManager(_ manager: ProjectManager) {
        self.projectManager = manager
    }

    func setModelManager(_ manager: ModelManager) {
        self.modelManager = manager
    }

    func setAgentManager(_ manager: AgentManager) {
        self.agentManager = manager
    }
    
    init() {
        Task {
            await loadChats()
        }
    }
    
    func createNewChat(model: String = "", systemPrompt: String = "", projectId: UUID? = nil) -> Chat {
        let chat = Chat(
            title: "New Chat",
            model: model,
            systemPrompt: systemPrompt,
            projectId: projectId,
            isAgentMode: false
        )
        chats.insert(chat, at: 0)
        fullyLoadedChats.insert(chat.id)
        Task {
            try? await persistence.saveChat(chat)
        }
        return chat
    }

    func loadChats() async {
        do {
            fullyLoadedChats.removeAll()
            let loadedChats = try await persistence.loadChats(messagePreviewLimit: messagePreviewLimit)
            for chat in loadedChats where chat.isHistoryComplete {
                fullyLoadedChats.insert(chat.id)
            }
            chats = loadedChats
        } catch {
            errorMessage = "Failed to load chats: \(error.localizedDescription)"
        }
    }

    func ensureFullHistoryLoaded(for chatId: UUID) async {
        guard !fullyLoadedChats.contains(chatId) else { return }
        guard let chatIndex = chats.firstIndex(where: { $0.id == chatId }) else { return }

        do {
            let messages = try await persistence.loadMessages(for: chatId)
            chats[chatIndex].messages = messages
            chats[chatIndex].isHistoryComplete = true
            fullyLoadedChats.insert(chatId)
        } catch {
            errorMessage = "Failed to load chat history: \(error.localizedDescription)"
        }
    }
    
    func getChat(by id: UUID) -> Chat? {
        chats.first { $0.id == id }
    }
    
    /// Update chat in memory and optionally persist to database
    /// - Parameters:
    ///   - chat: The updated chat object
    ///   - persist: If true, schedules a debounced save. Use false during streaming for performance.
    func updateChat(_ chat: Chat, persist: Bool = true) {
        if let index = chats.firstIndex(where: { $0.id == chat.id }) {
            chats[index] = chat
            if chat.isHistoryComplete {
                fullyLoadedChats.insert(chat.id)
            }

            if persist {
                // Debounce: cancel pending save and schedule new one after configured delay
                pendingSaveTask?.cancel()
                pendingSaveChat = chat
                pendingSaveTask = Task {
                    do {
                        try await Task.sleep(nanoseconds: saveDebounceNanoseconds)
                        if !Task.isCancelled {
                            try await persistence.saveChat(chat)
                            #if DEBUG
                            print("[ChatManager] Debounced save completed for chat: \(chat.id)")
                            #endif
                        }
                    } catch {
                        // Task was cancelled or save failed - that's OK
                    }
                }
            }
        }
    }

    /// Flush pending chat saves. Optionally wait for disk write completion.
    func flushPendingSave(waitForCompletion: Bool = false) async {
        pendingSaveTask?.cancel()
        guard let chat = pendingSaveChat else { return }
        pendingSaveChat = nil
        let chatToSave = chat
        let persistence = self.persistence

        if waitForCompletion {
            try? await persistence.saveChat(chatToSave)
            #if DEBUG
            print("[ChatManager] Flushed pending save for chat: \(chatToSave.id)")
            #endif
        } else {
            Task(priority: .background) {
                try? await persistence.saveChat(chatToSave)
                #if DEBUG
                await MainActor.run {
                    print("[ChatManager] Flushed pending save for chat: \(chatToSave.id)")
                }
                #endif
            }
        }
    }
    
    func deleteChat(_ chat: Chat) {
        chats.removeAll { $0.id == chat.id }
        fullyLoadedChats.remove(chat.id)
        Task {
            try? await persistence.deleteChat(chat.id)
        }
    }
    
    func duplicateChat(_ chat: Chat) -> Chat {
        let newChat = Chat(
            id: UUID(),
            title: "\(chat.title) (Copy)",
            model: chat.model,
            systemPrompt: chat.systemPrompt,
            messages: chat.messages,
            settings: chat.settings,
            createdAt: Date(),
            updatedAt: Date(),
            isPinned: false,
            tags: chat.tags,
            projectId: chat.projectId,
            memoryEnabled: chat.memoryEnabled,
            isAgentMode: chat.isAgentMode
        )
        chats.insert(newChat, at: 0)
        fullyLoadedChats.insert(newChat.id)
        Task {
            try? await persistence.saveChat(newChat)
        }
        return newChat
    }

    /// Toggle agent mode for a chat and keep chat state in sync
    func toggleAgentMode(for chat: Chat) async {
        guard let agentManager = agentManager else {
            errorMessage = "Agent manager not configured"
            return
        }

        if agentManager.isAgentModeActive {
            await deactivateAgentMode()
        } else {
            await activateAgentMode(for: chat)
        }
    }

    /// Deactivate agent mode regardless of which chat started it
    func deactivateAgentMode() async {
        guard let agentManager = agentManager else { return }
        await agentManager.deactivateAgentMode()
        clearAgentModeFlags()
    }

    /// Activate agent mode for the provided chat
    private func activateAgentMode(for chat: Chat) async {
        guard let agentManager = agentManager else { return }

        do {
            clearAgentModeFlags(except: chat.id)
            try await agentManager.activateAgentMode(for: chat)
            setAgentMode(true, for: chat.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Update `isAgentMode` for a specific chat
    private func setAgentMode(_ isEnabled: Bool, for chatId: UUID) {
        guard let index = chats.firstIndex(where: { $0.id == chatId }) else { return }
        var updatedChat = chats[index]
        guard updatedChat.isAgentMode != isEnabled else { return }
        updatedChat.isAgentMode = isEnabled
        updateChat(updatedChat)
    }

    /// Clear agent mode flags on all chats except an optional active chat
    private func clearAgentModeFlags(except activeChatId: UUID? = nil) {
        let chatIdsToClear = chats
            .filter { $0.isAgentMode && $0.id != activeChatId }
            .map { $0.id }

        for chatId in chatIdsToClear {
            setAgentMode(false, for: chatId)
        }
    }
    
    func sendMessage(to chat: Chat, content: String, images: [Data]? = nil) async {
        await ensureFullHistoryLoaded(for: chat.id)
        // Always work with the latest version of this chat so flags like isAgentMode stay in sync
        var updatedChat = getChat(by: chat.id) ?? chat

        // Ensure agent infrastructure is ready before queuing request
        if updatedChat.isAgentMode,
           let agentManager,
           !agentManager.isAgentModeActive {
            #if DEBUG
            print("[ChatManager] Pre-starting agent mode before sending prompt")
            #endif
            await activateAgentMode(for: updatedChat)
        }

        // Check if model is selected
        guard !updatedChat.model.isEmpty else {
            errorMessage = "Please select a model first"
            return
        }

        // Validate model matches current provider
        if let apiManager = apiManager {
            let provider = apiManager.configuration.provider
            let chatModel = updatedChat.model

            // Check if model is a local Ollama model
            let isLocalModel = modelManager?.models.contains { $0.name == chatModel } ?? false

            if provider == .ollama {
                // For Ollama provider, model should exist locally (but don't block - Ollama will report error if not found)
                // Skip validation to allow any model name
            } else {
                // For cloud providers, check if model is local or in provider's model list
                if isLocalModel {
                    // User selected a local model but provider is set to cloud - this is a mismatch
                    errorMessage = "Model '\(chatModel)' is a local Ollama model. The API provider will be switched to Ollama."
                    // Auto-switch to Ollama provider
                    apiManager.configuration.provider = .ollama
                    apiManager.saveConfiguration()
                    // Clear error and continue
                    errorMessage = nil
                } else {
                    // Check if it's a valid cloud model for current provider
                    let validModels = provider.models
                    if !validModels.contains(chatModel) && !validModels.isEmpty {
                        errorMessage = "Model '\(chatModel)' is not available for \(provider.rawValue). Please select a valid model in Chat Settings."
                        return
                    }
                }
            }
        }

        let originalContent = content
        var processedContent = content
        var processedImages = images
        let isAutoContinuationRequest = originalContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (images?.isEmpty ?? true)
        var toolUseRequiredByHint = false

        // For agent mode, add hints to guide tool selection
        if updatedChat.isAgentMode {
            // First check for search tool hints (includes browser interaction detection)
            if let searchHint = AgentManager.searchToolHint(for: content) {
                processedContent = "\(searchHint)\n\n\(content)"
                toolUseRequiredByHint = true
                #if DEBUG
                print("[ChatManager] Added search tool hint: \(searchHint.prefix(50))...")
                #endif
            }
            // Then check for web search hints (time-sensitive queries)
            else if let hint = AgentManager.webSearchHint(for: content) {
                processedContent = "\(hint)\n\n\(content)"
                toolUseRequiredByHint = true
                #if DEBUG
                print("[ChatManager] Added web search hint for time-sensitive query")
                #endif
            }
        }

        // Check if we need vision preprocessing
        // Use vision model if images are present and the selected model doesn't support vision
        if let images = images, !images.isEmpty {
            let selectedModelLower = chat.model.lowercased()
            let isVisionModel = selectedModelLower.contains("vision") ||
                               selectedModelLower.contains("llava") ||
                               selectedModelLower.contains("vl") ||
                               selectedModelLower.contains("moondream") ||
                               selectedModelLower.contains("gpt-4v") ||
                               selectedModelLower.contains("claude-3") ||
                               selectedModelLower.contains("deepseek-ocr")
            
            // If using non-vision model but we have vision models available, preprocess
            if !isVisionModel && visionAnalyzer.hasVisionModels() {
                #if DEBUG
                print("Non-vision model detected. Preprocessing images with vision model...")
                #endif
                processedContent = await visionAnalyzer.preprocessImagesForChat(images: images, userMessage: content)
                processedImages = nil // Don't send images to non-vision model
            }
        }
        // Always use agent mode - no classification needed
        let promptMode: PromptMode = .agent

        // Ensure chat is in agent mode
        if !updatedChat.isAgentMode {
            updatedChat.isAgentMode = true
        }

        // Classify task complexity for smart model routing
        // Simple tasks use gemma3:1b (75-87% faster), complex tasks use selected model
        let taskComplexity = await promptClassificationService.classifyComplexity(processedContent)
        #if DEBUG
        print("[ChatManager] Task complexity: \(taskComplexity.rawValue.uppercased())")
        #endif

        // PHASE 5 OPTIMIZATION: Direct execution for deterministic commands
        // Skip LLM entirely for obvious patterns like "go to google.com", "scroll down"
        // Saves 200-500ms by avoiding LLM inference
        // NOTE: Skip direct execution when agent mode is already active - let the LLM emit tools
        if !updatedChat.isAgentMode && (promptMode == .agent) {
            let directResult = DirectCommandExecutor.tryDirectExecution(processedContent)
            if case .directToolCall(let toolCall) = directResult {
                #if DEBUG
                print("[ChatManager] ⚡ DIRECT EXECUTION: Bypassing LLM for '\(toolCall.tool)'")
                #endif

                // Add user message
                let userMessage = Message(
                    role: .user,
                    content: processedContent,
                    images: processedImages,
                    promptMode: promptMode
                )
                updatedChat.messages.append(userMessage)

                // Create assistant message with synthetic tool call response
                let toolCallJSON = """
                ```tool_call
                {
                  "tool": "\(toolCall.tool)",
                  "arguments": \(formatArgumentsAsJSON(toolCall.arguments))
                }
                ```
                """
                var assistantMessage = Message(
                    role: .assistant,
                    content: toolCallJSON,
                    thinking: nil,
                    isStreaming: false
                )
                updatedChat.messages.append(assistantMessage)
                updatedChat.updatedAt = Date()
                updateChat(updatedChat)

                // Activate agent mode if needed
                if let agentMgr = agentManager {
                    if !agentMgr.isAgentModeActive {
                        await activateAgentMode(for: updatedChat)
                    }
                }
                if !updatedChat.isAgentMode {
                    updatedChat.isAgentMode = true
                    updateChat(updatedChat)
                }

                // Execute the tool directly
                guard let agentMgr = agentManager else {
                    #if DEBUG
                    print("[ChatManager] ❌ Agent manager not available for direct execution")
                    #endif
                    return
                }
                let toolRecords = await agentMgr.executeToolCalls(parsedCalls: [toolCall])

                if !toolRecords.isEmpty {
                    // Update assistant message with tool results
                    assistantMessage.toolCalls = toolRecords
                    updatedChat.messages[updatedChat.messages.count - 1] = assistantMessage
                    updateChat(updatedChat)

                    // Format and send tool results for continuation
                    let toolResultsContent = ToolManager.formatResultsForLLM(toolRecords)
                    let toolResultMessage = Message(
                        role: .user,
                        content: "[Tool Results]\n\n\(toolResultsContent)\n\nPlease continue based on these tool results."
                    )
                    updatedChat.messages.append(toolResultMessage)
                    updateChat(updatedChat)

                    // Continue with LLM for interpretation
                    await sendMessage(to: updatedChat, content: "")
                }

                return // Skip normal LLM path
            }
        }

        let userMessage = Message(
            role: .user,
            content: processedContent,
            images: processedImages,
            promptMode: promptMode
        )
        updatedChat.messages.append(userMessage)
        
        let assistantMessage = Message(
            role: .assistant,
            content: "",
            thinking: nil,
            isStreaming: true,
            promptMode: promptMode
        )
        updatedChat.messages.append(assistantMessage)
        updatedChat.updatedAt = Date()
        updatedChat.isHistoryComplete = true
        fullyLoadedChats.insert(updatedChat.id)
        
        if updatedChat.title == "New Chat" && !content.isEmpty {
            updatedChat.title = String(content.prefix(50))
        }
        
        updateChat(updatedChat)
        
        isLoading = true
        currentStreamingMessage = ""
        
        do {
            // Pass complexity to buildMessages for system prompt selection
            let messages = buildMessages(for: updatedChat, complexity: taskComplexity)

            #if DEBUG
            // Debug: Print the messages being sent to see if history is included
            print("Sending messages to API:")
            for (index, message) in messages.enumerated() {
                let role = message["role"] as? String ?? ""
                let content = (message["content"] as? String ?? "").prefix(50)
                print("  \(index): \(role): \(content)")
            }
            #endif

            let availableToolPayload: [[String: Any]]? = updatedChat.isAgentMode ? {
                let payload = ToolRegistry.shared.apiToolDefinitions
                #if DEBUG
                print("[ChatManager] 🔧 Agent mode active - \(payload.count) tools available")
                #endif
                return payload.isEmpty ? nil : payload
            }() : nil

            // Agent mode needs more tokens for tool calls + reasoning
            // Default 2048 is too small - model runs out before emitting tool call
            var effectiveSettings = updatedChat.settings
            if updatedChat.isAgentMode && effectiveSettings.maxTokens < 4096 {
                effectiveSettings.maxTokens = 4096
                #if DEBUG
                print("[ChatManager] 🔧 Agent mode: Increased maxTokens to 4096 for tool generation")
                #endif
            }

            // Note: For Ollama models, we should NOT force tool_choice="required" as many models
            // don't support it properly. Let the model decide when to use tools.
            // Only use tool_choice for external APIs (OpenAI, Anthropic) that support it.
            let provider = apiManager?.configuration.provider ?? .ollama
            let isActualExternalAPI = provider != .ollama
            // Use APIManager whenever an external provider is selected. Otherwise fall back to local Ollama.
            let useNativeToolCalling = isActualExternalAPI
            let shouldForceTool = useNativeToolCalling &&
                updatedChat.isAgentMode &&
                (availableToolPayload?.isEmpty == false) &&
                toolUseRequiredByHint &&
                !isAutoContinuationRequest

            // Smart model routing: Use fast model for simple tasks (75-87% faster)
            // Only for Ollama local models - external APIs always use selected model
            // NOTE: When agent mode is active, always use the selected model (user's advanced choice)
            let fastModel = "gemma3:1b"
            let effectiveModel: String
            if !isActualExternalAPI && !updatedChat.isAgentMode && taskComplexity == .simple {
                effectiveModel = fastModel
                #if DEBUG
                print("[ChatManager] 🚀 FAST MODEL: Using \(fastModel) instead of \(updatedChat.model) for simple task")
                #endif
            } else {
                // Agent mode or complex tasks always use the selected model
                effectiveModel = updatedChat.model
                #if DEBUG
                if updatedChat.isAgentMode {
                    print("[ChatManager] 🧠 AGENT MODE: Using selected model \(updatedChat.model)")
                }
                #endif
            }

            #if DEBUG
            if updatedChat.isAgentMode {
                let provider = apiManager?.configuration.provider.rawValue ?? "ollama"
                let toolMode = useNativeToolCalling ? "native (\(availableToolPayload?.count ?? 0) tools)" : "markdown parsing (supports DAG)"
                print("[ChatManager] Agent mode: \(toolMode), provider=\(provider), forceTool=\(shouldForceTool), maxTokens=\(effectiveSettings.maxTokens)")
            }
            #endif

            var streamedToolCalls: [ParsedToolCall] = []

            streamingTask = Task {
                #if DEBUG
                let requestStart = Date()
                let providerLabel = useNativeToolCalling
                    ? (apiManager?.configuration.provider.rawValue ?? "api")
                    : "ollama"
                print("[ChatManager] ⏱️ Sent chat request to \(providerLabel) (chat \(updatedChat.id))")
                var chunkCount = 0
                var firstChunkLogged = false
                var lastChunkTimestamp = requestStart
                #endif
                // Declare outside do block so they're accessible in final MainActor.run
                var accumulatedThinking = ""
                var accumulatedContent = ""

                do {
                    // useNativeToolCalling was computed above - determines API routing
                    let stream = if useNativeToolCalling {
                        // Use APIManager for external API models (OpenAI, Anthropic)
                        apiManager!.streamChat(
                            model: effectiveModel,
                            messages: messages,
                            settings: effectiveSettings,
                            tools: availableToolPayload,
                            toolChoice: shouldForceTool ? "required" : nil
                        )
                    } else {
                        // Use OllamaAPI for local models (no API key needed)
                        // NOTE: Don't send tools to Ollama - its native tool calling doesn't support
                        // custom fields like "id" and "depends_on" needed for DAG visualization.
                        // Instead, we rely on markdown ```tool_call``` parsing which supports these fields.
                        ollamaAPI.streamChat(
                            model: effectiveModel,  // May be fast model (gemma3:1b) for simple tasks
                            messages: messages,
                            settings: effectiveSettings,
                            tools: nil,  // Use markdown parsing for local models (supports id/depends_on)
                            toolChoice: nil
                        )
                    }
                    
                    // Track last UI update time for 60fps throttling (16.6ms)
                    var lastUIUpdate = Date()
                    let uiUpdateInterval: TimeInterval = 0.0166 // ~60fps

                    for try await chunk in stream {
                        if !Task.isCancelled {
                            #if DEBUG
                            chunkCount += 1
                            let chunkTimestamp = Date()
                            if !firstChunkLogged {
                                let delta = chunkTimestamp.timeIntervalSince(requestStart)
                                let preview = chunk.message.content.prefix(40)
                                print("[ChatManager] ⏱️ First chunk after \(String(format: "%.2f", delta))s (\(preview))")
                                firstChunkLogged = true
                            } else {
                                let gap = chunkTimestamp.timeIntervalSince(lastChunkTimestamp)
                                if gap > 1.0 {
                                    print("[ChatManager] ⏳ \(String(format: "%.2f", gap))s gap before chunk \(chunkCount)")
                                }
                            }
                            lastChunkTimestamp = chunkTimestamp
                            #endif
                            // Accumulate thinking and content separately
                            if let thinking = chunk.message.thinking {
                                accumulatedThinking += thinking
                            }
                            accumulatedContent += chunk.message.content

                            // Throttle UI updates to 60fps for smooth rendering
                            // ONLY update currentStreamingMessage - don't update chat object during streaming
                            // This prevents expensive view hierarchy re-renders on every character
                            let now = Date()
                            if now.timeIntervalSince(lastUIUpdate) >= uiUpdateInterval {
                                currentStreamingMessage = accumulatedContent
                                lastUIUpdate = now
                            }
                            // Note: Chat message content is updated only when streaming completes (below)

                            if let toolCalls = chunk.message.toolCalls {
                                let parsed = toolCalls.compactMap { $0.toParsedToolCall() }
                                if !parsed.isEmpty {
                                    streamedToolCalls.append(contentsOf: parsed)
                                    #if DEBUG
                                    print("[ChatManager] Received \(parsed.count) tool_call invocation(s) from API stream")
                                    #endif
                                }
                            }
                        }
                    }
                } catch {
                    #if DEBUG
                    let elapsed = Date().timeIntervalSince(requestStart)
                    print("[ChatManager] ❌ Stream error after \(String(format: "%.2f", elapsed))s: \(error.localizedDescription)")
                    #endif
                    let suppressError = shouldSuppressToolCallParsingError(error)
                    if suppressError {
                        #if DEBUG
                        print("[ChatManager] Ignoring Ollama tool_call parsing error to allow manual parser to handle it")
                        #endif
                    } else {
                        await MainActor.run {
                            self.errorMessage = error.localizedDescription
                        }
                    }
                }
                
                #if DEBUG
                let totalDuration = Date().timeIntervalSince(requestStart)
                let status = firstChunkLogged ? "completed" : "no chunks received"
                print("[ChatManager] ✅ Stream \(status) in \(String(format: "%.2f", totalDuration))s (chunks=\(chunkCount))")
                #endif

                await MainActor.run {
                    // Final UI update with full content
                    self.currentStreamingMessage = accumulatedContent

                    if var lastMessage = updatedChat.messages.last {
                        lastMessage.isStreaming = false
                        lastMessage.content = accumulatedContent
                        lastMessage.thinking = accumulatedThinking.isEmpty ? nil : accumulatedThinking
                        updatedChat.messages[updatedChat.messages.count - 1] = lastMessage
                        // Now persist since streaming is complete
                        self.updateChat(updatedChat, persist: true)
                    }

                    // Immediate transition - chat message is now updated
                    // Clear streaming state synchronously for smooth UI transition
                    self.isLoading = false
                    self.currentStreamingMessage = ""
                }
            }

            await streamingTask?.value

            // Flush any pending saves immediately after streaming completes
            await flushPendingSave()

            // Check for tool calls (auto-activate agent mode if tool calls detected)
            if let agentManager = agentManager {
                #if DEBUG
                print("[ChatManager] Scanning assistant response for tool calls")
                #endif

                var parsedCalls: [ParsedToolCall] = []

                if !streamedToolCalls.isEmpty {
                    parsedCalls = streamedToolCalls
                    #if DEBUG
                    print("[ChatManager] Tool calls supplied directly by API stream (\(parsedCalls.count))")
                    #endif
                } else if let lastMessage = updatedChat.messages.last,
                          lastMessage.role == .assistant,
                          agentManager.containsToolCalls(lastMessage.content) {
                    parsedCalls = agentManager.parseToolCallsFromResponse(lastMessage.content)
                    #if DEBUG
                    print("[ChatManager] Tool call detected via markdown parsing (\(parsedCalls.count))")
                    #endif
                } else {
                    #if DEBUG
                    print("[ChatManager] No tool calls detected in assistant response")
                    #endif
                }

                if !parsedCalls.isEmpty {
                    // Auto-activate agent mode if not already active
                    if !agentManager.isAgentModeActive {
                        #if DEBUG
                        print("[ChatManager] Auto-activating agent mode for tool execution")
                        #endif
                        await activateAgentMode(for: updatedChat)
                        // Mark this chat as agent mode
                        if !updatedChat.isAgentMode {
                            updatedChat.isAgentMode = true
                            updateChat(updatedChat)
                        }
                    }

                    let toolRecords = await agentManager.executeToolCalls(parsedCalls: parsedCalls)

                    if !toolRecords.isEmpty {
                        if var lastMsg = updatedChat.messages.last {
                            lastMsg.toolCalls = toolRecords
                            updatedChat.messages[updatedChat.messages.count - 1] = lastMsg
                            updateChat(updatedChat)
                        }

                        // Circuit breaker: Track consecutive failures
                        let failedCount = toolRecords.filter { !($0.result?.success ?? false) }.count
                        let allFailed = failedCount == toolRecords.count

                        if allFailed {
                            consecutiveToolFailures += 1
                            #if DEBUG
                            print("[ChatManager] ⚠️ All \(failedCount) tool(s) failed. Consecutive failures: \(consecutiveToolFailures)/\(maxConsecutiveToolFailures)")
                            #endif

                            if consecutiveToolFailures >= maxConsecutiveToolFailures {
                                // Stop auto-continuing - let user intervene
                                let toolResultsContent = ToolManager.formatResultsForLLM(toolRecords)
                                let stopMessage = Message(
                                    role: .user,
                                    content: "[Tool Results - STOPPED]\n\n\(toolResultsContent)\n\n⚠️ Tool execution has failed \(consecutiveToolFailures) times consecutively. Please review the errors above and try a different approach."
                                )
                                updatedChat.messages.append(stopMessage)
                                updateChat(updatedChat)
                                consecutiveToolFailures = 0 // Reset for next attempt
                                #if DEBUG
                                print("[ChatManager] 🛑 Circuit breaker triggered - stopping auto-continue")
                                #endif
                                return // Don't auto-continue
                            }
                        } else {
                            // At least one tool succeeded - reset counter
                            if consecutiveToolFailures > 0 {
                                #if DEBUG
                                print("[ChatManager] ✅ Tool succeeded, resetting failure counter from \(consecutiveToolFailures)")
                                #endif
                            }
                            consecutiveToolFailures = 0
                        }

                        let toolResultsContent = ToolManager.formatResultsForLLM(toolRecords)
                        let continuationPrompt = ToolManager.continuationPrompt(for: toolRecords)
                        let toolResultMessage = Message(
                            role: .user,
                            content: "[Tool Results]\n\n\(toolResultsContent)\n\n\(continuationPrompt)"
                        )
                        updatedChat.messages.append(toolResultMessage)
                        updateChat(updatedChat)

                        await sendMessage(to: updatedChat, content: "")
                    }
                }
            }
        }
    }
    
    func stopGeneration() {
        streamingTask?.cancel()
        streamingTask = nil
        isLoading = false
    }
    
    func regenerateLastMessage(for chat: Chat) async {
        await ensureFullHistoryLoaded(for: chat.id)
        var updatedChat = chat
        
        if let lastAssistantIndex = updatedChat.messages.lastIndex(where: { $0.role == .assistant }) {
            updatedChat.messages.remove(at: lastAssistantIndex)
            updateChat(updatedChat)
            
            if let lastUserMessage = updatedChat.messages.last(where: { $0.role == .user }) {
                await sendMessage(to: updatedChat, content: lastUserMessage.content)
            }
        }
    }
    
    func editAndResendLastMessage(for chat: Chat, newContent: String) async {
        await ensureFullHistoryLoaded(for: chat.id)
        var updatedChat = chat
        
        if let lastUserIndex = updatedChat.messages.lastIndex(where: { $0.role == .user }) {
            if lastUserIndex < updatedChat.messages.count - 1 {
                updatedChat.messages.removeSubrange((lastUserIndex + 1)...)
            }
            updatedChat.messages.remove(at: lastUserIndex)
            updateChat(updatedChat)
            
            await sendMessage(to: updatedChat, content: newContent)
        }
    }
    
    private func buildMessages(for chat: Chat, complexity: TaskComplexity = .complex) -> [[String: Any]] {
        // Check if context should be reset (clear history, keep only system prompt)
        if chat.resetContext {
            #if DEBUG
            print("[ChatManager] resetContext flag detected - clearing message history for chat: \(chat.id)")
            #endif

            // Clear messages and reset flag
            var clearedChat = chat
            clearedChat.messages.removeAll()
            clearedChat.resetContext = false
            clearedChat.title = "New Chat"
            clearedChat.updatedAt = Date()

            // Also reset agent mode state
            clearedChat.agentTasks.removeAll()
            clearedChat.containerId = nil

            // Update the chat
            updateChat(clearedChat)

            // Build system prompt only (no conversation history)
            let enhancedSystemPrompt = buildEnhancedSystemPrompt(for: clearedChat, complexity: complexity)

            let (messages, stats) = contextManager.buildContext(
                from: [],  // Empty messages array
                systemPrompt: enhancedSystemPrompt,
                settings: clearedChat.settings
            )
            contextStats = stats
            return messages
        }

        // Build enhanced system prompt with project and memory context
        let enhancedSystemPrompt = buildEnhancedSystemPrompt(for: chat, complexity: complexity)

        let (messages, stats) = contextManager.buildContext(
            from: chat.messages,
            systemPrompt: enhancedSystemPrompt,
            settings: chat.settings
        )
        contextStats = stats
        return messages
    }

    private func buildEnhancedSystemPrompt(for chat: Chat, complexity: TaskComplexity = .complex) -> String {
        var promptParts: [String] = []

        // 1. Project custom instructions (if chat belongs to a project)
        if let projectId = chat.projectId,
           let project = projectManager?.project(for: projectId),
           !project.customInstructions.isEmpty {
            promptParts.append("## Project Instructions\n\n\(project.customInstructions)")
        }

        // 2. Chat-specific system prompt
        if !chat.systemPrompt.isEmpty {
            promptParts.append("## Instructions\n\n\(chat.systemPrompt)")
        }

        // 3. Agent mode tools (if enabled)
        if chat.isAgentMode {
            // Use minimal fast mode prompt for simple tasks (75-87% faster)
            // Use full agent prompt for complex tasks requiring reasoning
            let agentPrompt: String
            switch complexity {
            case .simple:
                agentPrompt = AgentManager.fastModeSystemPrompt
                #if DEBUG
                print("[ChatManager] 🚀 FAST MODE: Using minimal prompt (\(agentPrompt.count) chars) for simple task")
                #endif
            case .medium, .complex:
                agentPrompt = AgentManager.agentSystemPrompt
                #if DEBUG
                print("[ChatManager] Agent mode active - including full system prompt (\(agentPrompt.count) chars)")
                #endif
            }
            promptParts.append(agentPrompt)
        }

        // 4. Memory context (if enabled)
        if chat.memoryEnabled {
            let memoryContext = memoryManager.buildMemoryContext()
            if !memoryContext.isEmpty {
                promptParts.append(memoryContext)
            }
        }

        return promptParts.joined(separator: "\n\n")
    }
    
    // Expose context manager for UI components
    func getContextManager() -> ContextManager {
        return contextManager
    }
    
    func searchChats(query: String) -> [Chat] {
        guard !query.isEmpty else { return chats }
        
        return chats.filter { chat in
            chat.title.localizedCaseInsensitiveContains(query) ||
            chat.messages.contains { $0.content.localizedCaseInsensitiveContains(query) }
        }
    }
    
    func togglePin(for chat: Chat) {
        var updatedChat = chat
        updatedChat.isPinned.toggle()
        updateChat(updatedChat)
    }

    /// Ollama sometimes aborts streams when it fails to parse its own tool_call JSON.
    /// We ignore these errors because we can still parse the assistant response ourselves.
    private func shouldSuppressToolCallParsingError(_ error: Error) -> Bool {
        guard case OllamaAPI.APIError.ollamaError(let message) = error else {
            return false
        }
        return message.lowercased().contains("error parsing tool call")
    }

    /// Format arguments dictionary as JSON string for synthetic tool call messages
    private func formatArgumentsAsJSON(_ arguments: [String: Any]) -> String {
        guard !arguments.isEmpty else { return "{}" }

        do {
            let data = try JSONSerialization.data(withJSONObject: arguments, options: [.sortedKeys])
            return String(data: data, encoding: .utf8) ?? "{}"
        } catch {
            // Fallback: manual formatting
            let pairs = arguments.map { key, value -> String in
                let valueStr: String
                if let str = value as? String {
                    valueStr = "\"\(str)\""
                } else if let num = value as? Int {
                    valueStr = "\(num)"
                } else if let bool = value as? Bool {
                    valueStr = bool ? "true" : "false"
                } else {
                    valueStr = "\"\(value)\""
                }
                return "\"\(key)\": \(valueStr)"
            }
            return "{\(pairs.joined(separator: ", "))}"
        }
    }
}
