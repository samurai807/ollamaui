//
//  OllamaModel.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 9/8/25.
//

import Foundation

struct OllamaModel: Identifiable, Codable, Hashable, Equatable {
    var id: String { name }
    let name: String
    let modifiedAt: Date
    let size: Int64
    let digest: String
    let details: ModelDetails?
    
    enum CodingKeys: String, CodingKey {
        case name
        case modifiedAt = "modified_at"
        case size
        case digest
        case details
    }
    
    struct ModelDetails: Codable, Hashable, Equatable {
        let format: String?
        let family: String?
        let families: [String]?
        let parameterSize: String?
        let quantizationLevel: String?
        
        enum CodingKeys: String, CodingKey {
            case format
            case family
            case families
            case parameterSize = "parameter_size"
            case quantizationLevel = "quantization_level"
        }
    }
    
    static func == (lhs: OllamaModel, rhs: OllamaModel) -> Bool {
        lhs.name == rhs.name
    }
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(name)
    }
}

struct OllamaModelResponse: Codable {
    let models: [OllamaModel]
}

struct OllamaPullProgress: Codable {
    let status: String
    let digest: String?
    let total: Int64?
    let completed: Int64?
}

enum ModelPerformanceTier {
    case quick
    case balanced
    case premium

    var title: String {
        switch self {
        case .quick: return "Fast"
        case .balanced: return "Balanced"
        case .premium: return "Maximum Quality"
        }
    }

    var warmupRangeDescription: String {
        switch self {
        case .quick: return "~1-2s warm-up"
        case .balanced: return "~4-6s warm-up"
        case .premium: return "~8-12s warm-up"
        }
    }
}

extension OllamaModel {
    var baseDisplayName: String {
        String(name.split(separator: ":").first ?? Substring(name))
    }

    var performanceTier: ModelPerformanceTier {
        let params = approximateParameterCount
        if params <= 8 {
            return .quick
        } else if params <= 15 {
            return .balanced
        } else {
            return .premium
        }
    }

    var estimatedWarmupSeconds: Int {
        switch performanceTier {
        case .quick: return 2
        case .balanced: return 5
        case .premium: return 9
        }
    }

    private var approximateParameterCount: Double {
        if let parsed = parseParameterCount(details?.parameterSize) {
            return parsed
        }

        // Rough fallback: map binary size to parameter estimate (quantized models roughly 0.7 GB per billion params)
        let sizeInGB = Double(size) / 1_073_741_824.0
        return max(1, sizeInGB / 0.7)
    }

    private func parseParameterCount(_ raw: String?) -> Double? {
        guard let raw = raw?.lowercased(), !raw.isEmpty else { return nil }
        let multiplier: Double
        if raw.contains("t") {
            multiplier = 1_000
        } else if raw.contains("m") {
            multiplier = 0.001
        } else {
            multiplier = 1
        }

        let numeric = raw.replacingOccurrences(of: "[^0-9.]", with: "", options: .regularExpression)
        guard let value = Double(numeric) else { return nil }
        return value * multiplier
    }
}
