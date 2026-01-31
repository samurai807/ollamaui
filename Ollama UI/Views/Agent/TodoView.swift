//
//  TodoView.swift
//  Ollama UI
//
//  Manus-style todo list view for agent task tracking
//

import SwiftUI

struct TodoView: View {
    let todoFilePath: String?
    @State private var todos: [TodoDisplayItem] = []
    @State private var newTodoText: String = ""
    @State private var newTodoPriority: String = "medium"
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            header

            Divider()

            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = errorMessage {
                errorView(error)
            } else {
                todoContent
            }
        }
        .frame(minHeight: 200)
        .onAppear {
            loadTodos()
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            Label("Todo", systemImage: "checklist")
                .font(.system(size: 12, weight: .semibold))

            if !todos.isEmpty {
                let completed = todos.filter { $0.completed }.count
                Text("\(completed)/\(todos.count)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
            }

            Spacer()

            // Refresh button
            Button(action: loadTodos) {
                Label("Refresh", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
            .help("Refresh todo list")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(NSColor.controlBackgroundColor))
    }

    // MARK: - Todo Content

    private var todoContent: some View {
        VStack(spacing: 0) {
            // Add new todo
            addTodoSection

            Divider()
                .padding(.horizontal, 12)

            // Todo list
            if todos.isEmpty {
                emptyState
            } else {
                todoList
            }
        }
        .background(Color(NSColor.textBackgroundColor))
    }

    private var addTodoSection: some View {
        HStack(spacing: 8) {
            // Priority picker
            Picker("", selection: $newTodoPriority) {
                Text("High").tag("high")
                Text("Med").tag("medium")
                Text("Low").tag("low")
            }
            .pickerStyle(.segmented)
            .frame(width: 120)

            // Text field
            TextField("Add a todo...", text: $newTodoText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .onSubmit {
                    addTodo()
                }

            // Add button
            Button(action: addTodo) {
                Image(systemName: "plus.circle.fill")
                    .foregroundColor(.accentColor)
            }
            .buttonStyle(.plain)
            .disabled(newTodoText.isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var todoList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                // Pending todos (sorted by priority)
                let pending = todos.filter { !$0.completed }
                    .sorted { priorityOrder($0.priority) < priorityOrder($1.priority) }

                if !pending.isEmpty {
                    Text("Pending")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.top, 8)

                    ForEach(pending) { todo in
                        TodoRow(
                            todo: todo,
                            onToggle: { toggleTodo(todo) },
                            onRemove: { removeTodo(todo) }
                        )
                    }
                }

                // Completed todos
                let completed = todos.filter { $0.completed }
                if !completed.isEmpty {
                    Text("Completed")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.top, 8)

                    ForEach(completed) { todo in
                        TodoRow(
                            todo: todo,
                            onToggle: { toggleTodo(todo) },
                            onRemove: { removeTodo(todo) }
                        )
                    }
                }
            }
            .padding(.bottom, 8)
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "checklist")
                .font(.system(size: 32))
                .foregroundColor(.secondary)

            Text("No todos yet")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.secondary)

            Text("Add a todo above or let the agent create them")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 32))
                .foregroundColor(.orange)

            Text(message)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)

            Button("Retry") {
                loadTodos()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Actions

    private func loadTodos() {
        guard let path = todoFilePath else {
            errorMessage = "No workspace configured"
            return
        }

        isLoading = true
        errorMessage = nil

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let loadedTodos = try parseTodoFile(at: path)
                DispatchQueue.main.async {
                    self.todos = loadedTodos
                    self.isLoading = false
                }
            } catch {
                DispatchQueue.main.async {
                    self.todos = []
                    self.isLoading = false
                    // Not an error if file doesn't exist yet
                    if (error as NSError).domain == NSCocoaErrorDomain &&
                       (error as NSError).code == NSFileReadNoSuchFileError {
                        self.errorMessage = nil
                    }
                }
            }
        }
    }

    private func addTodo() {
        guard !newTodoText.isEmpty, let path = todoFilePath else { return }

        let id = (todos.map { $0.id }.max() ?? 0) + 1
        let newTodo = TodoDisplayItem(
            id: id,
            content: newTodoText,
            completed: false,
            priority: newTodoPriority
        )

        todos.append(newTodo)
        newTodoText = ""
        saveTodos(to: path)
    }

    private func toggleTodo(_ todo: TodoDisplayItem) {
        guard let index = todos.firstIndex(where: { $0.id == todo.id }),
              let path = todoFilePath else { return }

        todos[index].completed.toggle()
        saveTodos(to: path)
    }

    private func removeTodo(_ todo: TodoDisplayItem) {
        guard let path = todoFilePath else { return }
        todos.removeAll { $0.id == todo.id }
        saveTodos(to: path)
    }

    private func saveTodos(to path: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let content = formatTodosToMarkdown(todos)
                let parentDir = (path as NSString).deletingLastPathComponent
                try FileManager.default.createDirectory(atPath: parentDir, withIntermediateDirectories: true)
                try content.write(toFile: path, atomically: true, encoding: .utf8)
            } catch {
                print("[TodoView] Failed to save todos: \(error)")
            }
        }
    }

    // MARK: - Parsing Helpers

    private func parseTodoFile(at path: String) throws -> [TodoDisplayItem] {
        let content = try String(contentsOfFile: path, encoding: .utf8)
        var todos: [TodoDisplayItem] = []

        let lines = content.components(separatedBy: .newlines)
        let pattern = #"^- \[([ x])\] \[(\w+)\] #(\d+) (.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return todos
        }

        for line in lines {
            let range = NSRange(line.startIndex..., in: line)
            if let match = regex.firstMatch(in: line, options: [], range: range) {
                if let checkRange = Range(match.range(at: 1), in: line),
                   let priorityRange = Range(match.range(at: 2), in: line),
                   let idRange = Range(match.range(at: 3), in: line),
                   let contentRange = Range(match.range(at: 4), in: line) {
                    let completed = line[checkRange] == "x"
                    let priority = String(line[priorityRange])
                    let id = Int(line[idRange]) ?? 0
                    let content = String(line[contentRange])

                    todos.append(TodoDisplayItem(id: id, content: content, completed: completed, priority: priority))
                }
            }
        }

        return todos
    }

    private func formatTodosToMarkdown(_ todos: [TodoDisplayItem]) -> String {
        var output = "# Todo List\n\n"
        output += "_Generated by Ollama UI Agent_\n\n"

        let completed = todos.filter { $0.completed }
        let pending = todos.filter { !$0.completed }
            .sorted { priorityOrder($0.priority) < priorityOrder($1.priority) }

        if !pending.isEmpty {
            output += "## Pending\n\n"
            for todo in pending {
                output += "- [ ] [\(todo.priority)] #\(todo.id) \(todo.content)\n"
            }
            output += "\n"
        }

        if !completed.isEmpty {
            output += "## Completed\n\n"
            for todo in completed.sorted(by: { $0.id < $1.id }) {
                output += "- [x] [\(todo.priority)] #\(todo.id) \(todo.content)\n"
            }
        }

        return output
    }

    private func priorityOrder(_ priority: String) -> Int {
        switch priority {
        case "high": return 0
        case "medium": return 1
        case "low": return 2
        default: return 1
        }
    }
}

