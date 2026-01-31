//
//  APISettingsView.swift
//  Ollama UI
//
//  Created by Assistant on 12/27/24.
//

import SwiftUI

struct APISettingsView: View {
    @ObservedObject var apiManager: APIManager
    @ObservedObject var modelManager: ModelManager
    @State private var showingAPIKey = false
    @State private var tempAPIKey = ""
    @Environment(\.dismiss) var dismiss
    
    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("API Settings")
                    .font(.title2)
                    .fontWeight(.semibold)
                
                Spacer()
                
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.escape, modifiers: [])
            }
            .padding()
            
            Divider()
            
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Provider Selection
                    VStack(alignment: .leading, spacing: 12) {
                        Text("API Provider")
                            .font(.headline)
                        
                        ProviderCard(
                            provider: .ollama,
                            isSelected: apiManager.configuration.provider == .ollama,
                            onSelect: { selectProvider(.ollama) }
                        )
                        
                        ProviderCard(
                            provider: .openai,
                            isSelected: apiManager.configuration.provider == .openai,
                            onSelect: { selectProvider(.openai) }
                        )
                        
                        ProviderCard(
                            provider: .anthropic,
                            isSelected: apiManager.configuration.provider == .anthropic,
                            onSelect: { selectProvider(.anthropic) }
                        )
                        
                        ProviderCard(
                            provider: .cerebras,
                            isSelected: apiManager.configuration.provider == .cerebras,
                            onSelect: { selectProvider(.cerebras) }
                        )

                        ProviderCard(
                            provider: .zai,
                            isSelected: apiManager.configuration.provider == .zai,
                            onSelect: { selectProvider(.zai) }
                        )

                        ProviderCard(
                            provider: .openRouter,
                            isSelected: apiManager.configuration.provider == .openRouter,
                            onSelect: { selectProvider(.openRouter) }
                        )
                    }
                    
                    // API Key Section (only for non-Ollama providers)
                    if apiManager.configuration.provider != .ollama {
                        APIKeySection(
                            apiManager: apiManager,
                            tempAPIKey: $tempAPIKey,
                            showingAPIKey: $showingAPIKey,
                            saveAPIKey: saveAPIKey,
                            getAPIKeyHelp: getAPIKeyHelp
                        )
                    }
                    
                    // Information Section
                    InformationSection(provider: apiManager.configuration.provider)
                }
                .padding()
            }
        }
        .frame(width: 600, height: 500)
        .onAppear {
            tempAPIKey = apiManager.configuration.apiKey ?? ""
        }
    }
    
    private func selectProvider(_ provider: APIProvider) {
        apiManager.configuration.provider = provider
        tempAPIKey = apiManager.configuration.apiKey ?? ""
        apiManager.saveConfiguration()
        
        // Update model manager if switching to/from Ollama
        if provider == .ollama {
            modelManager.loadModels()
        }
    }
    
    private func saveAPIKey() {
        apiManager.configuration.apiKey = tempAPIKey
        apiManager.validateAPIKey()
    }
    
    private func getAPIKeyHelp() -> String {
        switch apiManager.configuration.provider {
        case .ollama:
            return ""
        case .openai:
            return "Your API key should start with 'sk-'"
        case .anthropic:
            return "Your API key should start with 'sk-ant-'"
        case .cerebras:
            return "Use the Cerebras API key from the Cerebras Cloud dashboard"
        case .zai:
            return "Use your z.ai (Zhipu) developer API key"
        case .openRouter:
            return "Your API key should start with 'sk-or-'"
        }
    }
}

