//
//  EventStreamView.swift
//  Ollama UI
//
//  Manus-style event timeline view for agent operations
//

import SwiftUI

struct EventStreamView: View {
    @ObservedObject var eventStream: EventStreamManager

    @State private var selectedEventId: UUID?
    @State private var showFilters = false

    var body: some View {
        VStack(spacing: 0) {
            header

            Divider()

            if eventStream.filteredEvents.isEmpty {
                emptyState
            } else {
                eventList
            }
        }
        .frame(minHeight: 200)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            Label("Event Stream", systemImage: "list.bullet.rectangle")
                .font(.system(size: 12, weight: .semibold))

            Text("\(eventStream.totalEventCount) events")
                .font(.system(size: 11))
                .foregroundColor(.secondary)

            Spacer()

            // Filter toggle
            Button(action: { showFilters.toggle() }) {
                Label("Filter", systemImage: showFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    .labelStyle(.iconOnly)
            }
            .help("Toggle event filters")

            // Clear button
            Button(action: { eventStream.clearEvents() }) {
                Label("Clear", systemImage: "trash")
                    .labelStyle(.iconOnly)
            }
            .help("Clear all events")
            .disabled(eventStream.events.isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(NSColor.controlBackgroundColor))
    }

    // MARK: - Filters

    @ViewBuilder
    private var filterBar: some View {
        if showFilters {
            VStack(spacing: 8) {
                // Type filters
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(AgentEventType.allCases, id: \.self) { type in
                            FilterChip(
                                title: type.displayName,
                                icon: type.systemImage,
                                isSelected: eventStream.typeFilter.contains(type),
                                action: {
                                    if eventStream.typeFilter.contains(type) {
                                        eventStream.typeFilter.remove(type)
                                    } else {
                                        eventStream.typeFilter.insert(type)
                                    }
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 12)
                }

                // Search field
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                    TextField("Search events...", text: $eventStream.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))

                    if !eventStream.searchQuery.isEmpty {
                        Button(action: { eventStream.searchQuery = "" }) {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(NSColor.textBackgroundColor))
                .cornerRadius(6)
                .padding(.horizontal, 12)

                Divider()
            }
            .padding(.vertical, 8)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.5))
        }
    }

    // MARK: - Event List

    private var eventList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    filterBar

                    ForEach(eventStream.filteredEvents) { event in
                        EventRow(
                            event: event,
                            isSelected: selectedEventId == event.id,
                            onSelect: { selectedEventId = event.id }
                        )
                        .id(event.id)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .background(Color(NSColor.textBackgroundColor))
            .onChange(of: eventStream.events.count) { _, _ in
                if let last = eventStream.events.last {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "list.bullet.rectangle")
                .font(.system(size: 32))
                .foregroundColor(.secondary)

            Text("No events yet")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.secondary)

            Text("Events will appear here as the agent executes tools")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(NSColor.textBackgroundColor))
    }
}

// MARK: - Event Row

struct EventRow: View {
    let event: AgentEvent
    let isSelected: Bool
    let onSelect: () -> Void

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Main row
            HStack(spacing: 8) {
                // Type icon
                Image(systemName: event.type.systemImage)
                    .font(.system(size: 11))
                    .foregroundColor(typeColor)
                    .frame(width: 16)

                // Timestamp
                Text(event.formattedTimestamp)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)

