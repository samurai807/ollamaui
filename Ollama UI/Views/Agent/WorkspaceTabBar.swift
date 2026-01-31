//
//  WorkspaceTabBar.swift
//  Ollama UI
//
//  Tab bar for switching between Files, Browser, and Console views
//

import SwiftUI

enum WorkspaceTab: String, CaseIterable {
    case timeline = "Timeline"
    case files = "Files"
    case browser = "Browser"
    case console = "Console"

    var icon: String {
        switch self {
        case .timeline: return "clock.arrow.circlepath"
        case .files: return "doc.text"
        case .browser: return "globe"
        case .console: return "terminal"
        }
    }
}

struct WorkspaceTabBar: View {
    @Binding var selectedTab: WorkspaceTab

    var body: some View {
        HStack(spacing: 0) {
            ForEach(WorkspaceTab.allCases, id: \.self) { tab in
                TabButton(
                    tab: tab,
                    isSelected: selectedTab == tab,
                    action: { selectedTab = tab }
                )
            }
        }
        .background(Color(NSColor.controlBackgroundColor))
    }
}

private struct TabButton: View {
    let tab: WorkspaceTab
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: tab.icon)
                    .font(.system(size: 12))
                Text(tab.rawValue)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
            }
            .foregroundColor(isSelected ? .accentColor : .secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(
                isSelected
                    ? Color.accentColor.opacity(0.1)
                    : Color.clear
            )
            .overlay(
                Rectangle()
                    .fill(isSelected ? Color.accentColor : Color.clear)
                    .frame(height: 2),
                alignment: .bottom
            )
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    WorkspaceTabBar(selectedTab: .constant(.files))
        .frame(width: 400)
}
