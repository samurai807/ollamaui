//
//  NativeAppRow.swift
//  Ollama UI
//
//  Created by Claude on 1/30/26.
//

import SwiftUI

struct NativeAppRow: View {
    let app: NativeAppState
    let onInspect: () -> Void
    let onRemove: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 12) {
            // App icon
            appIcon

            // App info
            VStack(alignment: .leading, spacing: 4) {
                Text(app.appName)
                    .font(.system(size: 13, weight: .medium))

                HStack(spacing: 6) {
                    Image(systemName: app.appType.icon)
                        .font(.system(size: 9))

                    Text(app.bundleIdentifier)
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)

                    Text("·")
                        .foregroundColor(.secondary)
                        .font(.system(size: 9))

                    Text("PID: \(app.pid)")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            // Status and actions
            HStack(spacing: 8) {
                // Status indicator
                Circle()
                    .fill(app.isRunning ? Color.green : Color.gray.opacity(0.4))
                    .frame(width: 8, height: 8)

                // Actions shown on hover
                if isHovering {
                    Button(action: onInspect) {
                        Image(systemName: "eye")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Inspect content")

                    if !app.isRunning {
                        Button(action: onRemove) {
                            Image(systemName: "trash")
                                .font(.system(size: 11))
                                .foregroundColor(.red.opacity(0.7))
                        }
                        .buttonStyle(.plain)
                        .help("Remove from list")
                    }
                }
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isHovering ? Color.primary.opacity(0.05) : Color.clear)
        )
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
    }

    @ViewBuilder
    private var appIcon: some View {
        if let icon = app.icon {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 24, height: 24)
        } else {
            Image(systemName: app.appType.icon)
                .font(.system(size: 18))
                .foregroundColor(app.appType.color.toSwiftUIColor())
                .frame(width: 24, height: 24)
        }
    }
}

// MARK: - Preview

#Preview {
    VStack(spacing: 8) {
        NativeAppRow(
            app: NativeAppState(
                bundleIdentifier: "com.apple.Terminal",
                appName: "Terminal",
                pid: 12345,
                isRunning: true,
                appType: .terminal
            ),
            onInspect: {},
            onRemove: {}
        )

        NativeAppRow(
            app: NativeAppState(
                bundleIdentifier: "com.google.Chrome",
                appName: "Google Chrome",
                pid: 54321,
                isRunning: true,
                appType: .browser
            ),
            onInspect: {},
            onRemove: {}
        )

        NativeAppRow(
            app: NativeAppState(
                bundleIdentifier: "com.apple.Terminal",
                appName: "Terminal",
                pid: 12345,
                isRunning: false,
                appType: .terminal
            ),
            onInspect: {},
            onRemove: {}
        )
    }
    .padding()
    .frame(width: 400)
}
