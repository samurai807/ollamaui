//
//  TodoTool.swift
//  Ollama UI
//
//  Manus-style todo list management tool for tracking agent tasks
//

import Foundation

/// Tool for managing a todo list within the agent session
struct TodoTool: AgentTool {
    // MARK: - Tool Definition

    static var name: String { "todo" }

    static var description: String {
        """
        Manage a todo list for tracking tasks. Supports operations: add, update, complete, remove, list.
        Todos are stored in the session's plan/todo.md file in Markdown checkbox format.
        """
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "operation",
                type: .string,
                description: "Operation to perform: add, update, complete, remove, list",
                required: true,
                allowedValues: [
                    AnyCodableValue("add"),
                    AnyCodableValue("update"),
                    AnyCodableValue("complete"),
                    AnyCodableValue("remove"),
                    AnyCodableValue("list")
                ]
            ),
            ToolParameter(
                name: "content",
                type: .string,
                description: "Todo item content (required for add/update)",
                required: false
            ),
            ToolParameter(
                name: "id",
                type: .int,
                description: "Todo item ID (1-indexed, required for update/complete/remove)",
                required: false
            ),
            ToolParameter(
                name: "priority",
                type: .string,
                description: "Priority level: high, medium, low",
                required: false,
                defaultValue: AnyCodableValue("medium"),
                allowedValues: [
                    AnyCodableValue("high"),
                    AnyCodableValue("medium"),
                    AnyCodableValue("low")
                ]
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Add a new todo",
                arguments: [
                    "operation": AnyCodableValue("add"),
                    "content": AnyCodableValue("Implement user authentication"),
                    "priority": AnyCodableValue("high")
                ],
                expectedOutput: "Added todo #1: [high] Implement user authentication"
            ),
            ToolExample(
                description: "List all todos",
                arguments: ["operation": AnyCodableValue("list")],
                expectedOutput: "## Todo List\n- [ ] [high] #1 Implement user authentication\n- [x] [medium] #2 Set up project structure"
            ),
            ToolExample(
                description: "Complete a todo",
                arguments: [
                    "operation": AnyCodableValue("complete"),
                    "id": AnyCodableValue(1)
                ],
                expectedOutput: "Completed todo #1: Implement user authentication"
            ),
            ToolExample(
                description: "Remove a todo",
                arguments: [
                    "operation": AnyCodableValue("remove"),
                    "id": AnyCodableValue(2)
                ],
                expectedOutput: "Removed todo #2"
            )
        ]
    }

    // MARK: - Execution

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let startTime = Date()

        guard let operation = arguments["operation"] as? String else {
            throw ToolError.missingRequiredArgument("operation")
        }

        // Get todo file path
        guard let todoPath = await MainActor.run(body: { getTodoFilePath(dockerManager: dockerManager) }) else {
            return ToolResult.failure(error: "Workspace not configured. Enable Agent Mode first.")
        }

        switch operation {
        case "add":
            return await addTodo(arguments: arguments, todoPath: todoPath, startTime: startTime)
        case "update":
            return await updateTodo(arguments: arguments, todoPath: todoPath, startTime: startTime)
        case "complete":
            return await completeTodo(arguments: arguments, todoPath: todoPath, startTime: startTime)
        case "remove":
            return await removeTodo(arguments: arguments, todoPath: todoPath, startTime: startTime)
        case "list":
            return await listTodos(todoPath: todoPath, startTime: startTime)
        default:
            return ToolResult.failure(error: "Unknown operation: \(operation). Use: add, update, complete, remove, list")
        }
    }

    // MARK: - Operations

    private func addTodo(arguments: [String: Any], todoPath: String, startTime: Date) async -> ToolResult {
        guard let content = arguments["content"] as? String, !content.isEmpty else {
            return ToolResult.failure(error: "Missing required argument 'content' for add operation")
        }

        let priority = (arguments["priority"] as? String) ?? "medium"

        do {
            var todos = try loadTodos(from: todoPath)
            let id = (todos.map { $0.id }.max() ?? 0) + 1
            let newTodo = TodoItem(id: id, content: content, completed: false, priority: priority)
            todos.append(newTodo)
            try saveTodos(todos, to: todoPath)

            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.success(
                output: "Added todo #\(id): [\(priority)] \(content)",
                executionTime: executionTime,
                metadata: [
                    "id": AnyCodableValue(id),
                    "priority": AnyCodableValue(priority),
                    "total_todos": AnyCodableValue(todos.count)
                ]
            )
        } catch {
            return ToolResult.failure(from: error, executionTime: Date().timeIntervalSince(startTime))
        }
    }

    private func updateTodo(arguments: [String: Any], todoPath: String, startTime: Date) async -> ToolResult {
        guard let id = arguments["id"] as? Int else {
            return ToolResult.failure(error: "Missing required argument 'id' for update operation")
        }
        guard let content = arguments["content"] as? String, !content.isEmpty else {
            return ToolResult.failure(error: "Missing required argument 'content' for update operation")
        }

        do {
            var todos = try loadTodos(from: todoPath)
            guard let index = todos.firstIndex(where: { $0.id == id }) else {
                return ToolResult.failure(error: "Todo #\(id) not found")
            }

            let priority = (arguments["priority"] as? String) ?? todos[index].priority
            todos[index].content = content
            todos[index].priority = priority
            try saveTodos(todos, to: todoPath)

            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.success(
                output: "Updated todo #\(id): [\(priority)] \(content)",
                executionTime: executionTime
            )
        } catch {
            return ToolResult.failure(from: error, executionTime: Date().timeIntervalSince(startTime))
        }
    }

    private func completeTodo(arguments: [String: Any], todoPath: String, startTime: Date) async -> ToolResult {
        guard let id = arguments["id"] as? Int else {
            return ToolResult.failure(error: "Missing required argument 'id' for complete operation")
        }

        do {
            var todos = try loadTodos(from: todoPath)
            guard let index = todos.firstIndex(where: { $0.id == id }) else {
                return ToolResult.failure(error: "Todo #\(id) not found")
            }

            todos[index].completed = true
            try saveTodos(todos, to: todoPath)

            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.success(
                output: "Completed todo #\(id): \(todos[index].content)",
                executionTime: executionTime,
                metadata: [
                    "completed_count": AnyCodableValue(todos.filter { $0.completed }.count),
                    "total_count": AnyCodableValue(todos.count)
                ]
            )
        } catch {
            return ToolResult.failure(from: error, executionTime: Date().timeIntervalSince(startTime))
        }
    }

    private func removeTodo(arguments: [String: Any], todoPath: String, startTime: Date) async -> ToolResult {
        guard let id = arguments["id"] as? Int else {
            return ToolResult.failure(error: "Missing required argument 'id' for remove operation")
        }

        do {
            var todos = try loadTodos(from: todoPath)
            guard let index = todos.firstIndex(where: { $0.id == id }) else {
                return ToolResult.failure(error: "Todo #\(id) not found")
            }

            let removed = todos.remove(at: index)
            try saveTodos(todos, to: todoPath)

            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.success(
                output: "Removed todo #\(id): \(removed.content)",
                executionTime: executionTime,
                metadata: ["remaining_count": AnyCodableValue(todos.count)]
            )
        } catch {
            return ToolResult.failure(from: error, executionTime: Date().timeIntervalSince(startTime))
        }
    }

    private func listTodos(todoPath: String, startTime: Date) async -> ToolResult {
        do {
            let todos = try loadTodos(from: todoPath)

            if todos.isEmpty {
                let executionTime = Date().timeIntervalSince(startTime)
                return ToolResult.success(
                    output: "## Todo List\n\n(No todos yet. Use `add` to create one.)",
                    executionTime: executionTime
                )
            }

            var output = "## Todo List\n\n"
            let completed = todos.filter { $0.completed }
            let pending = todos.filter { !$0.completed }

            // Sort by priority then ID
            let priorityOrder = ["high": 0, "medium": 1, "low": 2]
            let sortedPending = pending.sorted {
                let p1 = priorityOrder[$0.priority] ?? 1
                let p2 = priorityOrder[$1.priority] ?? 1
                return p1 != p2 ? p1 < p2 : $0.id < $1.id
            }

            if !sortedPending.isEmpty {
                output += "### Pending (\(sortedPending.count))\n"
                for todo in sortedPending {
                    output += "- [ ] [\(todo.priority)] #\(todo.id) \(todo.content)\n"
                }
                output += "\n"
            }

            if !completed.isEmpty {
                output += "### Completed (\(completed.count))\n"
                for todo in completed {
                    output += "- [x] [\(todo.priority)] #\(todo.id) \(todo.content)\n"
                }
            }

            let executionTime = Date().timeIntervalSince(startTime)
            return ToolResult.success(
                output: output,
                executionTime: executionTime,
                metadata: [
                    "total_count": AnyCodableValue(todos.count),
                    "completed_count": AnyCodableValue(completed.count),
                    "pending_count": AnyCodableValue(pending.count)
                ]
            )
        } catch {
            return ToolResult.failure(from: error, executionTime: Date().timeIntervalSince(startTime))
        }
    }

    // MARK: - File Helpers

    @MainActor
    private func getTodoFilePath(dockerManager: DockerManager) -> String? {
        guard let hostPath = dockerManager.workspaceHostPath else { return nil }

        // Use session relative path if available, otherwise use workspace root
        if let sessionPath = dockerManager.sessionRelativePath {
            return "\(hostPath)/\(sessionPath)/plan/todo.md"
        }
        return "\(hostPath)/todo.md"
    }

    private func loadTodos(from path: String) throws -> [TodoItem] {
        let fileManager = FileManager.default

        // Create parent directories if needed
        let parentDir = (path as NSString).deletingLastPathComponent
        if !fileManager.fileExists(atPath: parentDir) {
            try fileManager.createDirectory(atPath: parentDir, withIntermediateDirectories: true)
        }

        // Return empty array if file doesn't exist
        guard fileManager.fileExists(atPath: path) else {
            return []
        }

        let content = try String(contentsOfFile: path, encoding: .utf8)
        return parseTodos(from: content)
    }

    private func saveTodos(_ todos: [TodoItem], to path: String) throws {
        let content = formatTodos(todos)
        try content.write(toFile: path, atomically: true, encoding: .utf8)
    }

    private func parseTodos(from content: String) -> [TodoItem] {
        var todos: [TodoItem] = []
        let lines = content.components(separatedBy: .newlines)

        // Pattern: - [ ] [priority] #id content  OR  - [x] [priority] #id content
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

                    todos.append(TodoItem(id: id, content: content, completed: completed, priority: priority))
                }
            }
        }

        return todos
    }

    private func formatTodos(_ todos: [TodoItem]) -> String {
        var output = "# Todo List\n\n"
        output += "_Generated by Ollama UI Agent_\n\n"

        let completed = todos.filter { $0.completed }
        let pending = todos.filter { !$0.completed }

        // Sort by priority then ID
        let priorityOrder = ["high": 0, "medium": 1, "low": 2]
        let sortedPending = pending.sorted {
            let p1 = priorityOrder[$0.priority] ?? 1
            let p2 = priorityOrder[$1.priority] ?? 1
            return p1 != p2 ? p1 < p2 : $0.id < $1.id
        }

        if !sortedPending.isEmpty {
            output += "## Pending\n\n"
            for todo in sortedPending {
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
}

// MARK: - Todo Item Model

private struct TodoItem {
    var id: Int
    var content: String
    var completed: Bool
    var priority: String
}
