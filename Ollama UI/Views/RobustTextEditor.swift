//
//  RobustTextEditor.swift
//  Ollama UI
//
//  A robust text editor with image paste support
//

import SwiftUI
import AppKit

struct RobustTextEditor: NSViewRepresentable {
    @Binding var text: String
    let onSend: () -> Void
    let onImagePaste: ((NSImage) -> Void)?
    let isEnabled: Bool
    let autoFocus: Bool
    let minHeight: CGFloat
    let maxHeight: CGFloat
    let onHeightChange: ((CGFloat) -> Void)?

    init(
        text: Binding<String>,
        onSend: @escaping () -> Void,
        onImagePaste: ((NSImage) -> Void)? = nil,
        isEnabled: Bool,
        autoFocus: Bool = false,
        minHeight: CGFloat = 48,
        maxHeight: CGFloat = 160,
        onHeightChange: ((CGFloat) -> Void)? = nil
    ) {
        self._text = text
        self.onSend = onSend
        self.onImagePaste = onImagePaste
        self.isEnabled = isEnabled
        self.autoFocus = autoFocus
        self.minHeight = minHeight
        self.maxHeight = maxHeight
        self.onHeightChange = onHeightChange
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        // Create scroll view with custom text view
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        // Create custom text view that handles image paste
        let textView = PastableTextView()
        textView.onImagePaste = { image in
            context.coordinator.parent.onImagePaste?(image)
        }

        // Configure text view
        textView.delegate = context.coordinator
        textView.string = text
        textView.font = .systemFont(ofSize: 15)
        textView.isRichText = false
        textView.isEditable = isEnabled
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.usesFindBar = false

        // Text container setup
        let textContainer = NSTextContainer()
        textContainer.widthTracksTextView = true
        textContainer.lineFragmentPadding = 8

        let layoutManager = NSLayoutManager()
        layoutManager.addTextContainer(textContainer)

        let textStorage = NSTextStorage()
        textStorage.addLayoutManager(layoutManager)

        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 8
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 8, height: 10)

        // Set up scroll view
        scrollView.documentView = textView
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)

        // Automatically focus the text view when requested so the user can type immediately.
        if autoFocus {
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
            }
        }

        // Store reference
        context.coordinator.textView = textView

        // Apply colors
        applyColors(to: textView)

        // Report initial height so SwiftUI can size the editor appropriately.
        context.coordinator.updateHeight(for: textView)

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }

        // Only update text if it changed externally (not from typing)
        if textView.string != text {
            let selectedRange = textView.selectedRange()
            textView.string = text

            // Restore cursor position if valid
            let newLength = (text as NSString).length
            if selectedRange.location <= newLength {
                textView.setSelectedRange(NSRange(location: min(selectedRange.location, newLength), length: 0))
            }

            // Apply colors to new text
            applyColors(to: textView)
        }

        textView.isEditable = isEnabled
        context.coordinator.updateHeight(for: textView)
    }

    private func applyColors(to textView: NSTextView) {
        // Determine appearance from the text view's window
        let isDark: Bool
        if let window = textView.window {
            isDark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        } else {
            isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }

        let textColor: NSColor = isDark ? .white : .black
        let bgColor: NSColor = isDark ? NSColor(white: 0.2, alpha: 1.0) : .white

        textView.textColor = textColor
        textView.backgroundColor = bgColor
        textView.insertionPointColor = textColor
        textView.drawsBackground = true

        textView.typingAttributes = [
            .foregroundColor: textColor,
            .font: NSFont.systemFont(ofSize: 15)
        ]

        let length = (textView.string as NSString).length
        if length > 0 {
            textView.textStorage?.addAttributes([
                .foregroundColor: textColor,
                .font: NSFont.systemFont(ofSize: 15)
            ], range: NSRange(location: 0, length: length))
        }

        if let scrollView = textView.enclosingScrollView {
            scrollView.backgroundColor = bgColor
            scrollView.drawsBackground = true
        }
    }

    class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RobustTextEditor
        weak var textView: NSTextView?
        private var currentHeight: CGFloat = 0

        init(_ parent: RobustTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }

            parent.text = textView.string

            let isDark: Bool
            if let window = textView.window {
                isDark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            } else {
                isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            }
            let textColor: NSColor = isDark ? .white : .black

            textView.typingAttributes = [
                .foregroundColor: textColor,
                .font: NSFont.systemFont(ofSize: 15)
            ]

            let length = (textView.string as NSString).length
            if length > 0 {
                textView.textStorage?.addAttributes([
                    .foregroundColor: textColor,
                    .font: NSFont.systemFont(ofSize: 15)
                ], range: NSRange(location: 0, length: length))
            }
            updateHeight(for: textView)
        }

        func updateHeight(for textView: NSTextView) {
            guard parent.onHeightChange != nil,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer else {
                return
            }

            layoutManager.ensureLayout(for: textContainer)
            let usedRect = layoutManager.usedRect(for: textContainer)
            let verticalInset = textView.textContainerInset.height
            let rawHeight = usedRect.height + (verticalInset * 2)
            let clampedHeight = min(parent.maxHeight, max(parent.minHeight, rawHeight))

            if abs(clampedHeight - currentHeight) > 0.5 {
                currentHeight = clampedHeight
                DispatchQueue.main.async {
                    self.parent.onHeightChange?(clampedHeight)
                }
            }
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

// Custom NSTextView that handles image paste
class PastableTextView: NSTextView {
    var onImagePaste: ((NSImage) -> Void)?

    override func paste(_ sender: Any?) {
        print("🔴 PastableTextView.paste called")
        let pasteboard = NSPasteboard.general

        // Debug: print pasteboard types
        print("🔴 Pasteboard types: \(pasteboard.types ?? [])")

        // Check for images first
        if let image = getImageFromPasteboard(pasteboard) {
            print("🔴 Image found in pasteboard, calling onImagePaste")
            onImagePaste?(image)
            return
        }

        print("🔴 No image found, falling back to default paste")
        // Fall back to default paste behavior for text
        super.paste(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        print("🔴 PastableTextView.performDragOperation called")
        let pasteboard = sender.draggingPasteboard

        // Check for images in drag
        if let image = getImageFromPasteboard(pasteboard) {
            print("🔴 Image found in drag, calling onImagePaste")
            onImagePaste?(image)
            return true
        }

        return super.performDragOperation(sender)
    }

    private func getImageFromPasteboard(_ pasteboard: NSPasteboard) -> NSImage? {
        // Try to get image directly
        if let image = NSImage(pasteboard: pasteboard) {
            print("🔴 Got image directly from pasteboard")
            return image
        }

        // Try to get image from file URL
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            print("🔴 Found URLs in pasteboard: \(urls)")
            for url in urls {
                if let image = NSImage(contentsOf: url) {
                    print("🔴 Loaded image from URL: \(url)")
                    return image
                }
            }
        }

        // Try PNG data
        if let data = pasteboard.data(forType: .png), let image = NSImage(data: data) {
            print("🔴 Got PNG image from pasteboard")
            return image
        }

        // Try TIFF data
        if let data = pasteboard.data(forType: .tiff), let image = NSImage(data: data) {
            print("🔴 Got TIFF image from pasteboard")
            return image
        }

        print("🔴 No image found in pasteboard")
        return nil
    }
}
