//
//  SessionTimelineView.swift
//  Ollama UI
//
//  Timeline view for displaying all session activity chronologically.
//  Shows actions, screenshots, files, and errors in a unified feed.
//

import SwiftUI
import Combine

struct SessionTimelineView: View {
    @ObservedObject var sessionManager: SessionManager
    @ObservedObject var agentManager: AgentManager
    @ObservedObject var eventStream: EventStreamManager

    @State private var typeFilter: Set<SessionTimelineEntryType> = Set(SessionTimelineEntryType.allCases)
    @State private var selectedScreenshot: SessionScreenshot?
    @State private var showScreenshotDetail = false
    @State private var displayLimit: Int = 50  // Pagination for performance
    @State private var cachedEntries: [SessionTimelineEntry] = []
    @State private var lastUpdateTime: Date = .distantPast

    init(sessionManager: SessionManager, agentManager: AgentManager) {
        self.sessionManager = sessionManager
        self.agentManager = agentManager
        self.eventStream = EventStreamManager.shared
    }

    var body: some View {
        VStack(spacing: 0) {
            // Filter bar
            filterBar

            Divider()

            // Timeline content - show events even without a formal session
            timelineContent
        }
        .onAppear {
            refreshEntries()
        }
        .onReceive(eventStream.$events.throttle(for: .milliseconds(250), scheduler: DispatchQueue.main, latest: true)) { _ in
            refreshEntries()
        }
    }

    private func refreshEntries() {
        // Only rebuild if enough time has passed (debounce)
        let now = Date()
        guard now.timeIntervalSince(lastUpdateTime) > 0.2 else { return }
        lastUpdateTime = now
        cachedEntries = buildTimelineFromAllSources()
    }

