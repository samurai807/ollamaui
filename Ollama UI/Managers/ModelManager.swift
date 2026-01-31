//
//  ModelManager.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 9/8/25.
//

import Foundation
import Combine

@MainActor
class ModelManager: ObservableObject {
    @Published var models: [OllamaModel] = []
    @Published var selectedModel: OllamaModel?
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var pullProgress: Double = 0
    @Published var pullStatus: String = ""
    @Published var showingModelPull = false
    
    private let ollamaAPI = OllamaAPI()
    private var pullTask: Task<Void, Never>?
    private var preloadTask: Task<Void, Never>?

    init() {
        loadModels()
        // Pre-warm connection on init to eliminate cold-start latency
        Task {
            await ollamaAPI.warmConnection()
        }
    }

    /// Pre-load a model into memory to eliminate cold-start latency
    /// Call this when a model is selected to prepare it for faster first response
    func preloadModel(_ modelName: String) async {
        // Cancel any existing preload
        preloadTask?.cancel()

        preloadTask = Task {
            #if DEBUG
            print("[ModelManager] Pre-loading model: \(modelName)")
            #endif

            // Send a minimal generate request to load model into memory
            let settings = ChatSettings()
            do {
                _ = try await ollamaAPI.generateCompletion(
                    model: modelName,
                    prompt: "",  // Empty prompt - just load model
                    settings: ChatSettings(
                        temperature: settings.temperature,
                        topP: settings.topP,
                        topK: settings.topK,
                        repeatPenalty: settings.repeatPenalty,
                        seed: nil,
                        maxTokens: 1,  // Generate minimum tokens
                        numCtx: 128    // Minimum context
                    )
                )
                #if DEBUG
                print("[ModelManager] Model \(modelName) pre-loaded successfully")
                #endif
            } catch {
                #if DEBUG
                print("[ModelManager] Failed to pre-load model: \(error.localizedDescription)")
                #endif
            }
        }
    }
    
    func loadModels() {
        Task {
            isLoading = true
            errorMessage = nil
            do {
                models = try await ollamaAPI.listModels()
                if selectedModel == nil, let first = models.first {
                    selectedModel = first
                    // Pre-load the first selected model
                    await preloadModel(first.name)
                }
                #if DEBUG
                print("[ModelManager] Loaded models: \(models.map { $0.name })")
                #endif
            } catch {
                #if DEBUG
                print("[ModelManager] Error loading models: \(error)")
                #endif
                errorMessage = error.localizedDescription
                // If we can't connect, still show known model
                if models.isEmpty {
                    models = [OllamaModel(
                        name: "gpt-oss:latest",
                        modifiedAt: Date(),
                        size: 0,
                        digest: "",
                        details: nil
                    )]
                    selectedModel = models.first
                }
            }
            isLoading = false
        }
    }
    
    func pullModel(name: String) {
        pullTask?.cancel()
        pullProgress = 0
        pullStatus = "Starting download..."
        
        pullTask = Task {
            do {
                for try await progress in ollamaAPI.pullModel(name: name) {
                    if !Task.isCancelled {
                        await MainActor.run {
                            self.pullStatus = progress.status
                            
                            if let total = progress.total,
                               let completed = progress.completed,
                               total > 0 {
                                self.pullProgress = Double(completed) / Double(total)
                            }
                        }
                    }
                }
                
                await MainActor.run {
                    self.pullStatus = "Download complete!"
                    self.pullProgress = 1.0
                    self.loadModels()
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    self.pullStatus = "Download failed"
                }
            }
        }
    }
    
    func cancelPull() {
        pullTask?.cancel()
        pullTask = nil
        pullProgress = 0
        pullStatus = ""
    }
    
    func deleteModel(_ model: OllamaModel) async {
        do {
            try await ollamaAPI.deleteModel(name: model.name)
            loadModels()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    func selectModel(_ model: OllamaModel) {
        selectedModel = model
        // Pre-load model for faster first response
        Task {
            await preloadModel(model.name)
        }
    }
}