//
//  MarkdownView.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 12/27/24.
//

import SwiftUI
@preconcurrency import AppKit
import WebKit

/// Wrapper to safely pass `NSAttributedString` instances between concurrency domains.
struct SendableAttributedString: @unchecked Sendable {
    let value: NSAttributedString

    init(_ value: NSAttributedString) {
        self.value = value
    }
}

struct MarkdownView: View {
    let markdown: String
    var fontSize: CGFloat = 14  // Default font size, can be customized

    @State private var attributedString = NSAttributedString()
    @State private var calculatedHeight: CGFloat = 100
    @State private var renderTask: Task<Void, Never>?
    @State private var lastRenderedContent: String = ""
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        AttributedTextView(
            attributedString: $attributedString,
            calculatedHeight: $calculatedHeight
        )
        .frame(minHeight: max(calculatedHeight, 30), maxHeight: .infinity)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            renderMarkdownDebounced()
        }
        .onChange(of: markdown) { _, newValue in
            // Skip if content hasn't meaningfully changed
            guard newValue != lastRenderedContent else { return }
            renderMarkdownDebounced()
        }
        .onChange(of: colorScheme) { _, _ in
            renderMarkdownDebounced()
        }
        .onDisappear {
            renderTask?.cancel()
        }
    }

    /// Debounced markdown rendering to prevent excessive re-renders
    private func renderMarkdownDebounced() {
        // Cancel any pending render
        renderTask?.cancel()

        let markdownToRender = markdown
        let isDarkMode = colorScheme == .dark
        let baseFontSize = fontSize

        renderTask = Task {
            // Debounce: wait 50ms before rendering (balances responsiveness vs performance)
            try? await Task.sleep(nanoseconds: 50_000_000)

            guard !Task.isCancelled else { return }

            let rendered = await MarkdownRenderer.render(
                markdown: markdownToRender,
                isDarkMode: isDarkMode,
                maxWidth: 600,
                fontSize: baseFontSize
            )

            guard !Task.isCancelled else { return }

            await MainActor.run {
                attributedString = rendered.value
                lastRenderedContent = markdownToRender
            }
        }
    }
}

struct AttributedTextView: NSViewRepresentable {
    @Binding var attributedString: NSAttributedString
    @Binding var calculatedHeight: CGFloat
    
    func makeNSView(context: Context) -> NSTextView {
        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.backgroundColor = .clear
        textView.drawsBackground = false
        textView.textContainer?.containerSize = CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 5
        textView.isAutomaticLinkDetectionEnabled = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.lineBreakMode = .byWordWrapping
        return textView
    }
    
    func updateNSView(_ nsView: NSTextView, context: Context) {
        // Store current selection to restore after update
        let selectedRange = nsView.selectedRange()
        
        nsView.textStorage?.setAttributedString(attributedString)
        
        // Restore selection
        if selectedRange.location != NSNotFound && selectedRange.location <= attributedString.length {
            nsView.setSelectedRange(selectedRange)
        }
        
        // Calculate height with proper layout
        if let layoutManager = nsView.layoutManager,
           let textContainer = nsView.textContainer {
            
            // Ensure layout is complete
            layoutManager.ensureLayout(for: textContainer)
            
            // Get the actual used rectangle
            let usedRect = layoutManager.usedRect(for: textContainer)
            let padding: CGFloat = 20
            let newHeight = usedRect.height + padding
            
            // Update height if changed
            if abs(calculatedHeight - newHeight) > 1 {
                DispatchQueue.main.async {
                    self.calculatedHeight = newHeight
                }
            }
        }
    }
}

