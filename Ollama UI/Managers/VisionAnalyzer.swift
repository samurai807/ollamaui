//
//  VisionAnalyzer.swift
//  Ollama UI
//
//  Created by Assistant on 12/27/24.
//

import Foundation

// OCR modes for deepseek-ocr and similar models
enum OCRMode: String, CaseIterable, Identifiable {
    case auto = "Auto"
    case extractText = "Extract Text"
    case extractWithBounds = "Text + Boundaries"
    case toMarkdown = "To Markdown"
    case toJSON = "To JSON"
    case parseFigure = "Parse Figure"
    case parseTable = "Parse Table"
    case freeOCR = "Free OCR"
    case describeLayout = "Describe Layout"
    case structuredOCR = "Structured OCR"

    var id: String { rawValue }

    var description: String {
        switch self {
        case .auto:
            return "Automatically extract text from image"
        case .extractText:
            return "Extract all text content"
        case .extractWithBounds:
            return "Extract text with bounding box coordinates"
        case .toMarkdown:
            return "Convert document to markdown format"
        case .toJSON:
            return "Output structured JSON with text and positions"
        case .parseFigure:
            return "Parse charts, diagrams, and figures"
        case .parseTable:
            return "Extract table data with structure"
        case .freeOCR:
            return "General OCR extraction"
        case .describeLayout:
            return "Describe the document layout structure"
        case .structuredOCR:
            return "Extract text with full structural information"
        }
    }

    var icon: String {
        switch self {
        case .auto: return "wand.and.stars"
        case .extractText: return "doc.text"
        case .extractWithBounds: return "rectangle.dashed"
        case .toMarkdown: return "text.badge.checkmark"
        case .toJSON: return "curlybraces"
        case .parseFigure: return "chart.bar"
        case .parseTable: return "tablecells"
        case .freeOCR: return "text.viewfinder"
        case .describeLayout: return "rectangle.3.group"
        case .structuredOCR: return "list.bullet.rectangle"
        }
    }
}

@MainActor
class VisionAnalyzer: ObservableObject {
    private let ollamaAPI = OllamaAPI()
    @Published var availableVisionModels: [String] = []
    @Published var selectedVisionModel: String?
    @Published var selectedOCRMode: OCRMode = .auto
    @Published var customSystemPrompt: String = ""

    // Known vision models patterns
    private let visionModelPatterns = [
        "llava",
        "bakllava",
        "moondream",
        "qwen2-vl",
        "qwen2.5-vl",
        "cogvlm",
        "blip",
        "clip",
        "deepseek-ocr",
        "minicpm-v",
        "internvl"
    ]

    // OCR-specific models that work best with specific prompts
    private let ocrModelPatterns = [
        "deepseek-ocr",
        "got-ocr"
    ]

    // Default system prompts for OCR models
    static let defaultOCRSystemPrompt = """
    You are an advanced OCR (Optical Character Recognition) system. Your task is to accurately extract text from images.

    Guidelines:
    - Extract ALL visible text, maintaining the original reading order
    - Preserve formatting: headings, paragraphs, lists, tables
    - For bounding boxes, use normalized coordinates (0-1000 scale)
    - Format: [x1, y1, x2, y2] where (x1,y1) is top-left and (x2,y2) is bottom-right
    - Identify text types: title, heading, paragraph, list item, table cell, caption, footer
    - Note any text that is unclear or partially visible
    - Detect and report text orientation (horizontal/vertical)
    """

    static let defaultVisionSystemPrompt = """
    You are a helpful vision assistant. Analyze images thoroughly and provide detailed, accurate descriptions.
    """
    
    init() {
        Task {
            await loadVisionModels()
        }
    }
    
    func loadVisionModels() async {
        do {
            let models = try await ollamaAPI.listModels()
            
            // Filter for vision models and extract names
            availableVisionModels = models.compactMap { model in
                let modelLower = model.name.lowercased()
                let isVisionModel = visionModelPatterns.contains { pattern in
                    modelLower.contains(pattern)
                }
                return isVisionModel ? model.name : nil
            }
            
            // Auto-select first vision model if available
            if selectedVisionModel == nil && !availableVisionModels.isEmpty {
                selectedVisionModel = availableVisionModels.first
            }
            
            print("Found vision models: \(availableVisionModels)")
        } catch {
            print("Failed to load vision models: \(error)")
        }
    }
    
