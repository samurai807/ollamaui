//
//  ModelManagerView.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 9/8/25.
//

import SwiftUI

struct ModelManagerView: View {
    @ObservedObject var modelManager: ModelManager
    @Environment(\.dismiss) var dismiss
    @State private var modelToPull = ""
    @State private var showingDeleteConfirmation = false
    @State private var modelToDelete: OllamaModel?
    
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Model Manager")
                    .font(.title2)
                    .fontWeight(.semibold)
                
                Spacer()
                
                Button("Done") {
                    dismiss()
                }
            }
            .padding()
            
            Divider()
            
            if modelManager.isLoading {
                ProgressView("Loading models...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 16) {
                    PullModelView(
                        modelName: $modelToPull,
                        modelManager: modelManager
                    )
                    
                    Divider()
                    
                    InstalledModelsView(
                        modelManager: modelManager,
                        showingDeleteConfirmation: $showingDeleteConfirmation,
                        modelToDelete: $modelToDelete
                    )
                }
                .padding()
            }
        }
        .frame(width: 600, height: 500)
        .alert("Delete Model", isPresented: $showingDeleteConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                if let model = modelToDelete {
                    Task {
                        await modelManager.deleteModel(model)
                    }
                }
            }
        } message: {
            Text("Are you sure you want to delete \(modelToDelete?.name ?? "this model")? This action cannot be undone.")
        }
    }
}

struct PullModelView: View {
    @Binding var modelName: String
    @ObservedObject var modelManager: ModelManager
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Pull New Model")
                .font(.headline)
            
            HStack {
                TextField("Model name (e.g., llama3.1:8b)", text: $modelName)
                    .textFieldStyle(.roundedBorder)
                
                Button(action: pullModel) {
                    Text("Pull")
                }
                .disabled(modelName.isEmpty || modelManager.pullProgress > 0)
            }
            
            if modelManager.pullProgress > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(modelManager.pullStatus)
                            .font(.caption)
                        
                        Spacer()
                        
                        Button("Cancel") {
                            modelManager.cancelPull()
                        }
                        .buttonStyle(.plain)
                    }
                    
                    ProgressView(value: modelManager.pullProgress)
                        .progressViewStyle(.linear)
                    
                    Text("\(Int(modelManager.pullProgress * 100))%")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            
            Text("Popular models: llama3.1:8b, mistral:7b, phi3:mini, qwen2:7b")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }
    
    private func pullModel() {
        modelManager.pullModel(name: modelName)
    }
}

struct InstalledModelsView: View {
    @ObservedObject var modelManager: ModelManager
    @Binding var showingDeleteConfirmation: Bool
    @Binding var modelToDelete: OllamaModel?
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Installed Models")
                    .font(.headline)
                
                Spacer()
                
                Button(action: modelManager.loadModels) {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.plain)
            }
            
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(modelManager.models) { model in
                        ModelRowView(
                            model: model,
                            isSelected: modelManager.selectedModel?.id == model.id,
                            onSelect: { modelManager.selectModel(model) },
                            onDelete: {
                                modelToDelete = model
                                showingDeleteConfirmation = true
                            }
                        )
                    }
                }
            }
            .frame(maxHeight: 300)
            .background(Color(NSColor.controlBackgroundColor))
            .cornerRadius(8)
            
            if modelManager.models.isEmpty {
                Text("No models installed. Pull a model to get started.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding()
            }
        }
    }
}

struct ModelRowView: View {
    let model: OllamaModel
    let isSelected: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void
    
    @State private var isHovering = false
    
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.name)
                    .font(.system(size: 13, weight: .medium))
                
                HStack(spacing: 12) {
                    Text(formatSize(model.size))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    
                    if let details = model.details {
                        if let paramSize = details.parameterSize {
                            Text(paramSize)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        
                        if let quant = details.quantizationLevel {
                            Text(quant)
                                .font(.caption)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.2))
                                .cornerRadius(4)
                        }
                    }
                    
                    Text(model.modifiedAt, style: .relative)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            
            Spacer()
            
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.accentColor)
            }
            
            if isHovering {
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .foregroundColor(.red)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .background(isSelected ? Color.accentColor.opacity(0.1) : Color.clear)
        .cornerRadius(6)
        .onTapGesture {
            onSelect()
        }
        .onHover { hovering in
            isHovering = hovering
        }
    }
    
    private func formatSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        return formatter.string(fromByteCount: bytes)
    }
}