struct InformationSection: View {
    let provider: APIProvider
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Information")
                .font(.headline)
            
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    switch provider {
                    case .ollama:
                        Label("Local models running on your machine", systemImage: "server.rack")
                        Label("No API key required", systemImage: "checkmark.circle")
                        Label("Free and private", systemImage: "lock")
                        
                    case .openai:
                        Label("OpenAI's GPT models", systemImage: "brain")
                        Label("Requires OpenAI API key", systemImage: "key")
                        Link("Get API key from OpenAI", destination: URL(string: "https://platform.openai.com/api-keys")!)
                            .font(.caption)
                        
                    case .anthropic:
                        Label("Anthropic's Claude models", systemImage: "sparkles")
                        Label("Requires Anthropic API key", systemImage: "key")
                        Link("Get API key from Anthropic", destination: URL(string: "https://console.anthropic.com/settings/keys")!)
                            .font(.caption)
                    case .cerebras:
                        Label("Cerebras-hosted Llama 3.x models", systemImage: "cpu")
                        Label("Requires Cerebras API key", systemImage: "key")
                        Label("Supports fast hosted inference", systemImage: "speedometer")
                        Link("Manage Cerebras API keys", destination: URL(string: "https://cloud.cerebras.ai")!)
                            .font(.caption)
                    case .zai:
                        Label("GLM models hosted by z.ai", systemImage: "bolt")
                        Label("Requires z.ai developer API key", systemImage: "key")
                        Label("Streaming chat completions endpoint", systemImage: "waveform.path.ecg")
                        Link("Manage z.ai API keys", destination: URL(string: "https://open.bigmodel.cn")!)
                            .font(.caption)
                    case .openRouter:
                        Label("Access 100+ models via OpenRouter", systemImage: "globe")
                        Label("Requires OpenRouter API key", systemImage: "key")
                        Label("Supports reasoning models", systemImage: "brain")
                        Link("Get API key from OpenRouter", destination: URL(string: "https://openrouter.ai/keys")!)
                            .font(.caption)
                    }
                }
                .font(.system(size: 13))
            }
        }
    }
}

struct APIKeySection: View {
    @ObservedObject var apiManager: APIManager
    @Binding var tempAPIKey: String
    @Binding var showingAPIKey: Bool
    let saveAPIKey: () -> Void
    let getAPIKeyHelp: () -> String
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("API Key")
                .font(.headline)
            
            HStack {
                if showingAPIKey {
                    TextField("Enter your API key", text: $tempAPIKey)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            saveAPIKey()
                        }
                } else {
                    SecureField("Enter your API key", text: $tempAPIKey)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            saveAPIKey()
                        }
                }
                
                Button(action: { showingAPIKey.toggle() }) {
                    Image(systemName: showingAPIKey ? "eye.slash" : "eye")
                }
                .buttonStyle(.plain)
                
                Button("Save") {
                    saveAPIKey()
                }
                .disabled(tempAPIKey.isEmpty)
            }
            
            if let error = apiManager.keyValidationError {
                Text(error)
                    .font(.caption)
                    .foregroundColor(.red)
            }
            
            Text(getAPIKeyHelp())
                .font(.caption)
                .foregroundColor(.secondary)
        }
        
        // Model Selection for External Providers
        VStack(alignment: .leading, spacing: 12) {
            Text("Model")
                .font(.headline)
            
            Picker("Model", selection: $apiManager.configuration.selectedModel) {
                Text("Select a model").tag(String?.none)
                
                ForEach(apiManager.getAvailableModels(), id: \.self) { model in
                    Text(model).tag(String?.some(model))
                }
            }
            .pickerStyle(.menu)
            .onChange(of: apiManager.configuration.selectedModel) { _, _ in
                apiManager.saveConfiguration()
            }
        }
    }
}

struct ProviderCard: View {
    let provider: APIProvider
    let isSelected: Bool
    let onSelect: () -> Void
    
    var body: some View {
        Button(action: onSelect) {
            HStack {
                Image(systemName: provider.icon)
                    .font(.title2)
                    .foregroundColor(isSelected ? .white : .accentColor)
                    .frame(width: 40)
                
                VStack(alignment: .leading) {
                    Text(provider.rawValue)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(isSelected ? .white : .primary)
                    
                    Text(provider.requiresAPIKey ? "Requires API key" : "No API key needed")
                        .font(.caption)
                        .foregroundColor(isSelected ? .white.opacity(0.8) : .secondary)
                }
                
                Spacer()
                
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.white)
                }
            }
            .padding()
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isSelected ? Color.accentColor : Color(NSColor.controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isSelected ? Color.clear : Color.gray.opacity(0.2), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}