    func analyzeImage(_ imageData: Data, withPrompt prompt: String? = nil, ocrMode: OCRMode = .auto) async -> String? {
        guard let visionModel = selectedVisionModel ?? availableVisionModels.first else {
            print("No vision model available")
            return nil
        }

        print("Analyzing image with model: \(visionModel)")

        // Determine if this is an OCR model
        let isOCRModel = ocrModelPatterns.contains { visionModel.lowercased().contains($0) }

        // Create appropriate prompt based on model type and mode
        let analysisPrompt: String
        if let customPrompt = prompt {
            analysisPrompt = customPrompt
        } else if isOCRModel {
            // Use OCR-specific prompts for deepseek-ocr
            analysisPrompt = getOCRPrompt(for: ocrMode)
        } else {
            analysisPrompt = "Please describe this image in detail. What do you see? Include any text, objects, people, actions, and context visible in the image."
        }

        // Determine appropriate system prompt
        let systemPrompt: String
        if !customSystemPrompt.isEmpty {
            systemPrompt = customSystemPrompt
        } else if isOCRModel {
            systemPrompt = VisionAnalyzer.defaultOCRSystemPrompt
        } else {
            systemPrompt = VisionAnalyzer.defaultVisionSystemPrompt
        }

        // Build messages for vision model with system prompt
        let messages: [[String: Any]] = [
            [
                "role": "system",
                "content": systemPrompt
            ],
            [
                "role": "user",
                "content": analysisPrompt,
                "images": [imageData.base64EncodedString()]
            ]
        ]

        // Use a simple chat completion for analysis
        do {
            var fullResponse = ""

            for try await chunk in ollamaAPI.streamChat(
                model: visionModel,
                messages: messages,
                settings: ChatSettings()
            ) {
                fullResponse += chunk.message.content
            }

            print("Image analysis complete: \(fullResponse.prefix(200))...")
            return fullResponse
        } catch {
            print("Failed to analyze image: \(error)")
            return nil
        }
    }

    // Get appropriate OCR prompt based on mode
    // DeepSeek OCR supports <|grounding|> token for location-aware extraction
    private func getOCRPrompt(for mode: OCRMode) -> String {
        switch mode {
        case .auto:
            return "Extract all text from this image."

        case .extractText:
            return "Extract all text content from this image. Preserve the reading order and paragraph structure."

        case .extractWithBounds:
            // Use grounding token for bounding box extraction
            return """
            <|grounding|>Extract all text from this image and provide the bounding box coordinates for each text region.
            For each text element, output in this format:
            [text content] -> bbox: [x1, y1, x2, y2]
            where coordinates are normalized (0-1000 scale).
            """

        case .toMarkdown:
            return "<|grounding|>Convert this document image to well-formatted markdown. Preserve headings, lists, tables, and paragraph structure."

        case .toJSON:
            return """
            <|grounding|>Extract all text from this image and return as structured JSON with the following format:
            {
              "blocks": [
                {
                  "text": "extracted text",
                  "type": "paragraph|heading|list|table|caption",
                  "bbox": [x1, y1, x2, y2],
                  "confidence": 0.0-1.0
                }
              ],
              "language": "detected language",
              "orientation": "horizontal|vertical"
            }
            """

        case .parseFigure:
            return "<|grounding|>Parse this figure/chart. Identify: 1) Chart type, 2) Axis labels and values, 3) Legend items, 4) Data points or trends, 5) Title and captions. Provide bounding boxes for key elements."

        case .parseTable:
            return """
            <|grounding|>Extract the table from this image. Return as structured data with:
            1. Column headers with their bounding boxes
            2. Row data with cell boundaries
            3. Merged cells if any
            Format as markdown table with bbox annotations.
            """

        case .freeOCR:
            return "OCR this image and return all visible text."

        case .describeLayout:
            return """
            <|grounding|>Analyze the layout of this document image. Identify and locate:
            1. Text regions (headers, paragraphs, captions)
            2. Image/figure regions
            3. Table regions
            4. Reading order
            Provide bounding boxes for each region in [x1, y1, x2, y2] format (0-1000 scale).
            """

        case .structuredOCR:
            return """
            <|grounding|>Perform structured OCR on this image:
            1. Detect all text regions with bounding boxes
            2. Classify each region (title, heading, paragraph, list, table, caption, footer)
            3. Extract text content preserving formatting
            4. Identify reading order

            Output format for each region:
            [REGION_TYPE] bbox:[x1,y1,x2,y2]
            Content: "extracted text"
            ---
            """
        }
    }

    // Check if a specific model is an OCR model
    func isOCRModel(_ modelName: String) -> Bool {
        return ocrModelPatterns.contains { modelName.lowercased().contains($0) }
    }
    
    func hasVisionModels() -> Bool {
        return !availableVisionModels.isEmpty
    }
    
    func preprocessImagesForChat(images: [Data], userMessage: String) async -> String {
        guard hasVisionModels() else {
            return userMessage
        }

        // Analyze the image(s) using the selected OCR mode
        var imageDescriptions: [String] = []

        for (index, image) in images.enumerated() {
            if let description = await analyzeImage(image, withPrompt: nil, ocrMode: selectedOCRMode) {
                if images.count > 1 {
                    imageDescriptions.append("Image \(index + 1): \(description)")
                } else {
                    imageDescriptions.append(description)
                }
            }
        }

        if imageDescriptions.isEmpty {
            return userMessage
        }

        // Combine the image description with the user's message
        let enhancedMessage = """
        [The user has shared \(images.count) image(s). Here's what I can see:]

        \(imageDescriptions.joined(separator: "\n\n"))

        [User's message:]
        \(userMessage)
        """

        return enhancedMessage
    }
}