// Enhanced Markdown Renderer with syntax highlighting
actor MarkdownRenderer {
    // Thread-local font scale for current render pass
    private static var currentFontScale: CGFloat = 1.0

    /// Scale a base font size by the current scale factor
    private static func scaled(_ size: CGFloat) -> CGFloat {
        return size * currentFontScale
    }

    static func render(markdown: String, isDarkMode: Bool, maxWidth: CGFloat = 600, fontSize: CGFloat = 14) async -> SendableAttributedString {
        // Calculate scale factor based on desired fontSize vs default 14
        currentFontScale = fontSize / 14.0

        let mutableAttributedString = NSMutableAttributedString()

        // Process line by line for better handling of mixed content
        let lines = markdown.components(separatedBy: "\n")
        var i = 0

        while i < lines.count {
            let line = lines[i]

            // Code blocks
            if line.starts(with: "```") {
                var codeBlock = line + "\n"
                i += 1
                while i < lines.count && !lines[i].starts(with: "```") {
                    codeBlock += lines[i] + "\n"
                    i += 1
                }
                if i < lines.count {
                    codeBlock += lines[i]
                }
                appendCodeBlock(to: mutableAttributedString, block: codeBlock, isDarkMode: isDarkMode)
                mutableAttributedString.append(NSAttributedString(string: "\n"))
            }
            // Tables - detect by presence of pipes (|) and check if next line is separator
            else if line.contains("|") && isTableLine(line) {
                var tableBlock = ""

                // Collect all table lines
                while i < lines.count && lines[i].contains("|") {
                    tableBlock += lines[i] + "\n"
                    i += 1
                }
                i -= 1 // Adjust since we'll increment at the end of the loop

                // Only process as table if we have at least 2 lines (header + separator)
                let tableLines = tableBlock.components(separatedBy: "\n").filter { !$0.isEmpty }
                if tableLines.count >= 2 && isTableSeparator(tableLines[1]) {
                    appendTable(to: mutableAttributedString, block: tableBlock, isDarkMode: isDarkMode, maxWidth: maxWidth)
                } else {
                    // Not a table, process as regular paragraphs
                    for tableLine in tableLines {
                        appendParagraph(to: mutableAttributedString, block: tableLine, isDarkMode: isDarkMode)
                        mutableAttributedString.append(NSAttributedString(string: "\n"))
                    }
                }
            }
            // Headers
            else if line.starts(with: "#") {
                appendHeader(to: mutableAttributedString, block: line, isDarkMode: isDarkMode)
                mutableAttributedString.append(NSAttributedString(string: "\n"))
            }
            // Numbered lists
            else if let firstChar = line.first, firstChar.isNumber && line.dropFirst().starts(with: ". ") {
                appendNumberedListItem(to: mutableAttributedString, line: line, isDarkMode: isDarkMode)
            }
            // Unordered lists
            else if line.starts(with: "- ") || line.starts(with: "* ") || line.starts(with: "+ ") {
                appendListItem(to: mutableAttributedString, line: line, isDarkMode: isDarkMode)
            }
            // Blockquotes
            else if line.starts(with: ">") {
                appendBlockquote(to: mutableAttributedString, block: line, isDarkMode: isDarkMode)
                mutableAttributedString.append(NSAttributedString(string: "\n"))
            }
            // Empty lines
            else if line.isEmpty {
                mutableAttributedString.append(NSAttributedString(string: "\n"))
            }
            // Regular paragraph
            else {
                appendParagraph(to: mutableAttributedString, block: line, isDarkMode: isDarkMode)
                mutableAttributedString.append(NSAttributedString(string: "\n"))
            }

            i += 1
        }

        return SendableAttributedString(NSAttributedString(attributedString: mutableAttributedString))
    }
    
    private static func appendCodeBlock(to attributedString: NSMutableAttributedString, block: String, isDarkMode: Bool) {
        let lines = block.components(separatedBy: "\n")
        guard lines.count > 2 else { return }

        let language = lines[0].replacingOccurrences(of: "```", with: "").trimmingCharacters(in: .whitespaces)
        let code = lines[1..<lines.count-1].joined(separator: "\n")

        // Add language label if present
        if !language.isEmpty {
            let labelAttributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: scaled(11), weight: .medium),
                .foregroundColor: isDarkMode ? NSColor.systemGray : NSColor.systemGray,
                .backgroundColor: isDarkMode ? NSColor(white: 0.15, alpha: 1) : NSColor(white: 0.95, alpha: 1)
            ]
            attributedString.append(NSAttributedString(string: " \(language) ", attributes: labelAttributes))
            attributedString.append(NSAttributedString(string: "\n"))
        }

        // Apply syntax highlighting based on language
        let highlightedCode = highlightCode(code, language: language, isDarkMode: isDarkMode)

        // Code block styling
        let codeAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: scaled(12), weight: .regular),
            .foregroundColor: isDarkMode ? NSColor.white : NSColor.black,
            .backgroundColor: isDarkMode ? NSColor(white: 0.1, alpha: 1) : NSColor(white: 0.96, alpha: 1),
            .paragraphStyle: createCodeBlockParagraphStyle()
        ]
        
        let codeAttributedString = NSMutableAttributedString(string: code, attributes: codeAttributes)
        
        // Apply syntax highlighting
        for (range, attributes) in highlightedCode {
            codeAttributedString.addAttributes(attributes, range: range)
        }
        
        attributedString.append(codeAttributedString)
    }
    
    private static func highlightCode(_ code: String, language: String, isDarkMode: Bool) -> [(NSRange, [NSAttributedString.Key: Any])] {
        var highlights: [(NSRange, [NSAttributedString.Key: Any])] = []
        
        // Basic syntax highlighting for common languages
        switch language.lowercased() {
        case "swift", "javascript", "js", "typescript", "ts", "python", "py", "java", "c", "cpp", "c++":
            // Keywords
            let keywords = getKeywords(for: language)
            for keyword in keywords {
                let pattern = "\\b\(keyword)\\b"
                if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
                    let matches = regex.matches(in: code, options: [], range: NSRange(location: 0, length: code.count))
                    for match in matches {
                        let color = isDarkMode ? NSColor.systemPurple : NSColor.systemPurple
                        highlights.append((match.range, [.foregroundColor: color]))
                    }
                }
            }
            
            // Strings
            let stringPattern = "\"[^\"]*\"|'[^']*'"
            if let regex = try? NSRegularExpression(pattern: stringPattern, options: []) {
                let matches = regex.matches(in: code, options: [], range: NSRange(location: 0, length: code.count))
                for match in matches {
                    let color = isDarkMode ? NSColor.systemGreen : NSColor.systemGreen
                    highlights.append((match.range, [.foregroundColor: color]))
                }
            }
            
            // Comments
            let commentPattern = "//.*$|/\\*[\\s\\S]*?\\*/|#.*$"
            if let regex = try? NSRegularExpression(pattern: commentPattern, options: .anchorsMatchLines) {
                let matches = regex.matches(in: code, options: [], range: NSRange(location: 0, length: code.count))
                for match in matches {
                    let color = isDarkMode ? NSColor.systemGray : NSColor.systemGray
                    highlights.append((match.range, [.foregroundColor: color]))
                }
            }
            
        default:
            break
        }
        
        return highlights
    }
    
    private static func getKeywords(for language: String) -> [String] {
        switch language.lowercased() {
        case "swift":
            return ["func", "var", "let", "if", "else", "for", "while", "return", "class", "struct", "enum", "protocol", "extension", "import", "private", "public", "internal", "static", "override", "init", "self", "nil", "true", "false"]
        case "javascript", "js", "typescript", "ts":
            return ["function", "var", "let", "const", "if", "else", "for", "while", "return", "class", "extends", "import", "export", "default", "async", "await", "try", "catch", "throw", "new", "this", "null", "undefined", "true", "false"]
        case "python", "py":
            return ["def", "class", "if", "else", "elif", "for", "while", "return", "import", "from", "as", "try", "except", "finally", "with", "lambda", "pass", "break", "continue", "True", "False", "None"]
        default:
            return []
        }
    }
    
    private static func appendHeader(to attributedString: NSMutableAttributedString, block: String, isDarkMode: Bool) {
        let level = block.prefix(while: { $0 == "#" }).count
        let text = block.dropFirst(level).trimmingCharacters(in: .whitespaces)

        let baseFontSize: CGFloat
        let weight: NSFont.Weight
        switch level {
        case 1:
            baseFontSize = 28
            weight = .bold
        case 2:
            baseFontSize = 24
            weight = .semibold
        case 3:
            baseFontSize = 20
            weight = .medium
        case 4:
            baseFontSize = 18
            weight = .medium
        case 5:
            baseFontSize = 16
            weight = .regular
        default:
            baseFontSize = 14
            weight = .regular
        }

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: scaled(baseFontSize), weight: weight),
            .foregroundColor: isDarkMode ? NSColor.white : NSColor.black
        ]

        attributedString.append(NSAttributedString(string: text, attributes: attributes))
    }

    private static func appendListItem(to attributedString: NSMutableAttributedString, line: String, isDarkMode: Bool) {
        let text = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
        let processedText = processInlineFormatting(text, isDarkMode: isDarkMode)
        let bullet = NSAttributedString(string: "  • ", attributes: [
            .font: NSFont.systemFont(ofSize: scaled(14)),
            .foregroundColor: isDarkMode ? NSColor.white : NSColor.black
        ])
        attributedString.append(bullet)
        attributedString.append(processedText)
        attributedString.append(NSAttributedString(string: "\n"))
    }

    private static func appendList(to attributedString: NSMutableAttributedString, block: String, isDarkMode: Bool) {
        let lines = block.components(separatedBy: "\n")
        for line in lines {
            appendListItem(to: attributedString, line: line, isDarkMode: isDarkMode)
        }
    }

    private static func appendNumberedListItem(to attributedString: NSMutableAttributedString, line: String, isDarkMode: Bool) {
        // Extract the number and text
        guard let dotIndex = line.firstIndex(of: ".") else { return }
        let number = String(line[..<dotIndex])
        // Safe: check if there's content after the dot
        let afterDotIndex = line.index(after: dotIndex)
        let text = afterDotIndex < line.endIndex
            ? String(line[afterDotIndex...]).trimmingCharacters(in: .whitespaces)
            : ""

        let processedText = processInlineFormatting(text, isDarkMode: isDarkMode)
        let numberPrefix = NSAttributedString(string: "  \(number). ", attributes: [
            .font: NSFont.systemFont(ofSize: scaled(14), weight: .medium),
            .foregroundColor: isDarkMode ? NSColor.white : NSColor.black
        ])
        attributedString.append(numberPrefix)
        attributedString.append(processedText)
        attributedString.append(NSAttributedString(string: "\n"))
    }
    
    private static func appendNumberedList(to attributedString: NSMutableAttributedString, block: String, isDarkMode: Bool) {
        let lines = block.components(separatedBy: "\n")
        for line in lines {
            appendNumberedListItem(to: attributedString, line: line, isDarkMode: isDarkMode)
        }
    }
    
    private static func appendBlockquote(to attributedString: NSMutableAttributedString, block: String, isDarkMode: Bool) {
        let text = block.dropFirst().trimmingCharacters(in: .whitespaces)
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.firstLineHeadIndent = 20
        paragraphStyle.headIndent = 20

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: scaled(14)),
            .foregroundColor: isDarkMode ? NSColor.systemGray : NSColor.systemGray,
            .paragraphStyle: paragraphStyle
        ]

        attributedString.append(NSAttributedString(string: text, attributes: attributes))
    }
    
    private static func appendTable(to attributedString: NSMutableAttributedString, block: String, isDarkMode: Bool, maxWidth: CGFloat = 600) {
        let lines = block.components(separatedBy: "\n").filter { !$0.isEmpty }
        guard lines.count >= 2 else { return }
        
        // Parse table structure
        var tableData: [[String]] = []
        var separatorIndex = -1
        
        for (index, line) in lines.enumerated() {
            // Check if this is a separator line
            if isTableSeparator(line) {
                separatorIndex = index
                continue
            }
            
            // Parse cells from the line
            let cells = line.split(separator: "|").map { String($0).trimmingCharacters(in: .whitespaces) }
            if !cells.isEmpty {
                tableData.append(cells)
            }
        }
        
        guard !tableData.isEmpty else { return }
        
        // Calculate column widths
        var columnWidths: [Int] = []
        for row in tableData {
            for (index, cell) in row.enumerated() {
                if index >= columnWidths.count {
                    columnWidths.append(cell.count)
                } else {
                    columnWidths[index] = max(columnWidths[index], cell.count)
                }
            }
        }
        
        // Ensure minimum width for each column
        columnWidths = columnWidths.map { max($0, 3) }
        
        // Calculate total table width needed
        let totalWidth = columnWidths.reduce(0, +) + (columnWidths.count - 1) * 3 + 4
        
        // Determine if we need responsive layout
        let useResponsiveLayout = CGFloat(totalWidth * 8) > maxWidth // Approximate character width
        
        if useResponsiveLayout && maxWidth < 400 {
            // For very narrow screens, use a card-based layout
            appendResponsiveTableAsCards(to: attributedString, tableData: tableData, separatorIndex: separatorIndex, isDarkMode: isDarkMode)
        } else if useResponsiveLayout {
            // For medium screens, allow horizontal scrolling or wrap text
            appendCompactTable(to: attributedString, tableData: tableData, separatorIndex: separatorIndex, columnWidths: columnWidths, isDarkMode: isDarkMode, maxWidth: maxWidth)
        } else {
            // For wide screens, use the full table layout
            appendFullTable(to: attributedString, tableData: tableData, separatorIndex: separatorIndex, columnWidths: columnWidths, isDarkMode: isDarkMode)
        }
    }
    
    private static func appendFullTable(to attributedString: NSMutableAttributedString, tableData: [[String]], separatorIndex: Int, columnWidths: [Int], isDarkMode: Bool) {
        // Create paragraph style for table
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = 0
        paragraphStyle.paragraphSpacing = 0
        
        // Add top border
        let topBorder = "┌" + columnWidths.enumerated().map { index, width in
            String(repeating: "─", count: width + 2) + (index < columnWidths.count - 1 ? "┬" : "")
        }.joined() + "┐"
        
        let borderAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: scaled(12), weight: .regular),
            .foregroundColor: isDarkMode ? NSColor.systemGray : NSColor.systemGray,
            .paragraphStyle: paragraphStyle
        ]
        attributedString.append(NSAttributedString(string: topBorder + "\n", attributes: borderAttributes))
        
        // Render table rows
        for (rowIndex, row) in tableData.enumerated() {
            // Determine if this is a header row (first row or row before separator)
            let isHeader = (rowIndex == 0 && separatorIndex == 1) || (separatorIndex == -1 && rowIndex == 0)
            
            // Create a mutable attributed string for this row
            let rowLine = NSMutableAttributedString()
            
            // Add left border
            rowLine.append(NSAttributedString(string: "│ ", attributes: borderAttributes))
            
            for (colIndex, cell) in row.enumerated() {
                if colIndex < columnWidths.count {
                    // Process inline formatting for the cell content
                    let processedCell = processInlineFormatting(cell, isDarkMode: isDarkMode)
                    
                    // Apply header styling if needed
                    if isHeader {
                        let boldAttributes: [NSAttributedString.Key: Any] = [
                            .font: NSFont.monospacedSystemFont(ofSize: scaled(12), weight: .semibold)
                        ]
                        let mutableCell = NSMutableAttributedString(attributedString: processedCell)
                        mutableCell.addAttributes(boldAttributes, range: NSRange(location: 0, length: mutableCell.length))
                        rowLine.append(mutableCell)
                    } else {
                        rowLine.append(processedCell)
                    }
                    
                    // Add padding to align columns (based on plain text length)
                    let plainTextLength = cell.count
                    let paddingNeeded = columnWidths[colIndex] - plainTextLength
                    if paddingNeeded > 0 {
                        let paddingAttributes: [NSAttributedString.Key: Any] = [
                            .font: NSFont.monospacedSystemFont(ofSize: scaled(12), weight: isHeader ? .semibold : .regular),
                            .foregroundColor: isDarkMode ? NSColor.white : NSColor.black
                        ]
                        rowLine.append(NSAttributedString(string: String(repeating: " ", count: paddingNeeded), attributes: paddingAttributes))
                    }
                    
                    // Add cell separator
                    rowLine.append(NSAttributedString(string: " │ ", attributes: borderAttributes))
                }
            }
            
            // Handle missing columns
            for colIndex in row.count..<columnWidths.count {
                let emptyCell = String(repeating: " ", count: columnWidths[colIndex])
                let emptyAttributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedSystemFont(ofSize: scaled(12), weight: .regular),
                    .foregroundColor: isDarkMode ? NSColor.white : NSColor.black
                ]
                rowLine.append(NSAttributedString(string: emptyCell + " │ ", attributes: emptyAttributes))
            }
            
            // Add line break
            rowLine.append(NSAttributedString(string: "\n"))
            
            attributedString.append(rowLine)
            
            // Add separator after header row
            if isHeader && rowIndex == 0 {
                let separator = "├" + columnWidths.enumerated().map { index, width in
                    String(repeating: "─", count: width + 2) + (index < columnWidths.count - 1 ? "┼" : "")
                }.joined() + "┤"
                
                attributedString.append(NSAttributedString(string: separator + "\n", attributes: borderAttributes))
            }
        }
        
        // Add bottom border
        let bottomBorder = "└" + columnWidths.enumerated().map { index, width in
            String(repeating: "─", count: width + 2) + (index < columnWidths.count - 1 ? "┴" : "")
        }.joined() + "┘"
        
        attributedString.append(NSAttributedString(string: bottomBorder + "\n", attributes: borderAttributes))
    }
    
    private static func appendCompactTable(to attributedString: NSMutableAttributedString, tableData: [[String]], separatorIndex: Int, columnWidths: [Int], isDarkMode: Bool, maxWidth: CGFloat) {
        // For medium-width screens, wrap long content
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = 2
        paragraphStyle.paragraphSpacing = 4
        paragraphStyle.lineBreakMode = .byWordWrapping
        
        for (rowIndex, row) in tableData.enumerated() {
            let rowLine = NSMutableAttributedString()
            
            if rowIndex == 0 {
                // Render headers with inline formatting
                for (cellIndex, cell) in row.enumerated() {
                    if cellIndex > 0 {
                        rowLine.append(NSAttributedString(string: " | ", attributes: [
                            .font: NSFont.systemFont(ofSize: scaled(12), weight: .bold),
                            .foregroundColor: isDarkMode ? NSColor.systemGray : NSColor.systemGray
                        ]))
                    }
                    
                    // Process inline formatting and make it bold for headers
                    let processedCell = processInlineFormatting(cell, isDarkMode: isDarkMode)
                    let mutableCell = NSMutableAttributedString(attributedString: processedCell)
                    mutableCell.addAttributes([
                        .font: NSFont.systemFont(ofSize: scaled(12), weight: .bold)
                    ], range: NSRange(location: 0, length: mutableCell.length))
                    rowLine.append(mutableCell)
                }
                rowLine.append(NSAttributedString(string: "\n"))
                attributedString.append(rowLine)
                
                // Add separator line
                let separatorAttributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedSystemFont(ofSize: scaled(12), weight: .regular),
                    .foregroundColor: isDarkMode ? NSColor.systemGray : NSColor.systemGray
                ]
                attributedString.append(NSAttributedString(string: String(repeating: "─", count: min(Int(maxWidth/8), 60)) + "\n", attributes: separatorAttributes))
            } else {
                // Render data rows with inline formatting
                for (cellIndex, cell) in row.enumerated() {
                    if cellIndex > 0 {
                        rowLine.append(NSAttributedString(string: " | ", attributes: [
                            .font: NSFont.systemFont(ofSize: scaled(12)),
                            .foregroundColor: isDarkMode ? NSColor.systemGray : NSColor.systemGray
                        ]))
                    }
                    
                    // Process inline formatting for each cell
                    let processedCell = processInlineFormatting(cell, isDarkMode: isDarkMode)
                    rowLine.append(processedCell)
                }
                rowLine.append(NSAttributedString(string: "\n"))
                attributedString.append(rowLine)
            }
        }
        
        // Add bottom spacing
        attributedString.append(NSAttributedString(string: "\n"))
    }
    
    private static func appendResponsiveTableAsCards(to attributedString: NSMutableAttributedString, tableData: [[String]], separatorIndex: Int, isDarkMode: Bool) {
        // For very narrow screens, render as cards
        let headers = tableData.first ?? []
        
        let cardStyle = NSMutableParagraphStyle()
        cardStyle.lineSpacing = 4
        cardStyle.paragraphSpacing = 12
        
        for (rowIndex, row) in tableData.enumerated() {
            if rowIndex == 0 {
                continue // Skip header row in card view
            }
            
            // Card separator
            if rowIndex > 1 {
                let separatorAttributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: scaled(10)),
                    .foregroundColor: isDarkMode ? NSColor.systemGray : NSColor.systemGray
                ]
                attributedString.append(NSAttributedString(string: "───────────────\n", attributes: separatorAttributes))
            }
            
            // Render each cell as a key-value pair
            for (cellIndex, cell) in row.enumerated() {
                if cellIndex < headers.count && !headers[cellIndex].isEmpty {
                    // Header (key) - process inline formatting for header
                    let processedHeader = processInlineFormatting(headers[cellIndex], isDarkMode: isDarkMode)
                    let mutableHeader = NSMutableAttributedString(attributedString: processedHeader)
                    mutableHeader.addAttributes([
                        .font: NSFont.systemFont(ofSize: scaled(11), weight: .semibold),
                        .foregroundColor: isDarkMode ? NSColor.systemGray : NSColor.systemGray
                    ], range: NSRange(location: 0, length: mutableHeader.length))
                    attributedString.append(mutableHeader)
                    attributedString.append(NSAttributedString(string: ":\n", attributes: [
                        .font: NSFont.systemFont(ofSize: scaled(11), weight: .semibold),
                        .foregroundColor: isDarkMode ? NSColor.systemGray : NSColor.systemGray
                    ]))
                    
                    // Value - process inline formatting for cell content
                    let processedCell = processInlineFormatting(cell, isDarkMode: isDarkMode)
                    let mutableCell = NSMutableAttributedString(attributedString: processedCell)
                    mutableCell.addAttributes([
                        .paragraphStyle: cardStyle
                    ], range: NSRange(location: 0, length: mutableCell.length))
                    attributedString.append(mutableCell)
                    attributedString.append(NSAttributedString(string: "\n"))
                }
            }
        }
        
        attributedString.append(NSAttributedString(string: "\n"))
    }
    
    private static func appendParagraph(to attributedString: NSMutableAttributedString, block: String, isDarkMode: Bool) {
        let processedText = processInlineFormatting(block, isDarkMode: isDarkMode)
        attributedString.append(processedText)
    }
    
    private static func processInlineFormatting(_ text: String, isDarkMode: Bool) -> NSAttributedString {
        let mutableString = NSMutableAttributedString()
        
        // Base attributes
        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: scaled(14)),
            .foregroundColor: isDarkMode ? NSColor.white : NSColor.black
        ]
        
        var remainingText = text
        
        while !remainingText.isEmpty {
            var foundMatch = false
            
            // Check for bold text (** or __)
            if let range = remainingText.range(of: #"\*\*([^*]+)\*\*"#, options: .regularExpression) {
                // Add text before the match
                let beforeText = String(remainingText[..<range.lowerBound])
                if !beforeText.isEmpty {
                    mutableString.append(NSAttributedString(string: beforeText, attributes: baseAttributes))
                }
                
                // Extract and format the bold text
                let matchText = String(remainingText[range])
                let cleanText = matchText.replacingOccurrences(of: "**", with: "")
                let boldAttributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: scaled(14), weight: .bold),
                    .foregroundColor: isDarkMode ? NSColor.white : NSColor.black
                ]
                mutableString.append(NSAttributedString(string: cleanText, attributes: boldAttributes))
                
                // Continue with remaining text
                remainingText = String(remainingText[range.upperBound...])
                foundMatch = true
            }
            // Check for italic text (* or _)
            else if let range = remainingText.range(of: #"\*([^*]+)\*"#, options: .regularExpression) {
                // Add text before the match
                let beforeText = String(remainingText[..<range.lowerBound])
                if !beforeText.isEmpty {
                    mutableString.append(NSAttributedString(string: beforeText, attributes: baseAttributes))
                }
                
                // Extract and format the italic text
                let matchText = String(remainingText[range])
                let cleanText = matchText.replacingOccurrences(of: "*", with: "")
                let italicDescriptor = NSFont.systemFont(ofSize: scaled(14)).fontDescriptor.withSymbolicTraits(.italic)
                let italicFont = NSFont(descriptor: italicDescriptor, size: scaled(14)) ?? NSFont.systemFont(ofSize: scaled(14))
                let italicAttributes: [NSAttributedString.Key: Any] = [
                    .font: italicFont,
                    .foregroundColor: isDarkMode ? NSColor.white : NSColor.black
                ]
                mutableString.append(NSAttributedString(string: cleanText, attributes: italicAttributes))
                
                // Continue with remaining text
                remainingText = String(remainingText[range.upperBound...])
                foundMatch = true
            }
            // Check for inline code
            else if let range = remainingText.range(of: #"`([^`]+)`"#, options: .regularExpression) {
                // Add text before the match
                let beforeText = String(remainingText[..<range.lowerBound])
                if !beforeText.isEmpty {
                    mutableString.append(NSAttributedString(string: beforeText, attributes: baseAttributes))
                }
                
                // Extract and format the code text
                let matchText = String(remainingText[range])
                let cleanText = matchText.replacingOccurrences(of: "`", with: "")
                let codeAttributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedSystemFont(ofSize: scaled(13), weight: .regular),
                    .foregroundColor: isDarkMode ? NSColor.systemPink : NSColor.systemPink,
                    .backgroundColor: isDarkMode ? NSColor(white: 0.15, alpha: 1) : NSColor(white: 0.95, alpha: 1)
                ]
                mutableString.append(NSAttributedString(string: cleanText, attributes: codeAttributes))
                
                // Continue with remaining text
                remainingText = String(remainingText[range.upperBound...])
                foundMatch = true
            }
            
            // If no formatting found, add the rest as plain text
            if !foundMatch {
                mutableString.append(NSAttributedString(string: remainingText, attributes: baseAttributes))
                break
            }
        }
        
        return mutableString
    }
    
    private static func createCodeBlockParagraphStyle() -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.paragraphSpacing = 8
        style.firstLineHeadIndent = 10
        style.headIndent = 10
        style.tailIndent = -10
        return style
    }
    
    // Helper function to check if a line could be part of a table
    private static func isTableLine(_ line: String) -> Bool {
        // A table line should have at least one pipe and some content
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.contains("|") && !trimmed.isEmpty
    }
    
    // Helper function to check if a line is a table separator
    private static func isTableSeparator(_ line: String) -> Bool {
        // Table separator contains pipes and dashes/colons
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let components = trimmed.split(separator: "|").map { String($0).trimmingCharacters(in: .whitespaces) }
        
        // Check if all non-empty components are separator patterns
        return !components.isEmpty && components.allSatisfy { component in
            component.isEmpty || component.allSatisfy { char in
                char == "-" || char == ":" || char == " "
            }
        }
    }
}

// Code block copy button view
struct CodeBlockView: View {
    let code: String
    let language: String
    @State private var copied = false
    @Environment(\.colorScheme) var colorScheme
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                if !language.isEmpty {
                    Text(language)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.secondary.opacity(0.1))
                        .cornerRadius(4)
                }
                
                Spacer()
                
                Button(action: copyCode) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .padding(4)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(colorScheme == .dark ? Color(white: 0.15) : Color(white: 0.95))
            
            ScrollView {
                Text(code)
                    .font(.custom("SF Mono", size: 12))
                    .textSelection(.enabled)
                    .padding(12)
            }
            .background(colorScheme == .dark ? Color(white: 0.1) : Color(white: 0.96))
        }
        .cornerRadius(8)
    }
    
    private func copyCode() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            copied = false
        }
    }
}
