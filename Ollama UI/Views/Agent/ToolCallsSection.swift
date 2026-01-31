//
//  ToolCallsSection.swift
//  Ollama UI
//
//  Collapsible section showing tool calls with full details for debugging
//

import SwiftUI

/// Collapsible tool calls section showing compact pills that expand to show full details
struct ToolCallsSection: View {
    @ObservedObject var agentManager: AgentManager

    @State private var isExpanded: Bool = false
    @State private var selectedCallId: UUID? = nil
    @Environment(\.colorScheme) private var colorScheme

    private let maxVisibleCollapsed: Int = 3

    var body: some View {
        VStack(spacing: 0) {
            // Header bar
            headerView

            // Expanded content
            if isExpanded {
                Divider()
                    .background(dividerColor)

                expandedContent
            }
        }
        .background(sectionBackgroundColor)
    }

    // MARK: - Header

    private var headerView: some View {
        HStack(spacing: 10) {
            // Expand/collapse button
            Button(action: {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                    isExpanded.toggle()
                }
            }) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.up")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)

            // Icon
            Image(systemName: "gearshape.2")
                .font(.system(size: 13))
                .foregroundColor(.secondary)

            // Title
            Text("Tool Calls")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.primary)

            // Count badge
            if !agentManager.toolCallHistory.isEmpty {
                Text("\(agentManager.toolCallHistory.count)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(
                        Capsule()
                            .fill(statusBadgeColor)
                    )
            }

            Spacer()

            // Latest call summary (when collapsed)
            if !isExpanded && !agentManager.toolCallHistory.isEmpty {
                latestCallSummary
            }

            // Clear button
            if !agentManager.toolCallHistory.isEmpty {
                Button(action: {
                    withAnimation(.easeOut(duration: 0.2)) {
                        agentManager.clearToolCallHistory()
                        selectedCallId = nil
                    }
                }) {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear all tool calls")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .background(headerBackgroundColor)
    }

    // MARK: - Latest Call Summary

    @ViewBuilder
    private var latestCallSummary: some View {
        if let latest = agentManager.toolCallHistory.last {
            HStack(spacing: 6) {
                statusIcon(for: latest)
                    .font(.system(size: 8))

                Text(latest.tool)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                Capsule()
                    .fill(statusColor(for: latest).opacity(0.1))
            )
        }
    }

    // MARK: - Expanded Content

    private var expandedContent: some View {
        VStack(spacing: 0) {
            if agentManager.toolCallHistory.isEmpty {
                emptyStateView
            } else {
                // Show recent calls (reversed - newest first)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(agentManager.toolCallHistory.enumerated().reversed()), id: \.element.id) { index, record in
                            ToolCallDetailRow(
                                record: record,
                                isExpanded: selectedCallId == record.id,
                                onTap: {
                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                                        if selectedCallId == record.id {
                                            selectedCallId = nil
                                        } else {
                                            selectedCallId = record.id
                                        }
                                    }
                                },
                                onSelectFile: {
                                    if let filePath = record.filePath {
                                        agentManager.selectedFilePath = filePath
                                    }
                                },
                                onOpenInFinder: {
                                    if let filePath = record.filePath,
                                       let hostPath = agentManager.workspaceInfo?.hostPath {
                                        let fullPath = "\(hostPath)/\(filePath)"
                                        let url = URL(fileURLWithPath: fullPath)
                                        NSWorkspace.shared.activateFileViewerSelecting([url])
                                    }
                                }
                            )

                            if index < agentManager.toolCallHistory.count - 1 {
                                Divider()
                                    .background(dividerColor)
                                    .padding(.leading, 44)
                            }
                        }
                    }
                }
                .frame(maxHeight: 300)
            }
        }
    }

    // MARK: - Empty State

    private var emptyStateView: some View {
        VStack(spacing: 8) {
            Image(systemName: "gearshape.2")
                .font(.system(size: 20))
                .foregroundColor(.secondary.opacity(0.4))

            Text("No tool calls in this session")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }

    // MARK: - Helper Views

    private func statusIcon(for record: ToolCallRecord) -> some View {
        let result = record.result
        let iconName: String
        let color: Color

        if let result = result {
            iconName = result.success ? "checkmark" : "xmark"
            color = result.success ? .green : .red
        } else {
            iconName = "circle.dotted"
            color = .orange
        }

        return Image(systemName: iconName)
            .foregroundColor(color)
    }

    private func statusColor(for record: ToolCallRecord) -> Color {
        guard let result = record.result else { return .orange }
        return result.success ? .green : .red
    }

    // MARK: - Colors

    private var sectionBackgroundColor: Color {
        colorScheme == .dark
            ? Color.black.opacity(0.3)
            : Color.white.opacity(0.5)
    }

    private var headerBackgroundColor: Color {
        colorScheme == .dark
            ? Color.clear
            : Color.white.opacity(0.8)
    }

    private var dividerColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.1)
            : Color.black.opacity(0.05)
    }

    private var statusBadgeColor: Color {
        agentManager.toolCallHistory.allSatisfy { $0.result?.success == true }
            ? Color.green
            : agentManager.toolCallHistory.contains(where: { $0.result?.success == false })
                ? Color.red
                : Color.orange
    }
}

