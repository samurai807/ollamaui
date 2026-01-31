//
//  FileSearchBar.swift
//  Ollama UI
//
//  Search/filter bar for the file browser
//

import SwiftUI

struct FileSearchBar: View {
    @Binding var searchText: String
    @Binding var sortOrder: FileSortOrder
    var onRefresh: () -> Void

    @FocusState private var isSearchFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            // Search field
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)

                TextField("Search files...", text: $searchText)
                    .font(.system(size: 12))
                    .textFieldStyle(.plain)
                    .focused($isSearchFocused)

                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color(NSColor.textBackgroundColor))
            .cornerRadius(6)

            // Sort menu
            Menu {
                ForEach(FileSortOrder.allCases, id: \.self) { order in
                    Button {
                        sortOrder = order
                    } label: {
                        HStack {
                            Image(systemName: order.systemImage)
                            Text(order.rawValue)
                            if sortOrder == order {
                                Spacer()
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .frame(width: 24, height: 24)
            }
            .menuStyle(.borderlessButton)
            .frame(width: 24)
            .help("Sort by \(sortOrder.rawValue)")

            // Refresh button
            Button {
                onRefresh()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .frame(width: 24, height: 24)
            .help("Refresh")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.5))
    }
}

// MARK: - Preview

#Preview("Search Bar") {
    VStack(spacing: 20) {
        FileSearchBar(
            searchText: .constant(""),
            sortOrder: .constant(.name),
            onRefresh: {}
        )

        FileSearchBar(
            searchText: .constant("main"),
            sortOrder: .constant(.date),
            onRefresh: {}
        )
    }
    .frame(width: 350)
    .padding()
}
