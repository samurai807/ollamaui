//
//  SessionOrganizerView.swift
//  Ollama UI
//
//  Hierarchical session organizer view with expandable domains/workspaces/sessions.
//

import SwiftUI

struct SessionOrganizerView: View {
    @ObservedObject var organizer: SessionOrganizer
    @State private var expandedDomains: Set<UUID> = []
    @State private var expandedWorkspaces: Set<UUID> = []
    @State private var isAddingDomain = false
    @State private var isAddingWorkspace = false
    @State private var addingWorkspaceToDomain: UUID?
    @State private var newItemName = ""
    @State private var editingSession: ClaudeSessionInfo?
    @State private var isCleaningUp = false
    @State private var lastCleanupTime: Date?

    /// Total session count across all domains and unassigned
    private var totalSessionCount: Int {
        let domainSessions = organizer.domains.reduce(0) { total, domain in
            total + domain.workspaces.reduce(0) { $0 + $1.sessions.count }
        }
        return domainSessions + organizer.unassignedSessions.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack {
                Text("Sessions")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)

                // Total count badge
                if totalSessionCount > 0 {
                    Text("\(totalSessionCount)")
                        .font(.system(size: 9))
                        .foregroundColor(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.blue))
                }

                // Cleanup indicator
                if isCleaningUp {
                    ProgressView()
                        .scaleEffect(0.5)
                        .frame(width: 12, height: 12)
                        .help("Archiving inactive sessions...")
                }

                Spacer()

                // Manual cleanup menu
                Menu {
                    Button(action: {
                        Task {
                            isCleaningUp = true
                            let archivedCount = await organizer.cleanupInvalidTTYs(action: .markCompleted)
                            isCleaningUp = false
                            lastCleanupTime = Date()

                            if archivedCount > 0 {
                                print("✅ Manually archived \(archivedCount) inactive sessions")
                            } else {
                                print("✅ All sessions have active terminals")
                            }
                        }
                    }) {
                        Label("Archive Inactive Sessions", systemImage: "archivebox")
                    }

                    Button(role: .destructive, action: {
                        Task {
                            isCleaningUp = true
                            let deletedCount = await organizer.cleanupInvalidTTYs(action: .remove)
                            isCleaningUp = false
                            lastCleanupTime = Date()

                            if deletedCount > 0 {
                                print("✅ Deleted \(deletedCount) inactive sessions and files")
                            } else {
                                print("✅ All sessions have active terminals")
                            }
                        }
                    }) {
                        Label("Delete Inactive Sessions", systemImage: "trash")
                    }

                    Divider()

                    Button(role: .destructive, action: {
                        isCleaningUp = true
                        let deletedCount = organizer.deleteCompletedSessions()
                        isCleaningUp = false
                        lastCleanupTime = Date()
                    }) {
                        Label("Delete All Completed (Gray)", systemImage: "trash.fill")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
                .menuStyle(.borderlessButton)
                .help("Cleanup inactive sessions")
                .disabled(isCleaningUp)

                // Add domain button
                Button(action: { isAddingDomain = true }) {
                    Image(systemName: "plus")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Add domain")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    // All Sessions option
                    AllSessionsRow(
                        isSelected: organizer.activeSessionId == nil,
                        onSelect: { organizer.selectSession(nil) }
                    )

                    // Unassigned sessions
                    if !organizer.unassignedSessions.isEmpty {
                        UnassignedSessionsSection(
                            sessions: organizer.unassignedSessions,
                            organizer: organizer,
                            onSelect: { organizer.selectSession($0.sessionId) }
                        )
                    }

                    // Domains
                    ForEach(organizer.domains) { domain in
                        DomainRow(
                            domain: domain,
                            isExpanded: expandedDomains.contains(domain.id),
                            organizer: organizer,
                            expandedWorkspaces: $expandedWorkspaces,
                            onToggle: { toggleDomain(domain.id) },
                            onAddWorkspace: {
                                addingWorkspaceToDomain = domain.id
                                isAddingWorkspace = true
                            }
                        )
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .background(Color(NSColor.controlBackgroundColor))
        .sheet(isPresented: $isAddingDomain) {
            AddItemSheet(
                title: "New Domain",
                placeholder: "Domain name",
                onSave: { name in
                    let domain = ClaudeDomain(name: name)
                    organizer.addDomain(domain)
                    expandedDomains.insert(domain.id)
                }
            )
        }
        .sheet(isPresented: $isAddingWorkspace) {
            AddItemSheet(
                title: "New Workspace",
                placeholder: "Workspace name",
                onSave: { name in
                    if let domainId = addingWorkspaceToDomain {
                        let workspace = ClaudeWorkspace(name: name)
                        organizer.addWorkspace(workspace, toDomain: domainId)
                        expandedWorkspaces.insert(workspace.id)
                    }
                }
            )
        }
        .onAppear {
            // Auto-expand Work domain and its workspaces on load
            if let workDomain = organizer.domains.first(where: { $0.name == "Work" }) {
                expandedDomains.insert(workDomain.id)
                // Also expand workspaces that have sessions
                for workspace in workDomain.workspaces where !workspace.sessions.isEmpty {
                    expandedWorkspaces.insert(workspace.id)
                }
            }
            // Auto-expand Unassigned if it has sessions
            // (handled by UnassignedSessionsSection's internal @State)

            // Automatically clean up sessions with invalid TTYs (archive inactive sessions)
            // Throttle: only run if it's been more than 5 minutes since last cleanup
            let shouldRunCleanup: Bool
            if let lastCleanup = lastCleanupTime {
                let timeSinceLastCleanup = Date().timeIntervalSince(lastCleanup)
                shouldRunCleanup = timeSinceLastCleanup > 300 // 5 minutes
            } else {
                shouldRunCleanup = true // First time
            }

            if shouldRunCleanup {
                Task {
                    isCleaningUp = true
                    let archivedCount = await organizer.cleanupInvalidTTYs(action: .markCompleted)
                    isCleaningUp = false
                    lastCleanupTime = Date()

                    if archivedCount > 0 {
                        print("✅ Archived \(archivedCount) inactive sessions")
                    }
                }
            }
        }
    }

    private func toggleDomain(_ id: UUID) {
        if expandedDomains.contains(id) {
            expandedDomains.remove(id)
        } else {
            expandedDomains.insert(id)
        }
    }
}

// MARK: - All Sessions Row

struct AllSessionsRow: View {
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 6) {
                Image(systemName: "tray.2")
                    .font(.system(size: 11))
                    .foregroundColor(.blue)
                    .frame(width: 16)

                Text("All Sessions")
                    .font(.system(size: 12))
                    .foregroundColor(.primary)

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.blue)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isSelected ? Color.blue.opacity(0.1) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Unassigned Sessions Section

struct UnassignedSessionsSection: View {
    let sessions: [ClaudeSessionInfo]
    @ObservedObject var organizer: SessionOrganizer
    let onSelect: (ClaudeSessionInfo) -> Void
    @State private var isExpanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            Button(action: { isExpanded.toggle() }) {
                HStack(spacing: 4) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.secondary)
                        .frame(width: 12)

                    Image(systemName: "questionmark.circle")
                        .font(.system(size: 11))
                        .foregroundColor(.orange)

                    Text("Unassigned")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)

                    Text("\(sessions.count)")
                        .font(.system(size: 9))
                        .foregroundColor(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.orange))

                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Sessions
            if isExpanded {
                ForEach(sessions) { session in
                    SessionRow(
                        session: session,
                        isSelected: organizer.activeSessionId == session.sessionId,
                        indent: 2,
                        onSelect: { onSelect(session) },
                        organizer: organizer
                    )
                }
            }
        }
    }
}

