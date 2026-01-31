//
//  ModelSelectorView.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 9/8/25.
//

import SwiftUI

struct ModelSelectorView: View {
    @ObservedObject var modelManager: ModelManager
    @State private var showingModelManager = false
    @State private var isExpanded = false
    @State private var isHovering = false

    var body: some View {
        VStack(spacing: 0) {
            // Custom dropdown button
            Button(action: { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { isExpanded.toggle() } }) {
                HStack(spacing: 10) {
                    // Model icon
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [.accentColor.opacity(0.2), .accentColor.opacity(0.1)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 32, height: 32)

                        Image(systemName: "cpu")
                            .font(.system(size: 14))
                            .foregroundColor(.accentColor)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        if let model = modelManager.selectedModel {
                            Text(String(model.name.split(separator: ":").first ?? Substring(model.name)))
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                            Text(formatSize(model.size))
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                        } else {
                            Text("Select Model")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.secondary)
                        }
                    }

                    Spacer()

                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color(NSColor.controlBackgroundColor))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(isHovering ? Color.accentColor.opacity(0.3) : Color.gray.opacity(0.2), lineWidth: 1)
                        )
                )
            }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }

            // Dropdown content
            if isExpanded {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 2) {
                            if modelManager.models.isEmpty {
                                HStack {
                                    Image(systemName: "exclamationmark.triangle")
                                        .foregroundColor(.orange)
                                    Text("No models available")
                                        .font(.system(size: 12))
                                        .foregroundColor(.secondary)
                                }
                                .padding(.vertical, 12)
                            } else {
                                ForEach(modelManager.models) { model in
                                    ModelDropdownRow(
                                        model: model,
                                        isSelected: modelManager.selectedModel?.id == model.id,
                                        action: {
                                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                                modelManager.selectedModel = model
                                                isExpanded = false
                                            }
                                        }
                                    )
                                }
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .frame(maxHeight: 200)

                    Divider()

                    // Manage models button
                    Button(action: {
                        showingModelManager = true
                        isExpanded = false
                    }) {
                        HStack {
                            Image(systemName: "square.stack.3d.up")
                                .font(.system(size: 12))
                            Text("Manage Models")
                                .font(.system(size: 12))
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(.accentColor)
                }
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color(NSColor.controlBackgroundColor))
                        .shadow(color: Color.black.opacity(0.1), radius: 8, x: 0, y: 4)
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
                .padding(.top, 4)
            }
        }
        .onAppear {
            if modelManager.models.isEmpty {
                modelManager.loadModels()
            }
        }
        .sheet(isPresented: $showingModelManager) {
            ModelManagerView(modelManager: modelManager)
        }
    }

    private func formatSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        return formatter.string(fromByteCount: bytes)
    }
}

struct ModelDropdownRow: View {
    let model: OllamaModel
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                // Selection indicator
                Circle()
                    .fill(isSelected ? Color.accentColor : Color.clear)
                    .frame(width: 6, height: 6)

                VStack(alignment: .leading, spacing: 2) {
                    Text(String(model.name.split(separator: ":").first ?? Substring(model.name)))
                        .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                        .foregroundColor(.primary)

                    HStack(spacing: 8) {
                        Text(formatSize(model.size))
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)

                        if model.name.lowercased().contains("vision") || model.name.lowercased().contains("llava") {
                            Label("Vision", systemImage: "eye")
                                .font(.system(size: 9))
                                .foregroundColor(.purple)
                        }
                    }
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isHovering ? Color.accentColor.opacity(0.1) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }

    private func formatSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        return formatter.string(fromByteCount: bytes)
    }
}