// MARK: - Todo Display Item

struct TodoDisplayItem: Identifiable {
    let id: Int
    var content: String
    var completed: Bool
    var priority: String
}

// MARK: - Todo Row

struct TodoRow: View {
    let todo: TodoDisplayItem
    let onToggle: () -> Void
    let onRemove: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            // Checkbox
            Button(action: onToggle) {
                Image(systemName: todo.completed ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundColor(todo.completed ? .green : .gray)
            }
            .buttonStyle(.plain)

            // Priority badge
            Text(todo.priority.prefix(1).uppercased())
                .font(.system(size: 9, weight: .bold))
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(priorityColor.opacity(0.15))
                .foregroundColor(priorityColor)
                .cornerRadius(4)

            // Content
            Text(todo.content)
                .font(.system(size: 11))
                .foregroundColor(todo.completed ? .secondary : .primary)
                .strikethrough(todo.completed)
                .lineLimit(2)

            Spacer()

            // Remove button (shown on hover)
            if isHovered {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(isHovered ? Color(NSColor.selectedContentBackgroundColor).opacity(0.3) : Color.clear)
        .cornerRadius(6)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }

    private var priorityColor: Color {
        switch todo.priority {
        case "high": return .red
        case "medium": return .orange
        case "low": return .green
        default: return .gray
        }
    }
}

// MARK: - Preview

#Preview {
    TodoView(todoFilePath: nil)
        .frame(width: 300, height: 400)
}
