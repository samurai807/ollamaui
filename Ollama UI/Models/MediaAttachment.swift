//
//  MediaAttachment.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 12/27/24.
//

import Foundation
import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import AVFoundation

// Media attachment model
struct MediaAttachment: Identifiable, Codable {
    let id: UUID
    let messageId: UUID
    let type: MediaType
    let fileName: String
    let fileSize: Int64
    let mimeType: String
    let localPath: String
    let thumbnailPath: String?
    let metadata: MediaMetadata
    let uploadedAt: Date
    let processedAt: Date?
    var extractedText: String?
    var analysisResult: String?
    
    init(
        id: UUID = UUID(),
        messageId: UUID,
        type: MediaType,
        fileName: String,
        fileSize: Int64,
        mimeType: String,
        localPath: String,
        thumbnailPath: String? = nil,
        metadata: MediaMetadata = MediaMetadata(),
        uploadedAt: Date = Date(),
        processedAt: Date? = nil,
        extractedText: String? = nil,
        analysisResult: String? = nil
    ) {
        self.id = id
        self.messageId = messageId
        self.type = type
        self.fileName = fileName
        self.fileSize = fileSize
        self.mimeType = mimeType
        self.localPath = localPath
        self.thumbnailPath = thumbnailPath
        self.metadata = metadata
        self.uploadedAt = uploadedAt
        self.processedAt = processedAt
        self.extractedText = extractedText
        self.analysisResult = analysisResult
    }
}

enum MediaType: String, Codable, CaseIterable {
    case image = "image"
    case pdf = "pdf"
    case document = "document"
    case audio = "audio"
    case video = "video"
    case archive = "archive"
    case code = "code"
    case data = "data"
    case unknown = "unknown"
    
    var icon: String {
        switch self {
        case .image: return "photo"
        case .pdf: return "doc.text"
        case .document: return "doc"
        case .audio: return "waveform"
        case .video: return "video"
        case .archive: return "archivebox"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .data: return "tablecells"
        case .unknown: return "doc.questionmark"
        }
    }
    
    var color: Color {
        switch self {
        case .image: return .blue
        case .pdf: return .red
        case .document: return .orange
        case .audio: return .purple
        case .video: return .pink
        case .archive: return .brown
        case .code: return .green
        case .data: return .teal
        case .unknown: return .gray
        }
    }
    
    static func from(mimeType: String) -> MediaType {
        if mimeType.starts(with: "image/") { return .image }
        if mimeType == "application/pdf" { return .pdf }
        if mimeType.starts(with: "audio/") { return .audio }
        if mimeType.starts(with: "video/") { return .video }
        if mimeType.contains("zip") || mimeType.contains("tar") || mimeType.contains("rar") { return .archive }
        if mimeType.contains("text/") || mimeType.contains("source") { return .code }
        if mimeType.contains("sheet") || mimeType.contains("csv") { return .data }
        if mimeType.contains("document") || mimeType.contains("word") { return .document }
        return .unknown
    }
}

struct MediaMetadata: Codable {
    var width: Int?
    var height: Int?
    var duration: Double?
    var pageCount: Int?
    var wordCount: Int?
    var encoding: String?
    var compression: String?
    var colorSpace: String?
    var bitRate: Int?
    var frameRate: Double?
    var sampleRate: Int?
    var channels: Int?
    var title: String?
    var author: String?
    var createdDate: Date?
    var modifiedDate: Date?
    var tags: [String] = []
}

// Media processor for handling different file types
@MainActor
class MediaProcessor: ObservableObject {
    @Published var isProcessing = false
    @Published var processingProgress: Double = 0
    @Published var processingStatus: String = ""
    
    private let fileManager = FileManager.default
    private let documentsPath: URL
    
    init() {
        self.documentsPath = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
            .appendingPathComponent("OllamaChat")
            .appendingPathComponent("Attachments")
        
        // Create attachments directory if needed
        try? fileManager.createDirectory(at: documentsPath, withIntermediateDirectories: true)
    }
    
    func processFile(at url: URL, for messageId: UUID) async throws -> MediaAttachment {
        isProcessing = true
        processingProgress = 0
        processingStatus = "Processing \(url.lastPathComponent)..."
        
        defer {
            isProcessing = false
            processingProgress = 1.0
            processingStatus = ""
        }
        
        // Get file attributes
        let attributes = try fileManager.attributesOfItem(atPath: url.path)
        let fileSize = attributes[.size] as? Int64 ?? 0
        
        // Determine media type
        let mimeType = getMimeType(for: url)
        let mediaType = MediaType.from(mimeType: mimeType)
        
        // Copy file to app storage
        let fileName = url.lastPathComponent
        let localPath = documentsPath.appendingPathComponent("\(UUID().uuidString)_\(fileName)")
        try fileManager.copyItem(at: url, to: localPath)
        
        processingProgress = 0.3
        
        // Process based on type
        var metadata = MediaMetadata()
        var thumbnailPath: String?
        var extractedText: String?
        
        switch mediaType {
        case .image:
            (metadata, thumbnailPath) = try await processImage(at: localPath)
            processingProgress = 0.7
            
        case .pdf:
            (metadata, extractedText, thumbnailPath) = try await processPDF(at: localPath)
            processingProgress = 0.7
            
        case .document:
            extractedText = try await processDocument(at: localPath)
            processingProgress = 0.7
            
        case .audio:
            (metadata, extractedText) = try await processAudio(at: localPath)
            processingProgress = 0.7
            
        case .code:
            extractedText = try String(contentsOf: localPath, encoding: .utf8)
            metadata.wordCount = extractedText?.components(separatedBy: .whitespacesAndNewlines).count
            processingProgress = 0.7
            
        case .data:
            extractedText = try await processDataFile(at: localPath)
            processingProgress = 0.7
            
        default:
            processingProgress = 0.7
        }
        
        processingProgress = 1.0
        
        return MediaAttachment(
            messageId: messageId,
            type: mediaType,
            fileName: fileName,
            fileSize: fileSize,
            mimeType: mimeType,
            localPath: localPath.path,
            thumbnailPath: thumbnailPath,
            metadata: metadata,
            processedAt: Date(),
            extractedText: extractedText
        )
    }
    