// MARK: - Domain Row

struct DomainRow: View {
    let domain: ClaudeDomain
    let isExpanded: Bool
    @ObservedObject var organizer: SessionOrganizer
    @Binding var expandedWorkspaces: Set<UUID>
    let onToggle: () -> Void
    let onAddWorkspace: () -> Void

    @State private var isHovering = false

    private var domainColor: Color {
        Color(hex: domain.color) ?? .blue
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Domain header
            HStack(spacing: 4) {
                Button(action: onToggle) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.secondary)
                        .frame(width: 12)
                }
                .buttonStyle(.plain)

                Image(systemName: domain.icon)
                    .font(.system(size: 11))
                    .foregroundColor(domainColor)

                Text(domain.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.primary)

                Spacer()

                if isHovering {
                    Button(action: onAddWorkspace) {
                        Image(systemName: "plus")
                            .font(.system(size: 9))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Add workspace")
                }

                Text("\(totalSessions)")
                    .font(.system(size: 9))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isHovering ? Color.gray.opacity(0.1) : Color.clear)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
            .onTapGesture { onToggle() }

            // Workspaces
            if isExpanded {
                ForEach(domain.workspaces) { workspace in
                    WorkspaceRow(
                        workspace: workspace,
                        domainId: domain.id,
                        isExpanded: expandedWorkspaces.contains(workspace.id),
                        organizer: organizer,
                        onToggle: { toggleWorkspace(workspace.id) }
                    )
                }

                if domain.workspaces.isEmpty {
                    Text("No workspaces")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .italic()
                        .padding(.leading, 36)
                        .padding(.vertical, 4)
                }
            }
        }
    }

    private var totalSessions: Int {
        domain.workspaces.reduce(0) { $0 + $1.sessions.count }
    }

    private func toggleWorkspace(_ id: UUID) {
        if expandedWorkspaces.contains(id) {
            expandedWorkspaces.remove(id)
        } else {
            expandedWorkspaces.insert(id)
        }
    }
}

// MARK: - Workspace Row

