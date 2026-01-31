//
//  ChatModelSelector.swift
//  Ollama UI
//
//  Compact inline model selector for chat header
//

import SwiftUI

struct ChatModelSelector: View {
    let currentModel: String
    @ObservedObject var modelManager: ModelManager
    @ObservedObject var apiManager: APIManager
    let onModelSelected: (String) -> Void

    @State private var isExpanded = false
    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Compact dropdown button
            Button(action: {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                    isExpanded.toggle()
                }
            }) {
                HStack(spacing: 4) {
                    Image(systemName: isLocalModel ? "cpu" : "cloud")
                        .font(.system(size: 10))

                    Text(displayModelName)
                        .font(.caption)
                        .lineLimit(1)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .medium))
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .foregroundColor(isHovering ? .accentColor : .secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(isHovering ? Color.accentColor.opacity(0.1) : Color.clear)
                )
            }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }
            .popover(isPresented: $isExpanded, arrowEdge: .bottom) {
                modelListPopover
            }
        }
    }

    private var isLocalModel: Bool {
        modelManager.models.contains { $0.name == currentModel }
    }

    private var displayModelName: String {
        if currentModel.isEmpty {
            return "Select Model"
        }
        // Show just the base model name without the tag
        return String(currentModel.split(separator: ":").first ?? Substring(currentModel))
    }

    // Get cloud provider - use current if it's a cloud provider, otherwise check if API key exists
    private var cloudProvider: APIProvider? {
        let provider = apiManager.configuration.provider
        if provider != .ollama {
            return provider
        }
        if
            let selectedModel = apiManager.configuration.selectedModel,
            let matchedProvider = APIProvider.provider(forModelName: selectedModel),
            let apiKey = apiManager.configuration.apiKey(for: matchedProvider),
            !apiKey.isEmpty {
            return matchedProvider
        }

        return apiManager.configuration.configuredProviders().first
    }

    private var cloudModels: [String] {
        guard let provider = cloudProvider else { return [] }
        return provider.models
    }

    private var cloudProviderName: String {
        cloudProvider?.rawValue ?? "Cloud API"
    }

    private var modelListPopover: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Switch Model")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            // Model list
            ScrollView {
                VStack(spacing: 2) {
                    // Local Ollama Models Section
                    if !modelManager.models.isEmpty {
                        HStack {
                            Image(systemName: "cpu")
                                .font(.system(size: 10))
                            Text("Local (Ollama)")
                                .font(.system(size: 10, weight: .medium))
                            Spacer()
                        }
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)

                        ForEach(modelManager.models) { model in
                            CompactModelRow(
                                modelName: model.name,
                                displayName: String(model.name.split(separator: ":").first ?? Substring(model.name)),
                                detail: formatSize(model.size),
                                isLocal: true,
                                isVision: model.name.lowercased().contains("vision") || model.name.lowercased().contains("llava"),
                                isSelected: currentModel == model.name,
                                action: {
                                    withAnimation(.spring(response: 0.2, dampingFraction: 0.8)) {
                                        onModelSelected(model.name)
                                        isExpanded = false
                                    }
                                }
                            )
                        }
                    }

                    // Cloud API Models Section
                    if !cloudModels.isEmpty {
                        if !modelManager.models.isEmpty {
                            Divider()
                                .padding(.vertical, 4)
                        }

                        HStack {
                            Image(systemName: "cloud")
                                .font(.system(size: 10))
                            Text(cloudProviderName)
                                .font(.system(size: 10, weight: .medium))
                            Spacer()
                        }
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)

                        ForEach(cloudModels, id: \.self) { modelName in
                            CompactModelRow(
                                modelName: modelName,
                                displayName: modelName,
                                detail: cloudProviderName,
                                isLocal: false,
                                isVision: false,
                                isSelected: currentModel == modelName,
                                action: {
                                    withAnimation(.spring(response: 0.2, dampingFraction: 0.8)) {
                                        onModelSelected(modelName)
                                        isExpanded = false
                                    }
                                }
                            )
                        }
                    }

                    // Empty state
                    if modelManager.models.isEmpty && cloudModels.isEmpty {
                        HStack {
                            Image(systemName: "exclamationmark.triangle")
                                .foregroundColor(.orange)
                            Text("No models available")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 12)
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(maxHeight: 300)
        }
        .frame(width: 240)
        .background(Color(NSColor.controlBackgroundColor))
    }

    private func formatSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        return formatter.string(fromByteCount: bytes)
    }
}

struct CompactModelRow: View {
    let modelName: String
    let displayName: String
    let detail: String
    let isLocal: Bool
    let isVision: Bool
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                // Selection indicator
                Circle()
                    .fill(isSelected ? Color.accentColor : Color.clear)
                    .frame(width: 5, height: 5)

                // Icon
                Image(systemName: isLocal ? "cpu" : "cloud")
                    .font(.system(size: 10))
                    .foregroundColor(isLocal ? .green : .blue)
                    .frame(width: 14)

                VStack(alignment: .leading, spacing: 1) {
                    Text(displayName)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                        .foregroundColor(.primary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(detail)
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)

                        if isVision {
                            Label("Vision", systemImage: "eye")
                                .font(.system(size: 9))
                                .foregroundColor(.purple)
                        }
                    }
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(isHovering ? Color.accentColor.opacity(0.1) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}
