//
//  MediaAttachmentView.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 12/27/24.
//

import SwiftUI
import PDFKit
import QuickLookUI

// Main media attachment view
struct MediaAttachmentView: View {
    let attachment: MediaAttachment
    @State private var isExpanded = false
    @State private var showingQuickLook = false
    @State private var showingTextExtraction = false
    @Environment(\.colorScheme) var colorScheme
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Attachment card
            HStack(spacing: 12) {
                // Thumbnail or icon
                Group {
                    if let thumbnailPath = attachment.thumbnailPath,
                       let image = NSImage(contentsOfFile: thumbnailPath) {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    } else {
                        Image(systemName: attachment.type.icon)
                            .font(.system(size: 24))
                            .foregroundColor(attachment.type.color)
                            .frame(width: 48, height: 48)
                            .background(attachment.type.color.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
                
                VStack(alignment: .leading, spacing: 4) {
                    Text(attachment.fileName)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    
                    HStack(spacing: 8) {
                        Text(formatFileSize(attachment.fileSize))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        
                        if let pageCount = attachment.metadata.pageCount {
                            Text("\(pageCount) pages")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        
                        if let duration = attachment.metadata.duration {
                            Text(formatDuration(duration))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }
                }
                
                Spacer()
                
                // Action buttons
                HStack(spacing: 8) {
                    if attachment.extractedText != nil {
                        Button(action: { showingTextExtraction.toggle() }) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 14))
                        }
                        .buttonStyle(.plain)
                        .help("View extracted text")
                    }
                    
                    Button(action: { showingQuickLook = true }) {
                        Image(systemName: "eye")
                            .font(.system(size: 14))
                    }
                    .buttonStyle(.plain)
                    .help("Quick Look")
                    
                    Button(action: { isExpanded.toggle() }) {
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
            .background(colorScheme == .dark ? Color(white: 0.15) : Color(white: 0.95))
            .cornerRadius(8)
            
            // Expanded content
            if isExpanded {
                expandedContent
                    .padding(.leading, 60)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .sheet(isPresented: $showingQuickLook) {
            if let url = URL(string: "file://\(attachment.localPath)") {
                QuickLookView(url: url)
                    .frame(minWidth: 600, minHeight: 400)
            }
        }
        .sheet(isPresented: $showingTextExtraction) {
            TextExtractionView(attachment: attachment)
        }
        .animation(.easeInOut(duration: 0.2), value: isExpanded)
    }
    
    @ViewBuilder
    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Preview based on type
            switch attachment.type {
            case .image:
                if let image = NSImage(contentsOfFile: attachment.localPath) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxHeight: 300)
                        .cornerRadius(8)
                }
                
            case .pdf:
                PDFPreviewView(path: attachment.localPath)
                    .frame(height: 300)
                    .cornerRadius(8)
                
            case .code:
                if let text = attachment.extractedText {
                    ScrollView {
                        Text(text)
                            .font(.custom("SF Mono", size: 11))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 200)
                    .padding(8)
                    .background(colorScheme == .dark ? Color(white: 0.1) : Color(white: 0.96))
                    .cornerRadius(8)
                }
                
            case .data:
                if let text = attachment.extractedText {
                    DataPreviewView(csvText: text)
                        .frame(height: 200)
                }
                
            default:
                EmptyView()
            }
            
            // Metadata
            if hasMetadata {
                MetadataView(metadata: attachment.metadata)
                    .padding(8)
                    .background(Color.gray.opacity(0.1))
                    .cornerRadius(6)
            }
        }
    }
    
    private var hasMetadata: Bool {
        attachment.metadata.width != nil ||
        attachment.metadata.height != nil ||
        attachment.metadata.duration != nil ||
        attachment.metadata.pageCount != nil
    }
    
    private func formatFileSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
    
    private func formatDuration(_ seconds: Double) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .abbreviated
        return formatter.string(from: seconds) ?? ""
    }
}

// PDF preview component
struct PDFPreviewView: View {
    let path: String
    @State private var currentPage = 0
    
    var body: some View {
        if let url = URL(string: "file://\(path)"),
           let document = PDFDocument(url: url) {
            VStack(spacing: 0) {
                PDFKitView(document: document, currentPage: $currentPage)
                
                HStack {
                    Button(action: { 
                        if currentPage > 0 { currentPage -= 1 }
                    }) {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(currentPage == 0)
                    
                    Text("Page \(currentPage + 1) of \(document.pageCount)")
                        .font(.caption)
                    
                    Button(action: {
                        if currentPage < document.pageCount - 1 { currentPage += 1 }
                    }) {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(currentPage >= document.pageCount - 1)
                }
                .padding(8)
            }
        } else {
            Text("Unable to load PDF")
                .foregroundColor(.secondary)
        }
    }
}

// PDFKit wrapper
struct PDFKitView: NSViewRepresentable {
    let document: PDFDocument
    @Binding var currentPage: Int
    
    func makeNSView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.document = document
        pdfView.autoScales = true
        pdfView.displayMode = .singlePage
        return pdfView
    }
    
    func updateNSView(_ pdfView: PDFView, context: Context) {
        if let page = document.page(at: currentPage) {
            pdfView.go(to: page)
        }
    }
}

// Data preview for CSV/spreadsheets
struct DataPreviewView: View {
    let csvText: String
    