    private func getMimeType(for url: URL) -> String {
        if let uti = UTType(filenameExtension: url.pathExtension),
           let mimeType = uti.preferredMIMEType {
            return mimeType
        }
        return "application/octet-stream"
    }
    
    private func processImage(at url: URL) async throws -> (MediaMetadata, String?) {
        var metadata = MediaMetadata()
        var thumbnailPath: String?
        
        guard let image = NSImage(contentsOf: url) else {
            throw MediaError.invalidImage
        }
        
        metadata.width = Int(image.size.width)
        metadata.height = Int(image.size.height)
        
        // Generate thumbnail
        if let thumbnail = generateThumbnail(for: image, maxSize: CGSize(width: 200, height: 200)) {
            let thumbnailURL = documentsPath.appendingPathComponent("thumb_\(UUID().uuidString).jpg")
            if let tiffData = thumbnail.tiffRepresentation,
               let bitmapImage = NSBitmapImageRep(data: tiffData),
               let jpegData = bitmapImage.representation(using: .jpeg, properties: [:]) {
                try jpegData.write(to: thumbnailURL)
                thumbnailPath = thumbnailURL.path
            }
        }
        
        return (metadata, thumbnailPath)
    }
    
    private func processPDF(at url: URL) async throws -> (MediaMetadata, String?, String?) {
        var metadata = MediaMetadata()
        var extractedText = ""
        var thumbnailPath: String?
        
        guard let document = PDFDocument(url: url) else {
            throw MediaError.invalidPDF
        }
        
        metadata.pageCount = document.pageCount
        
        // Extract text from all pages
        for i in 0..<min(document.pageCount, 100) { // Limit to first 100 pages
            if let page = document.page(at: i),
               let pageText = page.string {
                extractedText += pageText + "\n\n"
            }
        }
        
        metadata.wordCount = extractedText.components(separatedBy: .whitespacesAndNewlines).count
        
        // Generate thumbnail from first page
        if let firstPage = document.page(at: 0) {
            let bounds = firstPage.bounds(for: .mediaBox)
            let image = NSImage(size: bounds.size)
            image.lockFocus()
            
            if let context = NSGraphicsContext.current?.cgContext {
                context.setFillColor(NSColor.white.cgColor)
                context.fill(bounds)
                firstPage.draw(with: .mediaBox, to: context)
            }
            
            image.unlockFocus()
            
            if let thumbnail = generateThumbnail(for: image, maxSize: CGSize(width: 200, height: 200)) {
                let thumbnailURL = documentsPath.appendingPathComponent("thumb_\(UUID().uuidString).jpg")
                if let tiffData = thumbnail.tiffRepresentation,
                   let bitmapImage = NSBitmapImageRep(data: tiffData),
                   let jpegData = bitmapImage.representation(using: .jpeg, properties: [:]) {
                    try jpegData.write(to: thumbnailURL)
                    thumbnailPath = thumbnailURL.path
                }
            }
        }
        
        return (metadata, extractedText.isEmpty ? nil : extractedText, thumbnailPath)
    }
    
    private func processDocument(at url: URL) async throws -> String? {
        // For now, try to read as plain text
        // In production, use NSAttributedString or third-party libraries for Word/RTF
        return try? String(contentsOf: url, encoding: .utf8)
    }
    
    private func processAudio(at url: URL) async throws -> (MediaMetadata, String?) {
        var metadata = MediaMetadata()
        
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        metadata.duration = CMTimeGetSeconds(duration)
        
        // For transcription, integrate with Speech framework or Whisper
        // This is a placeholder
        let transcription: String? = nil
        
        return (metadata, transcription)
    }
    
    private func processDataFile(at url: URL) async throws -> String? {
        // For CSV/Excel files, extract data
        // This is simplified - in production use proper CSV parsing
        guard let content = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        
        let lines = content.components(separatedBy: .newlines)
        let preview = lines.prefix(100).joined(separator: "\n")
        return preview
    }
    
    private func generateThumbnail(for image: NSImage, maxSize: CGSize) -> NSImage? {
        let aspectRatio = image.size.width / image.size.height
        var newSize = maxSize
        
        if aspectRatio > 1 {
            newSize.height = maxSize.width / aspectRatio
        } else {
            newSize.width = maxSize.height * aspectRatio
        }
        
        let thumbnail = NSImage(size: newSize)
        thumbnail.lockFocus()
        
        image.draw(in: NSRect(origin: .zero, size: newSize),
                  from: NSRect(origin: .zero, size: image.size),
                  operation: .copy,
                  fraction: 1.0)
        
        thumbnail.unlockFocus()
        return thumbnail
    }
}

enum MediaError: LocalizedError {
    case invalidImage
    case invalidPDF
    case invalidDocument
    case processingFailed
    case unsupportedFormat
    
    var errorDescription: String? {
        switch self {
        case .invalidImage:
            return "Could not process image file"
        case .invalidPDF:
            return "Could not process PDF file"
        case .invalidDocument:
            return "Could not process document file"
        case .processingFailed:
            return "Failed to process media file"
        case .unsupportedFormat:
            return "Unsupported file format"
        }
    }
}