// MARK: - Tool Call Detail Row

/// Expandable row showing full tool call details for debugging
struct ToolCallDetailRow: View {
    let record: ToolCallRecord
    let isExpanded: Bool
    let onTap: () -> Void
    let onSelectFile: () -> Void
    let onOpenInFinder: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Summary row (always visible)
            summaryRow

            // Expanded details
            if isExpanded {
                Divider()
                    .background(dividerColor)

                detailsView
            }
        }
        .background(rowBackgroundColor)
    }

    private var summaryRow: some View {
        HStack(alignment: .top, spacing: 10) {
            // Status indicator
            statusIndicator

            // Tool info
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(record.tool)
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundColor(.primary)

                    if let duration = record.result?.executionTime {
                        Text(String(format: "%.2fs", duration))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }

                // Target/path preview
                if let target = record.targetPreview {
                    Text(target)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            // Result preview
            resultPreview

            // Expand icon
            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.secondary.opacity(0.6))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }

    private var statusIndicator: some View {
        let color = statusColor
        return ZStack {
            Circle()
                .fill(color.opacity(0.2))
                .frame(width: 16, height: 16)

            if let result = record.result, result.success {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(color)
            } else if let result = record.result, !result.success {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(color)
            } else {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
            }
        }
    }

    @ViewBuilder
    private var resultPreview: some View {
        if let result = record.result {
            HStack(spacing: 4) {
                if result.success {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.green)
                } else {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.red)
                }

                Text(resultPreviewText(for: result))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var detailsView: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Arguments section
            if !record.arguments.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Arguments")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 12)

                    argumentsList
                }
            }

            // Result section
            if let result = record.result {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Result")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 12)

                    // Success/Error status
                    HStack(spacing: 6) {
                        Text(result.success ? "Success" : "Failed")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(result.success ? .green : .red)

                        Text("• \(String(format: "%.0f", result.executionTime * 1000))ms")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 12)

                    // Output
                    if let output = result.output, !output.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Output:")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 12)

                            Text(output)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.primary)
                                .textSelection(.enabled)
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    // Error
                    if let error = result.error {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Error:")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(.red)
                                .padding(.horizontal, 12)

                            Text(error)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.red)
                                .textSelection(.enabled)
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }

            // Action buttons
            actionButtons
        }
        .padding(12)
        .padding(.bottom, 8)
    }

    private var argumentsList: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(record.arguments.keys.sorted()), id: \.self) { key in
                HStack(alignment: .top, spacing: 8) {
                    Text(key + ":")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                        .frame(width: 80, alignment: .leading)

                    Text(formatArgumentValue(record.arguments[key]?.value))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.primary)
                        .textSelection(.enabled)

                    Spacer()
                }
                .padding(.horizontal, 12)
            }
        }
    }

    private var actionButtons: some View {
        HStack(spacing: 8) {
            if record.filePath != nil {
                Button(action: onSelectFile) {
                    Label("View in Workspace", systemImage: "eye")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(action: onOpenInFinder) {
                    Label("Open in Finder", systemImage: "folder")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Spacer()

            Text(formatTimestamp(record.timestamp))
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }
        .padding(.horizontal, 12)
    }

    // MARK: - Helpers

    private var statusColor: Color {
        guard let result = record.result else { return .orange }
        return result.success ? .green : .red
    }

    private func formatArgumentValue(_ value: Any?) -> String {
        guard let value = value else { return "nil" }

        if let str = value as? String {
            if str.count > 100 {
                return str.prefix(100) + "..."
            }
            return str
        }

        if let dict = value as? [String: Any] {
            let formatted = dict.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
            if formatted.count > 100 {
                return "{\(formatted.prefix(97))...}"
            }
            return "{\(formatted)}"
        }

        if let arr = value as? [Any] {
            if arr.count > 5 {
                return "[\(arr.count) items]"
            }
            return "[\(arr.map { "\($0)" }.joined(separator: ", "))]"
        }

        return "\(value)"
    }

    private func resultPreviewText(for result: ToolResultRecord) -> String {
        if !result.success, let error = result.error {
            return error.prefix(30).description
        }
        if let output = result.output, !output.isEmpty {
            return output.prefix(30).description
        }
        return result.success ? "Completed" : "Failed"
    }

    private func formatTimestamp(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    // MARK: - Colors

    private var rowBackgroundColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.03)
            : Color.black.opacity(0.02)
    }

    private var dividerColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.1)
            : Color.black.opacity(0.05)
    }
}