    var rows: [[String]] {
        csvText.components(separatedBy: .newlines)
            .prefix(20)
            .map { $0.components(separatedBy: ",") }
    }
    
    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    HStack(spacing: 0) {
                        ForEach(Array(row.enumerated()), id: \.offset) { colIndex, cell in
                            Text(cell)
                                .font(.system(size: 11))
                                .lineLimit(1)
                                .frame(width: 100, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    index == 0 ? Color.gray.opacity(0.2) : Color.clear
                                )
                                .overlay(
                                    Rectangle()
                                        .stroke(Color.gray.opacity(0.3), lineWidth: 0.5)
                                )
                        }
                    }
                }
            }
        }
    }
}

// Metadata display
struct MetadataView: View {
    let metadata: MediaMetadata
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let width = metadata.width, let height = metadata.height {
                Label("\(width) × \(height) pixels", systemImage: "aspectratio")
                    .font(.caption)
            }
            
            if let wordCount = metadata.wordCount {
                Label("\(wordCount) words", systemImage: "text.word.spacing")
                    .font(.caption)
            }
            
            if let author = metadata.author {
                Label("Author: \(author)", systemImage: "person")
                    .font(.caption)
            }
            
            if !metadata.tags.isEmpty {
                Label("Tags: \(metadata.tags.joined(separator: ", "))", systemImage: "tag")
                    .font(.caption)
            }
        }
    }
}

// Text extraction view
struct TextExtractionView: View {
    let attachment: MediaAttachment
    @Environment(\.dismiss) private var dismiss
    @State private var copiedToClipboard = false
    
    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Extracted Text - \(attachment.fileName)")
                    .font(.headline)
                
                Spacer()
                
                Button(action: copyToClipboard) {
                    Image(systemName: copiedToClipboard ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.bordered)
                
                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
            
            Divider()
            
            // Text content
            ScrollView {
                Text(attachment.extractedText ?? "No text extracted")
                    .font(.system(size: 13))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
        }
        .frame(width: 600, height: 500)
    }
    
    private func copyToClipboard() {
        if let text = attachment.extractedText {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copiedToClipboard = true
            
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                copiedToClipboard = false
            }
        }
    }
}

// Quick Look wrapper
struct QuickLookView: NSViewRepresentable {
    let url: URL
    
    func makeNSView(context: Context) -> QLPreviewView {
        let preview = QLPreviewView()
        preview.previewItem = url as QLPreviewItem
        return preview
    }
    
    func updateNSView(_ nsView: QLPreviewView, context: Context) {
        nsView.previewItem = url as QLPreviewItem
    }
}

// Drag and drop support
struct MediaDropDelegate: DropDelegate {
    @Binding var attachments: [MediaAttachment]
    let messageId: UUID
    let processor: MediaProcessor
    
    func performDrop(info: DropInfo) -> Bool {
        guard let itemProvider = info.itemProviders(for: [.fileURL]).first else {
            return false
        }
        
        itemProvider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
            guard let data = item as? Data,
                  let url = URL(dataRepresentation: data, relativeTo: nil) else {
                return
            }
            
            Task {
                do {
                    let attachment = try await processor.processFile(at: url, for: messageId)
                    await MainActor.run {
                        attachments.append(attachment)
                    }
                } catch {
                    print("Failed to process file: \(error)")
                }
            }
        }
        
        return true
    }
    
    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.fileURL])
    }
}

// Attachment gallery view
struct AttachmentGalleryView: View {
    let attachments: [MediaAttachment]
    @State private var selectedAttachment: MediaAttachment?
    
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(attachments) { attachment in
                    AttachmentThumbnail(attachment: attachment)
                        .onTapGesture {
                            selectedAttachment = attachment
                        }
                }
            }
            .padding(.horizontal)
        }
        .sheet(item: $selectedAttachment) { attachment in
            MediaDetailView(attachment: attachment)
        }
    }
}

// Attachment thumbnail
struct AttachmentThumbnail: View {
    let attachment: MediaAttachment
    
    var body: some View {
        VStack(spacing: 4) {
            if let thumbnailPath = attachment.thumbnailPath,
               let image = NSImage(contentsOfFile: thumbnailPath) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 60, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                Image(systemName: attachment.type.icon)
                    .font(.system(size: 24))
                    .foregroundColor(attachment.type.color)
                    .frame(width: 60, height: 60)
                    .background(attachment.type.color.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            
            Text(attachment.fileName)
                .font(.caption2)
                .lineLimit(1)
                .frame(width: 60)
        }
    }
}

// Media detail view
struct MediaDetailView: View {
    let attachment: MediaAttachment
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        VStack {
            HStack {
                Text(attachment.fileName)
                    .font(.title2)
                    .bold()
                
                Spacer()
                
                Button("Done") {
                    dismiss()
                }
            }
            .padding()
            
            Divider()
            
            MediaAttachmentView(attachment: attachment)
                .padding()
            
            Spacer()
        }
        .frame(minWidth: 600, minHeight: 400)
    }
}