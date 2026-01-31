//
//  BrowserTabBar.swift
//  Ollama UI
//
//  Horizontal tab bar for multi-tab browser with drag-to-reorder
//

import SwiftUI

/// Chrome-style horizontal tab bar
struct BrowserTabBar: View {
    @ObservedObject var tabManager: BrowserTabManager
    @State private var hoveredTabId: UUID?
    @State private var draggedTab: BrowserTab?

    var body: some View {
        HStack(spacing: 0) {
            // Tab strip with scroll for overflow
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 1) {
                    ForEach(tabManager.tabs) { tab in
                        BrowserTabItem(
                            tab: tab,
                            isActive: tab.id == tabManager.activeTabId,
                            isHovered: tab.id == hoveredTabId,
                            onSelect: { tabManager.switchToTab(id: tab.id) },
                            onClose: { tabManager.closeTab(id: tab.id) }
                        )
                        .onHover { isHovered in
                            hoveredTabId = isHovered ? tab.id : nil
                        }
                        .onDrag {
                            draggedTab = tab
                            return NSItemProvider(object: tab.id.uuidString as NSString)
                        }
                        .onDrop(of: [.text], delegate: TabDropDelegate(
                            tab: tab,
                            tabManager: tabManager,
                            draggedTab: $draggedTab
                        ))
                    }
                }
                .padding(.horizontal, 4)
            }

            // New tab button
            Button(action: { tabManager.createTab() }) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("New Tab (Cmd+T)")
            .padding(.trailing, 8)
        }
        .frame(height: 36)
        .background(Color(NSColor.windowBackgroundColor))
    }
}

/// Individual tab item in the tab bar
struct BrowserTabItem: View {
    let tab: BrowserTab
    let isActive: Bool
    let isHovered: Bool
    let onSelect: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            // Favicon or loading indicator
            Group {
                if tab.isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.6)
                } else if let favicon = tab.favicon {
                    Image(nsImage: favicon)
                        .resizable()
                        .frame(width: 14, height: 14)
                } else {
                    Image(systemName: "globe")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }
            .frame(width: 14, height: 14)

            // Title
            Text(tab.title)
                .font(.system(size: 11))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 120, alignment: .leading)

            // Close button (visible on hover or active)
            if isHovered || isActive {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(.secondary)
                        .frame(width: 16, height: 16)
                        .background(
                            Circle()
                                .fill(Color(NSColor.controlBackgroundColor).opacity(0.8))
                        )
                }
                .buttonStyle(.plain)
                .help("Close Tab")
            } else {
                Spacer()
                    .frame(width: 16)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(minWidth: 100, maxWidth: 200)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(backgroundColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(borderColor, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
    }

    private var backgroundColor: Color {
        if isActive {
            return Color(NSColor.controlBackgroundColor)
        } else if isHovered {
            return Color(NSColor.controlBackgroundColor).opacity(0.5)
        } else {
            return Color.clear
        }
    }

    private var borderColor: Color {
        if isActive {
            return Color(NSColor.separatorColor)
        } else {
            return Color.clear
        }
    }
}

/// Drop delegate for tab reordering
struct TabDropDelegate: DropDelegate {
    let tab: BrowserTab
    let tabManager: BrowserTabManager
    @Binding var draggedTab: BrowserTab?

    func performDrop(info: DropInfo) -> Bool {
        draggedTab = nil
        return true
    }

    func dropEntered(info: DropInfo) {
        guard let draggedTab = draggedTab,
              draggedTab.id != tab.id,
              let fromIndex = tabManager.tabs.firstIndex(where: { $0.id == draggedTab.id }),
              let toIndex = tabManager.tabs.firstIndex(where: { $0.id == tab.id }) else {
            return
        }

        withAnimation(.easeInOut(duration: 0.2)) {
            tabManager.moveTab(from: fromIndex, to: toIndex)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        return DropProposal(operation: .move)
    }
}

/// Compact tab bar for limited space
struct CompactBrowserTabBar: View {
    @ObservedObject var tabManager: BrowserTabManager

    var body: some View {
        HStack(spacing: 4) {
            // Tab selector dropdown
            Menu {
                ForEach(tabManager.tabs) { tab in
                    Button(action: { tabManager.switchToTab(id: tab.id) }) {
                        HStack {
                            if tab.id == tabManager.activeTabId {
                                Image(systemName: "checkmark")
                            }
                            Text(tab.title)
                                .lineLimit(1)
                        }
                    }
                }

                Divider()

                Button(action: { tabManager.createTab() }) {
                    Label("New Tab", systemImage: "plus")
                }
            } label: {
                HStack(spacing: 4) {
                    if let activeTab = tabManager.activeTab {
                        if activeTab.isLoading {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.6)
                        } else {
                            Image(systemName: "globe")
                                .font(.system(size: 10))
                        }

                        Text(activeTab.title)
                            .font(.system(size: 11))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text("No Tab")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }

                    Text("(\(tabManager.tabs.count))")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 8))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(NSColor.controlBackgroundColor))
                .cornerRadius(4)
            }
            .menuStyle(.borderlessButton)
            .frame(maxWidth: 200)

            // Quick close current tab
            if tabManager.tabs.count > 1 {
                Button(action: {
                    if let activeId = tabManager.activeTabId {
                        tabManager.closeTab(id: activeId)
                    }
                }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help("Close Tab")
            }

            // New tab
            Button(action: { tabManager.createTab() }) {
                Image(systemName: "plus")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help("New Tab")
        }
    }
}

#Preview("Tab Bar - Multiple Tabs") {
    let manager = BrowserTabManager()
    manager.createTab(url: URL(string: "https://google.com"))
    manager.createTab(url: URL(string: "https://github.com"))
    manager.createTab(url: URL(string: "https://apple.com"))

    return VStack(spacing: 0) {
        BrowserTabBar(tabManager: manager)
        Divider()
        Color(NSColor.controlBackgroundColor)
    }
    .frame(width: 600, height: 400)
}

#Preview("Compact Tab Bar") {
    let manager = BrowserTabManager()
    manager.createTab(url: URL(string: "https://google.com"))
    manager.createTab(url: URL(string: "https://github.com"))

    return CompactBrowserTabBar(tabManager: manager)
        .padding()
        .frame(width: 300)
}
