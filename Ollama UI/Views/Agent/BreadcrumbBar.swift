//
//  BreadcrumbBar.swift
//  Ollama UI
//
//  Navigation breadcrumb trail for file browser
//

import SwiftUI

struct BreadcrumbBar: View {
    let components: [(name: String, path: String)]
    var onNavigate: (String) -> Void

    var body: some View {
        let enumeratedComponents = Array(components.enumerated())
        let lastId = enumeratedComponents.last.map { breadcrumbId(for: $0.element.path, index: $0.offset) }

        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(enumeratedComponents, id: \.offset) { index, item in
                        if index > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(.secondary.opacity(0.6))
                        }

                        BreadcrumbItem(
                            name: item.name,
                            isLast: index == components.count - 1,
                            action: { onNavigate(item.path) }
                        )
                        .id(breadcrumbId(for: item.path, index: index))
                    }

                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .onAppear {
                scrollToCurrent(proxy: proxy, targetId: lastId)
            }
            .onChange(of: lastId) { _, newValue in
                scrollToCurrent(proxy: proxy, targetId: newValue)
            }
        }
        .frame(height: 28)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.5))
    }

    private func breadcrumbId(for path: String, index: Int) -> String {
        let base = path.isEmpty ? "workspace-root" : path
        return "\(base)-\(index)"
    }

    private func scrollToCurrent(proxy: ScrollViewProxy, targetId: String?) {
        guard let targetId = targetId else { return }
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo(targetId, anchor: .trailing)
            }
        }
    }
}

struct BreadcrumbItem: View {
    let name: String
    let isLast: Bool
    var action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if name.lowercased() == "workspace" {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 10))
                } else if name.lowercased() == "session" {
                    Image(systemName: "folder.fill.badge.gearshape")
                        .font(.system(size: 10))
                        .foregroundColor(.green)
                }
                Text(name)
                    .font(.system(size: 11, weight: isLast ? .medium : .regular))
            }
            .foregroundColor(isLast ? .primary : .accentColor)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(isHovered && !isLast ? Color.accentColor.opacity(0.1) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .disabled(isLast)
    }
}

// MARK: - Preview

#Preview("Breadcrumb") {
    VStack(spacing: 20) {
        BreadcrumbBar(
            components: [("workspace", "")],
            onNavigate: { print("Navigate to: \($0)") }
        )

        BreadcrumbBar(
            components: [
                ("workspace", ""),
                ("sessions", "sessions"),
                ("session_20250102", "sessions/session_20250102"),
                ("plan", "sessions/session_20250102/plan")
            ],
            onNavigate: { print("Navigate to: \($0)") }
        )
    }
    .frame(width: 400)
    .padding()
}
