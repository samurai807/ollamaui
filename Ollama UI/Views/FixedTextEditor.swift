//
//  FixedTextEditor.swift
//  Ollama UI
//
//  A properly working text editor
//

import SwiftUI
import AppKit

// Custom text view that ensures it can become first responder
class ClickableTextView: NSTextView {
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        self.window?.makeFirstResponder(self)
        print("🖱️ Mouse down - making first responder")
    }
    
    override var acceptsFirstResponder: Bool {
        print("📝 acceptsFirstResponder called - returning true")
        return true
    }
    
    override func becomeFirstResponder() -> Bool {
        print("✅ Becoming first responder")
        return super.becomeFirstResponder()
    }
}

struct FixedTextEditor: NSViewRepresentable {
    @Binding var text: String
    let onSend: () -> Void
    let onImagePaste: ((NSImage) -> Void)?
    let isEnabled: Bool
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    func makeNSView(context: Context) -> NSScrollView {
        // Create scroll view manually
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        
        // Create text view
        let textView = ClickableTextView()
        textView.delegate = context.coordinator
        textView.string = text
        textView.font = .systemFont(ofSize: 15)
        textView.isRichText = false
        textView.isEditable = true  // Force true for testing
        
        print("🔍 DEBUG: Creating text view")
        print("   isEditable: \(textView.isEditable)")
        print("   isSelectable: \(textView.isSelectable)")
        print("   isEnabled param: \(isEnabled)")
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        
        // Configure appearance
        textView.textColor = .labelColor
        textView.backgroundColor = .textBackgroundColor
        textView.insertionPointColor = .labelColor
        textView.drawsBackground = true
        
        // Configure text container
        textView.textContainer?.containerSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 5
        
        // Set size constraints
        textView.minSize = CGSize(width: 0, height: 0)
        textView.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        
        // Set the text view as document view
        scrollView.documentView = textView
        
        // Ensure first responder
        DispatchQueue.main.async {
            textView.window?.makeFirstResponder(textView)
        }
        
        return scrollView
    }
    
    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { 
            print("❌ No text view in updateNSView")
            return 
        }
        
        if textView.string != text {
            textView.string = text
        }
        
        // Force editable to true for testing
        textView.isEditable = true  // isEnabled
        print("🔍 UPDATE: isEditable set to \(textView.isEditable)")
    }
    
    class Coordinator: NSObject, NSTextViewDelegate {
        var parent: FixedTextEditor
        
        init(_ parent: FixedTextEditor) {
            self.parent = parent
        }
        
        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }
        
        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                if !NSEvent.modifierFlags.contains(.shift) {
                    parent.onSend()
                    return true
                }
            }
            return false
        }
    }
}

// Extension to handle paste
extension NSTextView {
    @objc func customPaste(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        
        // Check for images
        let imageTypes: [NSPasteboard.PasteboardType] = [.tiff, .png, .pdf]
        if let type = pasteboard.availableType(from: imageTypes),
           let data = pasteboard.data(forType: type),
           let image = NSImage(data: data) {
            // Handle image paste
            NotificationCenter.default.post(
                name: NSNotification.Name("ImagePasted"),
                object: image
            )
            return
        }
        
        // Default paste for text
        paste(sender)
    }
}