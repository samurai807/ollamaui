//
//  ManusUIComponents.swift
//  Ollama UI
//
//  Shared Manus-style UI building blocks used across chat views.
//

import SwiftUI
#if os(macOS)
import AppKit
#endif

struct ManusCapsuleLabel: View {
    let text: String
    let icon: String
    let tint: Color
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(accessibleTextColor)
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(accessibleTextColor)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(tint.opacity(0.18))
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(tint.opacity(colorScheme == .dark ? 0.5 : 0.3), lineWidth: 0.6)
        )
    }

    private var accessibleTextColor: Color {
        #if os(macOS)
        if let components = tint.srgbComponents {
            let luminance = 0.299 * components.red + 0.587 * components.green + 0.114 * components.blue
            return luminance > 0.65 ? .black : .white
        }
        #endif
        return colorScheme == .dark ? .white : .black
    }
}

struct ManusThinkingDisclosure: View {
    let text: String
    @Binding var isExpanded: Bool
    @Environment(\.colorScheme) private var colorScheme

    private var backgroundColor: Color {
        colorScheme == .dark
            ? Color(red: 0.19, green: 0.20, blue: 0.24)
            : Color(red: 0.93, green: 0.94, blue: 0.97)
    }

    private var borderColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.05)
            : Color.black.opacity(0.08)
    }

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 10) {
                if parsedSteps.isEmpty {
                    MarkdownView(markdown: text)
                } else {
                    ForEach(parsedSteps) { step in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .top, spacing: 8) {
                                Circle()
                                    .fill(Color.accentColor.opacity(0.2))
                                    .frame(width: 18, height: 18)
                                    .overlay(
                                        Text("\(step.index)")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundColor(.accentColor)
                                    )

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(step.title)
                                        .font(.system(size: 12, weight: .semibold))
                                    if let detail = step.detail {
                                        Text(detail)
                                            .font(.system(size: 12))
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "brain.head.profile")
                    .font(.system(size: 12, weight: .semibold))
                Text("Thinking Process")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
            }
            .foregroundColor(.primary)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(backgroundColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(borderColor, lineWidth: 0.8)
        )
    }

    private var parsedSteps: [ThinkingStep] {
        var steps: [ThinkingStep] = []
        let lines = text.components(separatedBy: .newlines)
        var currentTitle: String?
        var currentDetail: String?
        var stepIndex = 1

        func commitStep() {
            guard let title = currentTitle else { return }
            steps.append(ThinkingStep(index: stepIndex, title: title, detail: currentDetail))
            stepIndex += 1
            currentTitle = nil
            currentDetail = nil
        }

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }

            if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                commitStep()
                currentTitle = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            } else if let numberRange = line.range(of: #"^\d+\."#, options: .regularExpression) {
                commitStep()
                currentTitle = line[numberRange.upperBound...].trimmingCharacters(in: .whitespaces)
            } else {
                if currentTitle == nil {
                    currentTitle = line
                } else {
                    let appended = currentDetail.map { $0 + " " + line } ?? line
                    currentDetail = appended
                }
            }
        }

        commitStep()
        return steps
    }

    private struct ThinkingStep: Identifiable {
        let id = UUID()
        let index: Int
        let title: String
        let detail: String?
    }
}

struct ManusCardStyle: ViewModifier {
    enum Variant {
        case assistant
        case user
        case neutral
    }

    let variant: Variant
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background(cardGradient)
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(borderColor, lineWidth: 0.8)
            )
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: shadowColor, radius: colorScheme == .dark ? 18 : 8, x: 0, y: 12)
    }

    private var cardGradient: LinearGradient {
        LinearGradient(
            colors: gradientColors,
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var gradientColors: [Color] {
        switch (variant, colorScheme) {
        case (.assistant, .dark):
            return [
                Color(red: 0.15, green: 0.14, blue: 0.19),
                Color(red: 0.09, green: 0.09, blue: 0.12)
            ]
        case (.assistant, _):
            return [
                Color(red: 0.97, green: 0.97, blue: 1.0),
                Color(red: 0.94, green: 0.96, blue: 1.0)
            ]
        case (.user, .dark):
            return [
                Color(red: 0.11, green: 0.13, blue: 0.18),
                Color(red: 0.07, green: 0.08, blue: 0.12)
            ]
        case (.user, _):
            return [
                Color(red: 0.96, green: 0.98, blue: 1.0),
                Color.white
            ]
        case (.neutral, .dark):
            return [
                Color(red: 0.12, green: 0.12, blue: 0.15),
                Color(red: 0.07, green: 0.07, blue: 0.09)
            ]
        case (.neutral, _):
            return [
                Color(red: 0.97, green: 0.98, blue: 0.99),
                Color.white
            ]
        }
    }

    private var borderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.08)
    }

    private var shadowColor: Color {
        colorScheme == .dark ? Color.black.opacity(0.45) : Color.black.opacity(0.1)
    }
}

extension View {
    func manusCardStyle(_ variant: ManusCardStyle.Variant) -> some View {
        modifier(ManusCardStyle(variant: variant))
    }
}

#if os(macOS)
private extension Color {
    var srgbComponents: (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat)? {
        guard let nsColor = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        return (nsColor.redComponent, nsColor.greenComponent, nsColor.blueComponent, nsColor.alphaComponent)
    }
}
#endif