    // MARK: - Filter Bar

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SessionTimelineEntryType.allCases, id: \.self) { type in
                    SessionFilterChip(
                        type: type,
                        isSelected: typeFilter.contains(type),
                        action: {
                            if typeFilter.contains(type) {
                                typeFilter.remove(type)
                            } else {
                                typeFilter.insert(type)
                            }
                        }
                    )
                }

                Spacer()

                Button(action: { typeFilter = Set(SessionTimelineEntryType.allCases) }) {
                    Text("All")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    // MARK: - Timeline Content

    private var filteredEntries: [SessionTimelineEntry] {
        cachedEntries.filter { typeFilter.contains($0.entryType) }
    }

    private var displayedEntries: [SessionTimelineEntry] {
        Array(filteredEntries.prefix(displayLimit))
    }

    private var timelineContent: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if displayedEntries.isEmpty {
                    VStack(spacing: 12) {
                        Text("No activity yet")
                            .foregroundColor(.secondary)

                        if !agentManager.isAgentModeActive {
                            Text("Start an agent conversation to see activity")
                                .font(.caption)
                                .foregroundColor(.secondary.opacity(0.7))
                        }
                    }
                    .padding(.top, 40)
                } else {
                    ForEach(displayedEntries) { entry in
                        TimelineEntryRow(
                            entry: entry,
                            sessionManager: sessionManager,
                            onScreenshotTap: { screenshot in
                                selectedScreenshot = screenshot
                                showScreenshotDetail = true
                            }
                        )
                        Divider()
                            .padding(.leading, 44)
                    }

                    // Load more button if there are more entries
                    if filteredEntries.count > displayLimit {
                        Button {
                            displayLimit += 50
                        } label: {
                            Text("Load more (\(filteredEntries.count - displayLimit) remaining)")
                                .font(.caption)
                                .foregroundColor(.accentColor)
                        }
                        .buttonStyle(.plain)
                        .padding(.vertical, 12)
                    }
                }
            }
        }
        .sheet(isPresented: $showScreenshotDetail) {
            if let screenshot = selectedScreenshot {
                ScreenshotDetailView(
                    screenshot: screenshot,
                    sessionManager: sessionManager
                )
            }
        }
    }

    // MARK: - Timeline Building

    /// Build timeline from all available sources: EventStream, ToolCallHistory, and Session
    private func buildTimelineFromAllSources() -> [SessionTimelineEntry] {
        var entries: [SessionTimelineEntry] = []

        // 1. Add entries from EventStreamManager (primary source of activity)
        for event in eventStream.events {
            switch event.content {
            case .message(let msg):
                let role: MessageRole = msg.role == "user" ? .user : (msg.role == "assistant" ? .assistant : .system)
                entries.append(.message(
                    id: event.id,
                    role: role,
                    preview: String(msg.text.prefix(100)),
                    timestamp: event.timestamp
                ))

            case .action(let action):
                entries.append(.toolCall(
                    id: action.toolCallId,
                    tool: action.toolName,
                    success: nil, // Action is before result
                    timestamp: event.timestamp,
                    duration: nil
                ))

            case .observation(let obs):
                entries.append(.toolCall(
                    id: obs.toolCallId,
                    tool: obs.toolName,
                    success: obs.success,
                    timestamp: event.timestamp,
                    duration: obs.executionTime
                ))

            case .plan(let plan):
                entries.append(.planStep(
                    stepNumber: plan.stepNumber,
                    description: plan.stepDescription,
                    status: plan.status,
                    timestamp: event.timestamp
                ))

            case .system(let sys):
                if sys.level == .error {
                    entries.append(.error(ExperienceError(
                        id: event.id,
                        timestamp: event.timestamp,
                        toolName: "System",
                        toolCallId: event.id,
                        errorMessage: sys.message,
                        recoveryAction: sys.details,
                        resolved: false
                    )))
                }

            case .knowledge, .datasource:
                break // Not displayed in timeline for now
            }
        }

        // 2. Add entries from tool call history (for tools not yet in event stream)
        for toolCall in agentManager.toolCallHistory {
            // Only add if not already present from event stream
            if !entries.contains(where: { entry in
                if case .toolCall(let id, _, _, _, _) = entry {
                    return id == toolCall.id
                }
                return false
            }) {
                entries.append(.toolCall(
                    id: toolCall.id,
                    tool: toolCall.tool,
                    success: toolCall.result?.success,
                    timestamp: toolCall.timestamp,
                    duration: toolCall.result?.executionTime
                ))
            }
        }

        // 3. Add entries from session (screenshots, browser states, etc.)
        if let session = sessionManager.currentSession {
            // Screenshots
            for screenshot in session.perceptions.screenshots {
                entries.append(.screenshot(screenshot))
            }

            // Browser navigations
            for browserState in session.perceptions.browserStates {
                entries.append(.browserNavigation(
                    url: browserState.url,
                    title: browserState.title,
                    timestamp: browserState.timestamp
                ))
            }

            // File views
            for fileView in session.perceptions.filesViewed {
                entries.append(.fileView(fileView))
            }

            // Insights
            for insight in session.memory.insights {
                entries.append(.insight(insight))
            }

            // Errors from session
            for error in session.experiences.errors {
                entries.append(.error(error))
            }
        }

        // Deduplicate by ID and sort by timestamp (most recent first)
        var seen = Set<UUID>()
        let uniqueEntries = entries.filter { entry in
            if seen.contains(entry.id) {
                return false
            }
            seen.insert(entry.id)
            return true
        }

        // Stable sort: by timestamp descending, then by ID for tie-breaking
        return uniqueEntries.sorted {
            if $0.timestamp != $1.timestamp {
                return $0.timestamp > $1.timestamp
            }
            return $0.id.uuidString > $1.id.uuidString
        }
    }
}

// MARK: - Session Filter Chip

struct SessionFilterChip: View {
    let type: SessionTimelineEntryType
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: type.systemImage)
                    .font(.caption)
                Text(type.displayName)
                    .font(.caption)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(isSelected ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.1))
            .foregroundColor(isSelected ? .accentColor : .secondary)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Timeline Entry Row

struct TimelineEntryRow: View {
    let entry: SessionTimelineEntry
    let sessionManager: SessionManager
    let onScreenshotTap: (SessionScreenshot) -> Void

