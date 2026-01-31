//
//  ModelSpeedAdvisorView.swift
//  Ollama UI
//
//  Highlights when a heavy model is selected and suggests faster alternatives
//

import SwiftUI

struct ModelSpeedAdvisorView: View {
    let model: OllamaModel
    let fasterModels: [OllamaModel]
    let onModelSelected: (OllamaModel) -> Void
    let onDismiss: (() -> Void)?

    private var displayedAlternatives: [OllamaModel] {
        Array(fasterModels.prefix(3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Label {
                    Text("\(model.baseDisplayName) prioritizes quality over raw speed (\(model.performanceTier.warmupRangeDescription)).")
                        .font(.system(size: 12, weight: .semibold))
                } icon: {
                    Image(systemName: "tortoise.fill")
                        .foregroundColor(.orange)
                }

                Spacer(minLength: 0)

                if let onDismiss {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.secondary)
                            .padding(6)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss model speed hint")
                }
            }

            Text("For quicker iterations, switch to a smaller model. You can always return to \(model.baseDisplayName) when you need the best quality.")
                .font(.system(size: 12))
                .foregroundColor(.secondary)

            if !displayedAlternatives.isEmpty {
                Text("Fast installed models")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(displayedAlternatives, id: \.id) { alternative in
                        Button(action: { onModelSelected(alternative) }) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(alternative.baseDisplayName)
                                        .font(.system(size: 12, weight: .medium))
                                    Text("\(formatSize(alternative.size)) · \(alternative.performanceTier.title)")
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Image(systemName: "hare.fill")
                                    .foregroundColor(.accentColor)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(Color.accentColor.opacity(0.08))
                            .cornerRadius(8)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                Text("Install an 8–10B model (e.g., llama3.1:8b, mistral:7b) from the Model Manager for snappier replies.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.orange.opacity(0.12))
        )
    }

    private func formatSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        return formatter.string(fromByteCount: bytes)
    }
}
