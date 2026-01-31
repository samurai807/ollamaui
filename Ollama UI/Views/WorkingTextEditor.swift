//
//  WorkingTextEditor.swift
//  Ollama UI
//
//  A simple working text editor for debugging
//

import SwiftUI
import AppKit

struct WorkingTextEditor: NSViewRepresentable {
    @Binding var text: String
    let onSend: () -> Void
    let onImagePaste: ((NSImage) -> Void)?
    let isEnabled: Bool
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    func makeNSView(context: Context) -> NSScrollView {
        // Create a completely standard text view
        let scrollView = NSTextView.scrollableTextView()
        
        guard let textView = scrollView.documentView as? NSTextView else {
            return scrollView
        }
        
        // Configure the text view
        textView.delegate = context.coordinator
        textView.string = text
        textView.font = .systemFont(ofSize: 15)
        textView.isRichText = false
        textView.isEditable = true  // Always true for testing
        textView.isSelectable = true
        textView.allowsUndo = true
        
        // Make sure text is visible
        textView.textColor = .labelColor
        textView.backgroundColor = .textBackgroundColor
        textView.insertionPointColor = .labelColor
        textView.drawsBackground = true
        
        // Configure container
        textView.textContainer?.containerSize = CGSize(width: scrollView.frame.width, height: .greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        
        print("✅ WorkingTextEditor created")
        print("   isEditable: \(textView.isEditable)")
        print("   canBecomeKeyView: \(textView.canBecomeKeyView)")
        print("   acceptsFirstResponder: \(textView.acceptsFirstResponder)")
        
        // Try to make it first responder immediately
        DispatchQueue.main.async {
            if let window = textView.window {
                window.makeFirstResponder(textView)
                print("✅ Made first responder")
            } else {
                print("❌ No window yet")
                
                // Try again after a delay
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    if let window = textView.window {
                        window.makeFirstResponder(textView)
                        print("✅ Made first responder (delayed)")
                    }
                }
            }
        }
        
        return scrollView
    }
    
    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        
        if textView.string != text {
            textView.string = text
        }
    }
    
    class Coordinator: NSObject, NSTextViewDelegate {
        var parent: WorkingTextEditor
        
        init(_ parent: WorkingTextEditor) {
            self.parent = parent
        }
        
        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            print("✅ Text changed: \(textView.string)")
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
        
        func textDidBeginEditing(_ notification: Notification) {
            print("✅ Begin editing")
        }
        
        func textDidEndEditing(_ notification: Notification) {
            print("✅ End editing")
        }
    }
}