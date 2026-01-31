//
//  FinalTextEditor.swift
//  Ollama UI
//
//  Final working text editor solution
//

import SwiftUI
import AppKit

struct FinalTextEditor: NSViewRepresentable {
    @Binding var text: String
    let onSend: () -> Void
    let onImagePaste: ((NSImage) -> Void)?
    let isEnabled: Bool
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    func makeNSView(context: Context) -> NSTextView {
        let textView = NSTextView()
        
        // Basic configuration
        textView.delegate = context.coordinator
        textView.string = text
        textView.font = .systemFont(ofSize: 15)
        textView.isRichText = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        
        // Appearance - Force text to be visible with explicit colors
        textView.textColor = NSColor.black  // Use explicit black for light mode
        textView.backgroundColor = NSColor.white  // Use explicit white background
        textView.insertionPointColor = NSColor.black
        textView.drawsBackground = true
        
        // Set typing attributes to ensure new text is visible
        textView.typingAttributes = [
            .foregroundColor: NSColor.black,
            .font: NSFont.systemFont(ofSize: 15)
        ]
        
        // For dark mode support
        if NSApp.effectiveAppearance.name == .darkAqua || NSApp.effectiveAppearance.name == .vibrantDark {
            textView.textColor = NSColor.white
            textView.backgroundColor = NSColor(white: 0.1, alpha: 1.0)
            textView.insertionPointColor = NSColor.white
            textView.typingAttributes = [
                .foregroundColor: NSColor.white,
                .font: NSFont.systemFont(ofSize: 15)
            ]
        }
        
        // Text container configuration
        textView.textContainer?.containerSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 5
        
        // Size configuration
        textView.minSize = CGSize(width: 0, height: 44)
        textView.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: 120)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        
        return textView
    }
    
    func updateNSView(_ textView: NSTextView, context: Context) {
        if textView.string != text {
            textView.string = text
            
            // Determine the text color based on appearance
            let textColor = (NSApp.effectiveAppearance.name == .darkAqua || NSApp.effectiveAppearance.name == .vibrantDark) ? NSColor.white : NSColor.black
            
            // Apply text color to the entire string
            if !text.isEmpty {
                let range = NSRange(location: 0, length: text.count)
                textView.textStorage?.addAttributes([
                    .foregroundColor: textColor,
                    .font: NSFont.systemFont(ofSize: 15)
                ], range: range)
            }
        }
        textView.isEditable = isEnabled
        
        // Ensure typing attributes are set with proper color
        let textColor = (NSApp.effectiveAppearance.name == .darkAqua || NSApp.effectiveAppearance.name == .vibrantDark) ? NSColor.white : NSColor.black
        textView.typingAttributes = [
            .foregroundColor: textColor,
            .font: NSFont.systemFont(ofSize: 15)
        ]
    }
    
    class Coordinator: NSObject, NSTextViewDelegate {
        var parent: FinalTextEditor
        
        init(_ parent: FinalTextEditor) {
            self.parent = parent
        }
        
        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            
            // Determine the text color based on appearance
            let textColor = (NSApp.effectiveAppearance.name == .darkAqua || NSApp.effectiveAppearance.name == .vibrantDark) ? NSColor.white : NSColor.black
            
            // Ensure text remains visible after changes
            if !textView.string.isEmpty {
                let range = NSRange(location: 0, length: textView.string.count)
                textView.textStorage?.addAttributes([
                    .foregroundColor: textColor,
                    .font: NSFont.systemFont(ofSize: 15)
                ], range: range)
            }
            
            // Reset typing attributes
            textView.typingAttributes = [
                .foregroundColor: textColor,
                .font: NSFont.systemFont(ofSize: 15)
            ]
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