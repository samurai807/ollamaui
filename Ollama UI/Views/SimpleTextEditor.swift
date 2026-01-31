//
//  SimpleTextEditor.swift
//  Ollama UI
//
//  Temporary test file for debugging text input issues
//

import SwiftUI
import AppKit

struct SimpleTextEditor: NSViewRepresentable {
    @Binding var text: String
    let onSend: () -> Void
    let isEnabled: Bool
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        guard let textView = scrollView.documentView as? NSTextView else {
            return scrollView
        }
        
        // Basic setup
        textView.delegate = context.coordinator
        textView.string = text
        textView.font = .systemFont(ofSize: 15)
        textView.isEditable = isEnabled
        textView.isSelectable = true
        
        // Ensure text is visible
        textView.textColor = .labelColor
        textView.backgroundColor = .textBackgroundColor
        textView.insertionPointColor = .labelColor
        
        print("✅ SimpleTextEditor created - isEditable: \(textView.isEditable)")
        
        return scrollView
    }
    
    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        
        if textView.string != text {
            textView.string = text
        }
        textView.isEditable = isEnabled
    }
    
    class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SimpleTextEditor
        
        init(_ parent: SimpleTextEditor) {
            self.parent = parent
        }
        
        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            print("✅ Text changed: \(textView.string)")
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