    // Static formatter for performance - creating DateFormatter is expensive
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Time indicator
            VStack {
                Image(systemName: entry.entryType.systemImage)
                    .font(.system(size: 14))
                    .foregroundColor(colorForType)
                    .frame(width: 28, height: 28)
                    .background(colorForType.opacity(0.15))
                    .clipShape(Circle())
            }
            .frame(width: 32)

            // Content
            VStack(alignment: .leading, spacing: 4) {
                // Header
                HStack {
                    Text(titleText)
                        .font(.subheadline)
                        .fontWeight(.medium)

                    Spacer()

                    Text(formattedTime)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }

                // Subtitle/details
                if let subtitle = subtitleText {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }

                // Screenshot preview
                if case .screenshot(let screenshot) = entry {
                    screenshotPreview(screenshot)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private var colorForType: Color {
        switch entry.entryType {
        case .message: return .blue
        case .screenshot: return .green
        case .toolCall: return .orange
        case .planStep: return .purple
        case .insight: return .yellow
        case .error: return .red
        case .navigation: return .cyan
        case .fileView: return .gray
        }
    }

    private var titleText: String {
        switch entry {
        case .message(_, let role, let preview, _):
            return "\(role.rawValue.capitalized): \(preview)"
        case .screenshot(let s):
            return "Screenshot - \(s.trigger.displayName)"
        case .toolCall(_, let tool, let success, _, _):
            let status = success == true ? "completed" : (success == false ? "failed" : "running")
            return "\(tool) \(status)"
        case .planStep(let step, let desc, _, _):
            return "Step \(step): \(desc)"
        case .insight(let i):
            return i.title
        case .error(let e):
            return "Error: \(e.toolName)"
        case .browserNavigation(let url, let title, _):
            return title ?? url
        case .fileView(let f):
            return URL(fileURLWithPath: f.path).lastPathComponent
        }
    }

    private var subtitleText: String? {
        switch entry {
        case .screenshot(let s):
            return s.url ?? s.annotation
        case .error(let e):
            return e.errorMessage
        case .insight(let i):
            return i.content
        case .browserNavigation(let url, let title, _):
            return title != nil ? url : nil
        case .fileView(let f):
            return f.purpose ?? f.path
        default:
            return nil
        }
    }

    private var formattedTime: String {
        Self.timeFormatter.string(from: entry.timestamp)
    }

    @ViewBuilder
    private func screenshotPreview(_ screenshot: SessionScreenshot) -> some View {
        if let image = sessionManager.loadScreenshot(screenshot) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxHeight: 100)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                )
                .onTapGesture {
                    onScreenshotTap(screenshot)
                }
        }
    }
}

// MARK: - Screenshot Detail View

struct ScreenshotDetailView: View {
    let screenshot: SessionScreenshot
    let sessionManager: SessionManager
    @Environment(\.dismiss) private var dismiss

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, HH:mm:ss"
        return formatter
    }()

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Screenshot")
                        .font(.headline)
                    Text(screenshot.trigger.displayName)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Spacer()

                Button(action: { dismiss() }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding()
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            // Image
            if let image = sessionManager.loadScreenshot(screenshot) {
                ScrollView([.horizontal, .vertical]) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                }
            } else {
                VStack {
                    Image(systemName: "photo")
                        .font(.largeTitle)
                        .foregroundColor(.secondary)
                    Text("Unable to load screenshot")
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider()

            // Metadata
            HStack {
                Label(formattedTime, systemImage: "clock")
                    .font(.caption)

                if let url = screenshot.url {
                    Divider()
                        .frame(height: 12)
                    Label(url, systemImage: "link")
                        .font(.caption)
                        .lineLimit(1)
                }

                Spacer()

                Text("\(screenshot.width) x \(screenshot.height)")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(Color(nsColor: .controlBackgroundColor))
        }
        .frame(minWidth: 600, minHeight: 400)
    }

    private var formattedTime: String {
        Self.dateFormatter.string(from: screenshot.timestamp)
    }
}

// MARK: - Preview

#Preview {
    SessionTimelineView(
        sessionManager: SessionManager.shared,
        agentManager: AgentManager()
    )
    .frame(width: 400, height: 600)
}