                // Type badge
                Text(event.type.displayName)
                    .font(.system(size: 9, weight: .medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(typeColor.opacity(0.15))
                    .foregroundColor(typeColor)
                    .cornerRadius(4)

                // Summary
                Text(event.displaySummary)
                    .font(.system(size: 11))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer()

                // Expand button
                Button(action: { isExpanded.toggle() }) {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(isSelected ? Color.accentColor.opacity(0.1) : Color.clear)
            .cornerRadius(6)
            .contentShape(Rectangle())
            .onTapGesture { onSelect() }

            // Expanded details
            if isExpanded {
                EventDetailView(event: event)
                    .padding(.leading, 24)
                    .padding(.trailing, 8)
                    .padding(.bottom, 8)
            }
        }
    }

    private var typeColor: Color {
        switch event.type {
        case .message: return .blue
        case .action: return .orange
        case .observation: return .green
        case .plan: return .purple
        case .knowledge: return .yellow
        case .datasource: return .cyan
        case .system: return .gray
        }
    }
}

// MARK: - Event Detail View

struct EventDetailView: View {
    let event: AgentEvent

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch event.content {
            case .message(let msg):
                messageDetail(msg)
            case .action(let action):
                actionDetail(action)
            case .observation(let obs):
                observationDetail(obs)
            case .plan(let plan):
                planDetail(plan)
            case .knowledge(let knowledge):
                knowledgeDetail(knowledge)
            case .datasource(let data):
                datasourceDetail(data)
            case .system(let sys):
                systemDetail(sys)
            }
        }
        .padding(10)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.5))
        .cornerRadius(8)
    }

    private func messageDetail(_ msg: MessageEventContent) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Role: \(msg.role)", systemImage: "person.circle")
                .font(.system(size: 11, weight: .medium))

            Text(msg.text)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .lineLimit(5)
        }
    }

    private func actionDetail(_ action: ActionEventContent) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(action.toolName, systemImage: "play.circle")
                    .font(.system(size: 11, weight: .medium))

                if let step = action.planStepNumber {
                    Text("Step \(step)")
                        .font(.system(size: 9))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.purple.opacity(0.15))
                        .foregroundColor(.purple)
                        .cornerRadius(4)
                }
            }

            if !action.arguments.isEmpty {
                Text("Arguments:")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.secondary)

                ForEach(Array(action.arguments.keys.sorted()), id: \.self) { key in
                    HStack(alignment: .top) {
                        Text("\(key):")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.secondary)

                        Text(formatValue(action.arguments[key]))
                            .font(.system(size: 10, design: .monospaced))
                            .lineLimit(3)
                    }
                }
            }
        }
    }

    private func observationDetail(_ obs: ObservationEventContent) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(obs.toolName, systemImage: obs.success ? "checkmark.circle" : "xmark.circle")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(obs.success ? .green : .red)

                Text(String(format: "%.2fms", obs.executionTime * 1000))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
            }

            if let output = obs.output, !output.isEmpty {
                Text("Output:")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.secondary)

                Text(output.prefix(500))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.primary)
                    .lineLimit(10)
            }

            if let error = obs.error {
                Text("Error:")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.red)

                Text(error)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.red)
                    .lineLimit(5)
            }
        }
    }

    private func planDetail(_ plan: PlanEventContent) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Step \(plan.stepNumber)")
                    .font(.system(size: 11, weight: .medium))

                Image(systemName: plan.status.systemImage)
                    .foregroundColor(planStatusColor(plan.status))
            }

            Text(plan.stepDescription)
                .font(.system(size: 11))
                .foregroundColor(.secondary)

            if let reflection = plan.reflection {
                Text("Reflection: \(reflection)")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .italic()
            }
        }
    }

    private func knowledgeDetail(_ knowledge: KnowledgeEventContent) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(knowledge.title, systemImage: "lightbulb")
                .font(.system(size: 11, weight: .medium))

            Text(knowledge.content)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .lineLimit(5)

            if !knowledge.tags.isEmpty {
                HStack {
                    ForEach(knowledge.tags, id: \.self) { tag in
                        Text(tag)
                            .font(.system(size: 9))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.yellow.opacity(0.15))
                            .foregroundColor(.yellow)
                            .cornerRadius(4)
                    }
                }
            }
        }
    }

    private func datasourceDetail(_ data: DatasourceEventContent) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(data.source, systemImage: "cylinder")
                .font(.system(size: 11, weight: .medium))

            Text("Query: \(data.query)")
                .font(.system(size: 10))
                .foregroundColor(.secondary)

            Text(data.resultSummary)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
        }
    }

    private func systemDetail(_ sys: SystemEventContent) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(sys.level.displayName, systemImage: sys.level.systemImage)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(systemLevelColor(sys.level))

            Text(sys.message)
                .font(.system(size: 11))
                .foregroundColor(.primary)

            if let details = sys.details {
                Text(details)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(5)
            }
        }
    }

    private func formatValue(_ value: AnyCodableValue?) -> String {
        guard let value = value else { return "nil" }
        if let str = value.value as? String {
            return str.count > 100 ? "\(str.prefix(100))..." : str
        }
        return String(describing: value.value)
    }

    private func planStatusColor(_ status: PlanStepStatus) -> Color {
        switch status {
        case .pending: return .gray
        case .inProgress: return .blue
        case .completed: return .green
        case .failed: return .red
        case .skipped: return .orange
        }
    }

    private func systemLevelColor(_ level: SystemEventLevel) -> Color {
        switch level {
        case .info: return .blue
        case .warning: return .orange
        case .error: return .red
        case .debug: return .gray
        }
    }
}

// MARK: - Filter Chip

struct FilterChip: View {
    let title: String
    let icon: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                Text(title)
                    .font(.system(size: 10, weight: .medium))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(isSelected ? Color.accentColor.opacity(0.15) : Color(NSColor.controlBackgroundColor))
            .foregroundColor(isSelected ? .accentColor : .secondary)
            .cornerRadius(6)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Statistics View

struct EventStatisticsView: View {
    @ObservedObject var eventStream: EventStreamManager

    var body: some View {
        HStack(spacing: 16) {
            StatItem(
                title: "Total",
                value: "\(eventStream.totalEventCount)",
                icon: "list.bullet"
            )

            StatItem(
                title: "Success Rate",
                value: String(format: "%.0f%%", eventStream.toolSuccessRate * 100),
                icon: "checkmark.circle",
                color: eventStream.toolSuccessRate >= 0.9 ? .green : (eventStream.toolSuccessRate >= 0.7 ? .orange : .red)
            )

            StatItem(
                title: "Avg Time",
                value: String(format: "%.0fms", eventStream.averageToolExecutionTime * 1000),
                icon: "clock"
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(NSColor.controlBackgroundColor))
    }
}

struct StatItem: View {
    let title: String
    let value: String
    let icon: String
    var color: Color = .primary

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundColor(.secondary)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 9))
                    .foregroundColor(.secondary)
                Text(value)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundColor(color)
            }
        }
    }
}

#Preview {
    EventStreamView(eventStream: EventStreamManager.shared)
        .frame(width: 400, height: 500)
}
