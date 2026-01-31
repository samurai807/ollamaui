//
//  AgentConsoleView.swift
//  Ollama UI
//
//  Shows real-time console output from the agent Docker workspace
//

import SwiftUI
import AppKit

struct AgentConsoleView: View {
    @ObservedObject var agentManager: AgentManager

    var body: some View {
        VStack(spacing: 0) {
            header

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(agentManager.consoleEntries) { entry in
                            AgentConsoleLine(entry: entry)
                                .id(entry.id)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
                .background(Color(NSColor.textBackgroundColor))
                .onChange(of: agentManager.consoleEntries.count) { _, _ in
                    if let last = agentManager.consoleEntries.last {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .frame(minHeight: 220)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Label("Agent Console", systemImage: "terminal.fill")
                .font(.system(size: 12, weight: .semibold))

            if let info = agentManager.workspaceInfo {
                Text(info.hostPath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Text("Workspace not mounted")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }

            Spacer()

            Button(action: agentManager.openWorkspaceFolder) {
                Label("Open", systemImage: "folder")
                    .labelStyle(.iconOnly)
            }
            .help("Open workspace folder in Finder")
            .disabled(agentManager.workspaceInfo == nil)

            Button(action: agentManager.rerunLastCodeSnippet) {
                Label("Re-run", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
            .help("Re-run last Python snippet")
            .disabled(!agentManager.canRerunLastCode)

            Button(action: agentManager.clearConsole) {
                Label("Clear", systemImage: "trash")
                    .labelStyle(.iconOnly)
            }
            .help("Clear console output")
            .disabled(agentManager.consoleEntries.isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(NSColor.windowBackgroundColor))
    }
}

struct AgentConsoleLine: View {
    let entry: AgentConsoleEntry
    private static let codeFont = Font.system(size: 12, design: .monospaced)
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(timestampString)
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(.secondary)

            textContent

            Spacer(minLength: 0)
        }
    }

    private var timestampString: String {
        AgentConsoleLine.formatter.string(from: entry.timestamp)
    }

    private var color: Color {
        switch entry.source {
        case .system:
            return .secondary
        case .command:
            return .purple
        case .output:
            return .primary
        case .error:
            return .red
        }
    }

    @ViewBuilder
    private var textContent: some View {
        switch entry.source {
        case .command where entry.message.starts(with: "$ python"):
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.message)
                    .font(AgentConsoleLine.codeFont.weight(.semibold))
                    .foregroundColor(.purple)
                Divider()
            }
        case .command:
            Text(entry.message)
                .font(AgentConsoleLine.codeFont.weight(.semibold))
                .foregroundColor(color)
                .textSelection(.enabled)
        case .output, .error:
            Text(entry.message)
                .font(AgentConsoleLine.codeFont)
                .foregroundColor(color)
                .textSelection(.enabled)
                .padding(.vertical, 1)
        default:
            Text(entry.message)
                .font(AgentConsoleLine.codeFont)
                .foregroundColor(color)
                .textSelection(.enabled)
        }
    }
}
