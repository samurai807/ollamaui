//
//  ElementAnnotationRenderer.swift
//  Ollama UI
//
//  Renders numbered overlays on screenshots for clickable elements
//  Similar to browser-use style annotations
//

import Foundation
import AppKit

/// Renders numbered overlays on browser screenshots to highlight clickable elements
final class ElementAnnotationRenderer {

    // MARK: - Configuration

    private let boxColor: NSColor = .systemRed
    private let boxLineWidth: CGFloat = 2.0
    private let circleRadius: CGFloat = 12.0
    private let circleColor: NSColor = .systemRed
    private let textColor: NSColor = .white
    private let fontSize: CGFloat = 11.0

    // MARK: - Public Methods

    /// Render numbered boxes/circles on screenshot at element positions
    /// - Parameters:
    ///   - screenshot: Original screenshot data (PNG)
    ///   - elements: Array of elements with positions
    ///   - maxElements: Maximum elements to annotate (default 30)
    /// - Returns: Annotated screenshot as PNG data
    func annotate(screenshot: Data, elements: [BrowserSnapshot.Element], maxElements: Int = 30) -> Data? {
        guard let image = NSImage(data: screenshot) else { return nil }

        let size = image.size
        guard size.width > 0 && size.height > 0 else { return nil }

        // Create a new image to draw on
        let annotatedImage = NSImage(size: size)

        annotatedImage.lockFocus()

        // Draw original image
        image.draw(in: NSRect(origin: .zero, size: size))

        // Draw annotations for each element
        let elementsToAnnotate = Array(elements.prefix(maxElements))
        for element in elementsToAnnotate {
            drawElementAnnotation(element: element, imageHeight: size.height)
        }

        annotatedImage.unlockFocus()

        // Convert to PNG data
        guard let tiffData = annotatedImage.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            return nil
        }

        return pngData
    }

    /// Generate text list of elements for LLM context
    /// Format: "[1] MIT license (link) - top-left area"
    func formatElementList(_ elements: [BrowserSnapshot.Element], maxElements: Int = 30) -> String {
        let elementsToFormat = Array(elements.prefix(maxElements))

        if elementsToFormat.isEmpty {
            return "No clickable elements found on page."
        }

        var lines: [String] = []
        for element in elementsToFormat {
            let position = describePosition(x: element.x, y: element.y)
            let tagDescription = describeTag(element.tag)
            let label = element.label.isEmpty ? "(no label)" : element.label

            // Truncate long labels
            let truncatedLabel = label.count > 50 ? String(label.prefix(47)) + "..." : label

            lines.append("[\(element.index)] \(truncatedLabel) (\(tagDescription)) - \(position)")
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - Private Drawing Methods

    private func drawElementAnnotation(element: BrowserSnapshot.Element, imageHeight: CGFloat) {
        // Note: Browser coordinates have origin at top-left
        // NSImage drawing has origin at bottom-left, so we need to flip Y
        let flippedY = imageHeight - element.y - element.height

        let elementRect = NSRect(
            x: element.x,
            y: flippedY,
            width: element.width,
            height: element.height
        )

        // Draw box around element
        drawBox(rect: elementRect)

        // Draw numbered circle at top-left corner
        let circleCenter = NSPoint(
            x: element.x,
            y: flippedY + element.height  // Top-left after flip
        )
        drawNumberedCircle(at: circleCenter, number: element.index)
    }

    private func drawBox(rect: NSRect) {
        let path = NSBezierPath(rect: rect)
        path.lineWidth = boxLineWidth
        boxColor.setStroke()
        path.stroke()
    }

    private func drawNumberedCircle(at center: NSPoint, number: Int) {
        // Offset circle so it doesn't overlap the element too much
        let adjustedCenter = NSPoint(
            x: center.x - circleRadius / 2,
            y: center.y + circleRadius / 2
        )

        // Draw filled circle
        let circleRect = NSRect(
            x: adjustedCenter.x - circleRadius,
            y: adjustedCenter.y - circleRadius,
            width: circleRadius * 2,
            height: circleRadius * 2
        )
        let circlePath = NSBezierPath(ovalIn: circleRect)
        circleColor.setFill()
        circlePath.fill()

        // Draw white border
        NSColor.white.setStroke()
        circlePath.lineWidth = 1.0
        circlePath.stroke()

        // Draw number text centered in circle
        let text = "\(number)" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: fontSize),
            .foregroundColor: textColor
        ]
        let textSize = text.size(withAttributes: attributes)
        let textPoint = NSPoint(
            x: adjustedCenter.x - textSize.width / 2,
            y: adjustedCenter.y - textSize.height / 2
        )
        text.draw(at: textPoint, withAttributes: attributes)
    }

    // MARK: - Helper Methods

    private func describePosition(x: Double, y: Double) -> String {
        // Assume typical viewport dimensions
        let horizontalPosition: String
        if x < 400 {
            horizontalPosition = "left"
        } else if x > 800 {
            horizontalPosition = "right"
        } else {
            horizontalPosition = "center"
        }

        let verticalPosition: String
        if y < 200 {
            verticalPosition = "top"
        } else if y > 600 {
            verticalPosition = "bottom"
        } else {
            verticalPosition = "middle"
        }

        if verticalPosition == "middle" && horizontalPosition == "center" {
            return "center"
        }

        return "\(verticalPosition)-\(horizontalPosition)"
    }

    private func describeTag(_ tag: String) -> String {
        switch tag.lowercased() {
        case "a":
            return "link"
        case "button":
            return "button"
        case "input":
            return "input"
        case "textarea":
            return "text area"
        case "select":
            return "dropdown"
        case "img":
            return "image"
        case "div", "span":
            return "clickable"
        default:
            return tag
        }
    }
}
