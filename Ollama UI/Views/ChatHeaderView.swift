//
//  ChatHeaderView.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 12/27/24.
//

import SwiftUI
import PDFKit
import WebKit

struct ChatHeaderView: View {
    let chat: Chat
    let project: Project?
    @ObservedObject var chatManager: ChatManager
    @ObservedObject var agentManager: AgentManager
    @ObservedObject var modelManager: ModelManager
    @ObservedObject var apiManager: APIManager
    @Binding var showingSettings: Bool
    @Binding var showingThreadView: Bool
    let onModelChange: (String) -> Void
    @State private var showingContextView = false
    @State private var showingExportMenu = false
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var themeManager: ThemeManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Top row: Icon, title, agent badge, action buttons
            HStack(alignment: .center, spacing: 10) {
                brandIcon

                HStack(spacing: 8) {
                    Text(chat.title)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)

                    if chat.isAgentMode {
                        ManusCapsuleLabel(
                            text: "Agent",
                            icon: "bolt.fill",
                            tint: Color.green.opacity(0.8)
                        )
                    }
                }

                Spacer()

                actionButtons
            }

            // Bottom row: badges and model selector
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    if let project = project {
                        projectBadge(for: project)
                    }

                    if chat.memoryEnabled && MemoryManager.shared.activeCount > 0 {
                        memoryBadge
                    }

                    CompactBadge(
                        icon: "message",
                        text: "\(chat.messages.count)",
                        color: .secondary
                    )

                    if let stats = chatManager.contextStats {
                        CompactBadge(
                            icon: "gauge",
                            text: "\(Int(stats.utilizationPercentage))%",
                            color: contextUsageColor(stats.utilizationPercentage)
                        )
                    }
                }

                Spacer()

                ChatModelSelector(
                    currentModel: chat.model,
                    modelManager: modelManager,
                    apiManager: apiManager,
                    onModelSelected: onModelChange
                )
                .frame(maxWidth: 160)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(headerBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(headerBorderColor, lineWidth: 0.8)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.1), radius: colorScheme == .dark ? 14 : 5, x: 0, y: 6)
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .sheet(isPresented: $showingContextView) {
            ContextVisualizationView(
                contextManager: chatManager.getContextManager(),
                messages: chat.messages
            )
            .frame(minWidth: 600, minHeight: 500)
        }
    }

    private var headerBackground: LinearGradient {
        if colorScheme == .dark {
            return LinearGradient(
                colors: [Color(red: 0.13, green: 0.13, blue: 0.18), Color(red: 0.08, green: 0.08, blue: 0.11)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            return LinearGradient(
                colors: [Color.white, Color(red: 0.95, green: 0.97, blue: 1.0)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var headerBorderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.08)
    }

    private var brandIcon: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [Color.purple.opacity(0.9), Color.blue.opacity(0.7)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 32, height: 32)

            Image(systemName: "sparkles")
                .foregroundColor(.white)
                .font(.system(size: 13, weight: .semibold))
        }
        .shadow(color: Color.purple.opacity(0.3), radius: 3, x: 0, y: 1)
    }

    private func projectBadge(for project: Project) -> some View {
        HStack(spacing: 3) {
            Image(systemName: project.icon)
                .font(.system(size: 9))
            Text(project.name)
                .font(.system(size: 10, weight: .medium))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(project.swiftUIColor.opacity(0.12))
        .foregroundColor(project.swiftUIColor)
        .clipShape(Capsule(style: .continuous))
    }

    private var memoryBadge: some View {
        HStack(spacing: 3) {
            Image(systemName: "brain.head.profile")
                .font(.system(size: 9))
            Text("\(MemoryManager.shared.activeCount)")
                .font(.system(size: 10, weight: .medium))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Color.purple.opacity(0.12))
        .foregroundColor(.purple)
        .clipShape(Capsule(style: .continuous))
        .help("Memory enabled with \(MemoryManager.shared.activeCount) active memories")
    }

    private var actionButtons: some View {
        HStack(spacing: 2) {
            // Agent toggle button - style it differently to show state
            Button {
                Task {
                    await chatManager.toggleAgentMode(for: chat)
                }
            } label: {
                Image(systemName: chat.isAgentMode ? "bolt.fill" : "bolt")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(chat.isAgentMode ? .green : .secondary)
                    .frame(width: 26, height: 26)
                    .background(
                        Circle()
                            .fill(chat.isAgentMode ? Color.green.opacity(0.15) : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .help(chat.isAgentMode ? "Agent mode active" : "Enable agent mode")

            headerIconButton(icon: "arrow.triangle.branch", help: "View message threads") {
                showingThreadView.toggle()
            }

            Menu {
                Button("Export as Markdown") { exportChat(format: .markdown) }
                Button("Export as PDF") { exportChat(format: .pdf) }
                Button("Export as HTML") { exportChat(format: .html) }
                Button("Copy to Clipboard") { copyToClipboard() }
            } label: {
                headerIconLabel("square.and.arrow.up")
            }
            .menuStyle(BorderlessButtonMenuStyle())
            .help("Export chat")

            headerIconButton(icon: "chart.bar.fill", help: "View context usage") {
                showingContextView.toggle()
            }

            headerIconButton(icon: "gearshape.fill", help: "Chat settings") {
                showingSettings.toggle()
            }
        }
    }

    private func headerIconButton(icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            headerIconLabel(icon)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func headerIconLabel(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(.secondary)
            .frame(width: 26, height: 26)
    }
    
    private func contextUsageColor(_ percentage: Double) -> Color {
        switch percentage {
        case 0..<50:
            return .green
        case 50..<75:
            return .yellow
        case 75..<90:
            return .orange
        default:
            return .red
        }
    }
    
    // Export functionality
    private func exportChat(format: ExportFormat) {
        Task {
            do {
                let exporter = ChatExporter()
                try await exporter.export(chat: chat, format: format)
            } catch {
                print("Export failed: \(error)")
            }
        }
    }
    
    private func copyToClipboard() {
        let exporter = ChatExporter()
        let markdown = exporter.generateMarkdown(from: chat)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(markdown, forType: .string)
    }
}

// Export format enum
enum ExportFormat {
    case markdown
    case pdf
    case html
}

// Chat exporter utility
@MainActor
class ChatExporter {
    func export(chat: Chat, format: ExportFormat) async throws {
        switch format {
        case .markdown:
            try await exportAsMarkdown(chat: chat)
        case .pdf:
            try await exportAsPDF(chat: chat)
        case .html:
            try await exportAsHTML(chat: chat)
        }
    }
    
    func generateMarkdown(from chat: Chat) -> String {
        var markdown = "# \(chat.title)\n\n"
        markdown += "**Model:** \(chat.model)\n"
        markdown += "**Created:** \(chat.createdAt.formatted())\n"
        markdown += "**Updated:** \(chat.updatedAt.formatted())\n\n"
        
        if !chat.systemPrompt.isEmpty {
            markdown += "## System Prompt\n\n"
            markdown += "\(chat.systemPrompt)\n\n"
        }
        
        markdown += "## Conversation\n\n"
        
        for message in chat.messages {
            let role = message.role == .user ? "**You**" : "**Assistant**"
            markdown += "\(role):\n\n"
            markdown += "\(message.content)\n\n"
            markdown += "---\n\n"
        }
        
        return markdown
    }
    
    private func exportAsMarkdown(chat: Chat) async throws {
        let markdown = generateMarkdown(from: chat)
        
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "\(chat.title).md"
        panel.title = "Export Chat as Markdown"
        
        if panel.runModal() == .OK, let url = panel.url {
            try markdown.write(to: url, atomically: true, encoding: .utf8)
        }
    }
    
    private func exportAsPDF(chat: Chat) async throws {
        let html = generateHTML(from: chat)
        
        await MainActor.run {
            let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 612, height: 792))
            webView.loadHTMLString(html, baseURL: nil)
            
            // Wait for load completion and generate PDF
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                let config = WKPDFConfiguration()
                config.rect = CGRect(x: 0, y: 0, width: 612, height: 792)
                
                webView.createPDF(configuration: config) { result in
                    switch result {
                    case .success(let data):
                        let panel = NSSavePanel()
                        panel.allowedContentTypes = [.pdf]
                        panel.nameFieldStringValue = "\(chat.title).pdf"
                        panel.title = "Export Chat as PDF"
                        
                        if panel.runModal() == .OK, let url = panel.url {
                            try? data.write(to: url)
                        }
                    case .failure(let error):
                        print("PDF generation failed: \(error)")
                    }
                }
            }
        }
    }
    
    private func exportAsHTML(chat: Chat) async throws {
        let html = generateHTML(from: chat)
        
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = "\(chat.title).html"
        panel.title = "Export Chat as HTML"
        
        if panel.runModal() == .OK, let url = panel.url {
            try html.write(to: url, atomically: true, encoding: .utf8)
        }
    }
    
    private func generateHTML(from chat: Chat) -> String {
        var html = """
        <!DOCTYPE html>
        <html>
        <head>
            <meta charset="UTF-8">
            <title>\(chat.title)</title>
            <style>
                body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', system-ui, sans-serif; margin: 40px; line-height: 1.6; }
                .header { border-bottom: 2px solid #eee; padding-bottom: 20px; margin-bottom: 30px; }
                .message { margin-bottom: 25px; padding: 15px; border-radius: 8px; }
                .user { background-color: #e3f2fd; }
                .assistant { background-color: #f5f5f5; }
                .role { font-weight: bold; margin-bottom: 8px; color: #1976d2; }
                .content { white-space: pre-wrap; }
                .timestamp { font-size: 0.8em; color: #666; margin-top: 8px; }
            </style>
        </head>
        <body>
            <div class="header">
                <h1>\(chat.title)</h1>
                <p><strong>Model:</strong> \(chat.model)</p>
                <p><strong>Created:</strong> \(chat.createdAt.formatted())</p>
                <p><strong>Updated:</strong> \(chat.updatedAt.formatted())</p>
        """
        
        if !chat.systemPrompt.isEmpty {
            html += """
                <div style="background-color: #fff3e0; padding: 15px; border-radius: 8px; margin-top: 15px;">
                    <strong>System Prompt:</strong><br>
                    \(chat.systemPrompt)
                </div>
            """
        }
        
        html += """
            </div>
            <div class="conversation">
        """
        
        for message in chat.messages {
            let roleClass = message.role == .user ? "user" : "assistant"
            let roleName = message.role == .user ? "You" : "Assistant"
            
            html += """
                <div class="message \(roleClass)">
                    <div class="role">\(roleName)</div>
                    <div class="content">\(message.content.replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;"))</div>
                    <div class="timestamp">\(message.timestamp.formatted())</div>
                </div>
            """
        }
        
        html += """
            </div>
        </body>
        </html>
        """

        return html
    }
}

// Compact badge for displaying stats in the header
struct CompactBadge: View {
    let icon: String
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 8))
            Text(text)
                .font(.system(size: 9, weight: .medium))
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(color.opacity(0.1))
        .foregroundColor(color)
        .clipShape(Capsule(style: .continuous))
    }
}
