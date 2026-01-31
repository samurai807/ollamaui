//
//  CustomTextEditor.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 9/8/25.
//

import SwiftUI
import AppKit

// Custom text view that handles paste and ensures text visibility
class CustomNSTextView: NSTextView {
    var onImagePaste: ((NSImage) -> Void)?
    
    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        setupView()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupView()
    }
    
    private func setupView() {
        // Single source of truth for all appearance settings
        self.textColor = NSColor.textColor
        self.insertionPointColor = NSColor.textColor
        self.backgroundColor = NSColor.textBackgroundColor
        self.drawsBackground = true  // Enable background drawing for proper text rendering
        self.isRichText = false  // Use plain text mode for consistency
        self.isAutomaticQuoteSubstitutionEnabled = false
        self.allowsUndo = true
        
        // Debug logging
        print("🔧 CustomNSTextView setupView called")
        print("   isEditable: \(self.isEditable)")
        print("   isSelectable: \(self.isSelectable)")
    }
    
    override func keyDown(with event: NSEvent) {
        print("⌨️ KeyDown event: \(event.characters ?? "nil")")
        super.keyDown(with: event)
    }
    
    override func paste(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        
        // Check for images first
        let imageTypes: [NSPasteboard.PasteboardType] = [.tiff, .png, .pdf]
        if let type = pasteboard.availableType(from: imageTypes),
           let data = pasteboard.data(forType: type),
           let image = NSImage(data: data) {
            print("✅ Image pasted successfully")
            onImagePaste?(image)
            
            // Simple feedback text
            let feedbackText = "[Image attached]\n"
            self.insertText(feedbackText, replacementRange: self.selectedRange())
            return
        }
        
        // Log text paste for debugging
        if let string = pasteboard.string(forType: .string), !string.isEmpty {
            print("✅ Text pasted: \(string.prefix(50))...")
        }
        
        // Default paste behavior
        super.paste(sender)
    }
}

struct CustomTextEditor: NSViewRepresentable {
    @Binding var text: String
    let onSend: () -> Void
    let onImagePaste: ((NSImage) -> Void)?
    let font: NSFont = .systemFont(ofSize: 15)
    let isEnabled: Bool
    
    init(text: Binding<String>, onSend: @escaping () -> Void, onImagePaste: ((NSImage) -> Void)? = nil, isEnabled: Bool = true) {
        self._text = text
        self.onSend = onSend
        self.onImagePaste = onImagePaste
        self.isEnabled = isEnabled
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    func makeNSView(context: Context) -> NSScrollView {
        // Create a standard scrollable text view
        let scrollView = NSTextView.scrollableTextView()
        
        // Get the default text view and remove it
        guard let _ = scrollView.documentView as? NSTextView else {
            return scrollView
        }
        
        // Create our custom text view with its own container
        let textView = CustomNSTextView(frame: .zero, textContainer: nil)
        textView.onImagePaste = onImagePaste
        
        // Set minimum and maximum size
        textView.minSize = CGSize(width: 0, height: 0)
        textView.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        
        // Replace the document view
        scrollView.documentView = textView
        
        // Essential configuration only
        textView.delegate = context.coordinator
        textView.font = font
        textView.string = text
        textView.isEditable = isEnabled
        textView.isSelectable = true
        textView.isContinuousSpellCheckingEnabled = false
        textView.importsGraphics = false
        
        print("🔧 makeNSView - isEnabled: \(isEnabled), textView.isEditable: \(textView.isEditable)")
        
        // Configure scroll view
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        
        // Set background on scroll view for proper rendering
        scrollView.backgroundColor = NSColor.textBackgroundColor
        scrollView.drawsBackground = true
        
        // Focus management
        DispatchQueue.main.async {
            if isEnabled {
                print("🎯 Attempting to set first responder, window: \(textView.window != nil)")
                if let window = textView.window {
                    let success = window.makeFirstResponder(textView)
                    print("🎯 First responder set: \(success)")
                }
            }
        }
        
        return scrollView
    }
    
    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? CustomNSTextView else { return }
        
        // Update text only if different to avoid cursor issues
        if textView.string != text {
            textView.string = text
        }
        
        // Update properties that might change
        textView.isEditable = isEnabled
        textView.onImagePaste = onImagePaste
    }
    
    class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CustomTextEditor
        
        init(_ parent: CustomTextEditor) {
            self.parent = parent
        }
        
        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            print("📝 Text changed: \(textView.string)")
            parent.text = textView.string
        }
        
        func textShouldBeginEditing(_ textObject: NSText) -> Bool {
            let isEditable = (textObject as? NSTextView)?.isEditable ?? true
            print("📝 textShouldBeginEditing called, isEditable: \(isEditable)")
            return isEditable
        }
        
        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            // Handle Enter key
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                if NSEvent.modifierFlags.contains(.shift) {
                    // Shift+Enter: Insert new line
                    return false // Let the default behavior handle it
                } else {
                    // Enter only: Send message
                    parent.onSend()
                    return true
                }
            }
            
            return false
        }
    }
}