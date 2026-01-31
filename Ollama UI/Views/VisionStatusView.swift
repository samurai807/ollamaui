//
//  VisionStatusView.swift
//  Ollama UI
//
//  Created by Assistant on 12/27/24.
//

import SwiftUI

struct VisionStatusView: View {
    @ObservedObject var visionAnalyzer: VisionAnalyzer
    let hasAttachments: Bool

    // Check if current model is an OCR model
    private var isOCRModelSelected: Bool {
        guard let model = visionAnalyzer.selectedVisionModel else { return false }
        return visionAnalyzer.isOCRModel(model)
    }

    var body: some View {
        if hasAttachments && visionAnalyzer.hasVisionModels() {
            HStack(spacing: 6) {
                Image(systemName: isOCRModelSelected ? "doc.text.viewfinder" : "eye.circle.fill")
                    .font(.system(size: 12))
                    .foregroundColor(isOCRModelSelected ? .blue : .green)

                Text(isOCRModelSelected ? "OCR: \(visionAnalyzer.selectedVisionModel ?? "Auto")" : "Vision: \(visionAnalyzer.selectedVisionModel ?? "Auto")")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)

                if !visionAnalyzer.availableVisionModels.isEmpty {
                    Menu {
                        ForEach(visionAnalyzer.availableVisionModels, id: \.self) { model in
                            Button(model) {
                                visionAnalyzer.selectedVisionModel = model
                            }
                        }
                    } label: {
                        Image(systemName: "chevron.down.circle")
                            .font(.system(size: 10))
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 20)
                }

                // Show OCR mode selector for OCR models
                if isOCRModelSelected {
                    Divider()
                        .frame(height: 12)

                    Menu {
                        ForEach(OCRMode.allCases) { mode in
                            Button {
                                visionAnalyzer.selectedOCRMode = mode
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: mode.icon)
                                        .frame(width: 16)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack {
                                            Text(mode.rawValue)
                                            if mode == visionAnalyzer.selectedOCRMode {
                                                Image(systemName: "checkmark")
                                                    .foregroundColor(.accentColor)
                                            }
                                        }
                                        Text(mode.description)
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: visionAnalyzer.selectedOCRMode.icon)
                                .font(.system(size: 10))
                            Text(visionAnalyzer.selectedOCRMode.rawValue)
                                .font(.system(size: 10))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8))
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .help(visionAnalyzer.selectedOCRMode.description)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(isOCRModelSelected ? Color.blue.opacity(0.1) : Color.green.opacity(0.1))
            .cornerRadius(6)
        } else if hasAttachments && !visionAnalyzer.hasVisionModels() {
            HStack(spacing: 6) {
                Image(systemName: "eye.slash.circle")
                    .font(.system(size: 12))
                    .foregroundColor(.orange)
                
                Text("No vision models available")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                
                Button(action: {
                    Task {
                        await visionAnalyzer.loadVisionModels()
                    }
                }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.orange.opacity(0.1))
            .cornerRadius(6)
        }
    }
}

struct VisionModelSelector: View {
    @ObservedObject var visionAnalyzer: VisionAnalyzer
    @State private var showingInfo = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Vision Analysis", systemImage: "eye.circle.fill")
                    .font(.system(size: 12, weight: .medium))
                
                Spacer()
                
                Button(action: { showingInfo.toggle() }) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)
            }
            
            if visionAnalyzer.hasVisionModels() {
                Picker("Vision Model", selection: $visionAnalyzer.selectedVisionModel) {
                    Text("Auto-select").tag(String?.none)
                    ForEach(visionAnalyzer.availableVisionModels, id: \.self) { model in
                        Text(model).tag(String?.some(model))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                
                Text("Images will be analyzed with \(visionAnalyzer.selectedVisionModel ?? "auto-selected model")")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                Text("No vision models installed")
                    .font(.caption)
                    .foregroundColor(.orange)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Run one of these commands:")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text("ollama pull deepseek-ocr")
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                        .textSelection(.enabled)
                    Text("ollama pull qwen2.5-vl:7b")
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                        .textSelection(.enabled)
                }
            }
            
            if showingInfo {
                Text("When you attach images to a message, they will be analyzed using a vision model first. The analysis is then sent to your selected chat model for response.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.top, 4)
            }
        }
        .padding(12)
        .background(Color(NSColor.controlBackgroundColor))
        .cornerRadius(8)
    }
}