struct WorkspaceRow: View {
    let workspace: ClaudeWorkspace
    let domainId: UUID
    let isExpanded: Bool
    @ObservedObject var organizer: SessionOrganizer
    let onToggle: () -> Void

    @State private var isHovering = false
    @State private var isTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Workspace header
            HStack(spacing: 4) {
                Button(action: onToggle) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.secondary)
                        .frame(width: 12)
                }
                .buttonStyle(.plain)

                Image(systemName: workspace.icon)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)

                Text(workspace.name)
                    .font(.system(size: 11))
                    .foregroundColor(.primary)

                Spacer()

                Text("\(workspace.sessions.count)")
                    .font(.system(size: 9))
                    .foregroundColor(.secondary)
            }
            .padding(.leading, 24)
            .padding(.trailing, 12)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(isTargeted ? Color.blue.opacity(0.2) : (isHovering ? Color.gray.opacity(0.1) : Color.clear))
            )
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
            .onTapGesture { onToggle() }
            .onDrop(of: [.text], isTargeted: $isTargeted) { providers in
                handleDrop(providers: providers)
            }

            // Sessions
            if isExpanded {
                ForEach(workspace.sessions) { session in
                    SessionRow(
                        session: session,
                        isSelected: organizer.activeSessionId == session.sessionId,
                        indent: 3,
                        onSelect: { organizer.selectSession(session.sessionId) },
                        organizer: organizer
                    )
                }

                if workspace.sessions.isEmpty {
                    Text("No sessions")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .italic()
                        .padding(.leading, 48)
                        .padding(.vertical, 4)
                }
            }
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            provider.loadObject(ofClass: NSString.self) { (data, error) in
                if let sessionId = data as? String {
                    Task { @MainActor in
                        organizer.assignSession(sessionId, toWorkspace: workspace.id, inDomain: domainId)
                    }
                }
            }
        }
        return true
    }
}

// MARK: - Session Row

struct SessionRow: View {
    let session: ClaudeSessionInfo
    let isSelected: Bool
    let indent: Int
    let onSelect: () -> Void
    @ObservedObject var organizer: SessionOrganizer
    @ObservedObject var conversationStore = SessionConversationStore.shared

    @State private var isHovering = false

    private var statusColor: Color {
        switch session.status {
        case .active: return .green
        case .idle: return .orange
        case .completed: return .gray
        }
    }

    private var summary: (messageCount: Int, lastActivity: Date?, preview: String?) {
        conversationStore.getSummary(for: session.sessionId)
    }

    private var relativeTime: String {
        // Use session.lastActive (more accurate, updated when context arrives)
        let date = session.lastActive
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    private var tooltipText: String {
        var lines: [String] = []
        lines.append("Session: \(session.sessionId)")
        if let cwd = session.cwd {
            lines.append("Path: \(cwd)")
        }
        if summary.messageCount > 0 {
            lines.append("Messages: \(summary.messageCount)")
        }
        if let preview = summary.preview {
            lines.append("Last: \(preview)...")
        }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 6, height: 6)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(session.name)
                            .font(.system(size: 11))
                            .foregroundColor(.primary)
                            .lineLimit(1)

                        // Message count badge
                        if summary.messageCount > 0 {
                            Text("\(summary.messageCount)")
                                .font(.system(size: 8))
                                .foregroundColor(.white)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.blue.opacity(0.6)))
                        }
                    }

                    HStack(spacing: 4) {
                        Text(session.sessionId.prefix(8))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundColor(.secondary)

                        // Last activity time (always show)
                        Text("• \(relativeTime)")
                            .font(.system(size: 8))
                            .foregroundColor(.secondary.opacity(0.7))
                    }
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.blue)
                }
            }
            .padding(.leading, CGFloat(indent * 12 + 12))
            .padding(.trailing, 12)
            .padding(.vertical, 4)
            .background(isSelected ? Color.blue.opacity(0.1) : (isHovering ? Color.gray.opacity(0.05) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(tooltipText)
        .onDrag {
            NSItemProvider(object: session.sessionId as NSString)
        }
        .contextMenu {
            Button("Copy Session ID") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(session.sessionId, forType: .string)
            }

            if summary.messageCount > 0 {
                Button("Clear Conversation") {
                    conversationStore.clearConversation(for: session.sessionId)
                }
            }

            Divider()

            Button("Remove from Workspace", role: .destructive) {
                organizer.deleteSession(session)
                organizer.unassignedSessions.append(session)
            }
        }
    }
}

// MARK: - Add Item Sheet

struct AddItemSheet: View {
    let title: String
    let placeholder: String
    let onSave: (String) -> Void

    @State private var name = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            Text(title)
                .font(.headline)

            TextField(placeholder, text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(width: 250)

            HStack {
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Add") {
                    if !name.isEmpty {
                        onSave(name)
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 300)
    }
}

#Preview {
    SessionOrganizerView(organizer: SessionOrganizer.shared)
        .frame(width: 250, height: 400)
}
