//
//  FileHistoryTimeline.swift
//  Ollama UI
//
//  Timeline scrubber for file version history (Manus-style)
//

import SwiftUI

/// Represents a version of a file in the timeline
struct FileVersion: Identifiable {
    let id = UUID()
    let timestamp: Date
    let content: String
    let action: FileVersionAction

    enum FileVersionAction: String {
        case created = "Created"
        case modified = "Modified"
        case deleted = "Deleted"
    }
}

/// Timeline scrubber showing file version history
struct FileHistoryTimeline: View {
    let versions: [FileVersion]
    @Binding var selectedIndex: Int
    var onJumpToLive: (() -> Void)?

    @State private var isDragging = false

    private var isAtLive: Bool {
        selectedIndex == versions.count - 1
    }

    var body: some View {
        if versions.isEmpty {
            EmptyView()
        } else {
            HStack(spacing: 12) {
                // Previous button
                Button(action: {
                    if selectedIndex > 0 {
                        selectedIndex -= 1
                    }
                }) {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 10))
                }
                .buttonStyle(.borderless)
                .disabled(selectedIndex == 0)

                // Next button
                Button(action: {
                    if selectedIndex < versions.count - 1 {
                        selectedIndex += 1
                    }
                }) {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 10))
                }
                .buttonStyle(.borderless)
                .disabled(selectedIndex >= versions.count - 1)

                // Timeline slider
                ZStack(alignment: .leading) {
                    // Track background
                    Capsule()
                        .fill(Color.gray.opacity(0.2))
                        .frame(height: 4)

                    // Progress fill
                    GeometryReader { geo in
                        Capsule()
                            .fill(Color.green)
                            .frame(width: progressWidth(in: geo.size.width), height: 4)
                    }
                    .frame(height: 4)

                    // Draggable thumb
                    GeometryReader { geo in
                        Circle()
                            .fill(Color.green)
                            .frame(width: 12, height: 12)
                            .offset(x: thumbOffset(in: geo.size.width))
                            .gesture(
                                DragGesture()
                                    .onChanged { value in
                                        isDragging = true
                                        let progress = value.location.x / geo.size.width
                                        let newIndex = Int(progress * CGFloat(versions.count - 1))
                                        selectedIndex = max(0, min(versions.count - 1, newIndex))
                                    }
                                    .onEnded { _ in
                                        isDragging = false
                                    }
                            )
                    }
                    .frame(height: 12)
                }
                .frame(height: 12)
                .frame(maxWidth: .infinity)

                // Version counter
                Text("\(selectedIndex + 1) / \(versions.count)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                    .frame(width: 50)

                // Jump to live button
                if !isAtLive {
                    Button(action: {
                        selectedIndex = versions.count - 1
                        onJumpToLive?()
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 8))
                            Text("Jump to live")
                                .font(.system(size: 11))
                        }
                        .foregroundColor(.green)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(Color.green.opacity(0.1))
                        )
                    }
                    .buttonStyle(.plain)
                } else {
                    // Live indicator
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                        Text("live")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(NSColor.controlBackgroundColor))
        }
    }

    private func progressWidth(in totalWidth: CGFloat) -> CGFloat {
        guard versions.count > 1 else { return totalWidth }
        return totalWidth * CGFloat(selectedIndex) / CGFloat(versions.count - 1)
    }

    private func thumbOffset(in totalWidth: CGFloat) -> CGFloat {
        guard versions.count > 1 else { return 0 }
        let progress = CGFloat(selectedIndex) / CGFloat(versions.count - 1)
        return progress * (totalWidth - 12) // Subtract thumb width
    }
}

#Preview("Timeline with versions") {
    struct PreviewContainer: View {
        @State private var selectedIndex = 2

        let versions = [
            FileVersion(timestamp: Date().addingTimeInterval(-300), content: "# Todo\n- Task 1", action: .created),
            FileVersion(timestamp: Date().addingTimeInterval(-200), content: "# Todo\n- Task 1\n- Task 2", action: .modified),
            FileVersion(timestamp: Date().addingTimeInterval(-100), content: "# Todo\n- [x] Task 1\n- Task 2", action: .modified),
            FileVersion(timestamp: Date(), content: "# Todo\n- [x] Task 1\n- [x] Task 2\n- Task 3", action: .modified)
        ]

        var body: some View {
            VStack(spacing: 0) {
                // File content would go here
                Text("Version: \(selectedIndex + 1)")
                    .frame(height: 200)

                Divider()

                FileHistoryTimeline(
                    versions: versions,
                    selectedIndex: $selectedIndex,
                    onJumpToLive: {
                        print("Jumped to live")
                    }
                )
            }
            .frame(width: 500)
        }
    }

    return PreviewContainer()
}

#Preview("At live") {
    struct PreviewContainer: View {
        @State private var selectedIndex = 3

        let versions = [
            FileVersion(timestamp: Date().addingTimeInterval(-300), content: "v1", action: .created),
            FileVersion(timestamp: Date().addingTimeInterval(-200), content: "v2", action: .modified),
            FileVersion(timestamp: Date().addingTimeInterval(-100), content: "v3", action: .modified),
            FileVersion(timestamp: Date(), content: "v4", action: .modified)
        ]

        var body: some View {
            FileHistoryTimeline(
                versions: versions,
                selectedIndex: $selectedIndex
            )
            .frame(width: 500)
        }
    }

    return PreviewContainer()
}