// MARK: - ToolCallRecord Extension

extension ToolCallRecord {
    var targetPreview: String? {
        // Try to get a brief target description
        if let path = arguments["path"]?.value as? String {
            return path
        }
        if let url = arguments["url"]?.value as? String {
            return url.count > 40 ? url.prefix(40) + "..." : url
        }
        if let code = arguments["code"]?.value as? String {
            let lines = code.split(separator: "\n")
            if let firstLine = lines.first {
                return firstLine.trimmingCharacters(in: .whitespaces).prefix(40).description
            }
        }
        return nil
    }
}

// MARK: - Preview

#Preview("Tool Calls Section - Expanded") {
    VStack(spacing: 0) {
        Spacer()
            .frame(height: 200)
            .background(Color(NSColor.controlBackgroundColor))

        ToolCallsSection(agentManager: {
            let manager = AgentManager()
            manager.toolCallHistory = [
                ToolCallRecord(
                    tool: "mkdir",
                    arguments: ["path": AnyCodableValue("tic_tac_toe/plan")],
                    result: ToolResultRecord(success: true, output: "Created directory", error: nil, executionTime: 0.01)
                ),
                ToolCallRecord(
                    tool: "write_file",
                    arguments: [
                        "path": AnyCodableValue("index.html"),
                        "content": AnyCodableValue("<!DOCTYPE html>\n<html>\n<head><title>Test</title></head>\n<body>Hello</body>\n</html>")
                    ],
                    result: ToolResultRecord(success: true, output: "File written successfully", error: nil, executionTime: 0.015)
                ),
                ToolCallRecord(
                    tool: "run_python",
                    arguments: [
                        "code": AnyCodableValue("import os\nprint(os.listdir('.'))"),
                        "label": AnyCodableValue("list_files")
                    ],
                    result: ToolResultRecord(success: true, output: "['index.html', 'plan']", error: nil, executionTime: 0.35)
                ),
            ]
            return manager
        }())

        Spacer()
    }
    .frame(width: 500, height: 400)
}

#Preview("Tool Calls Section - Empty") {
    VStack(spacing: 0) {
        Spacer()
            .frame(height: 100)
            .background(Color(NSColor.controlBackgroundColor))

        ToolCallsSection(agentManager: AgentManager())

        Spacer()
    }
    .frame(width: 500, height: 200)
}
