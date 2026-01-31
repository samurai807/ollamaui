//
//  AgentScheduler.swift
//  Ollama UI
//
//  Executes agent task nodes in parallel with dependency tracking
//

import Foundation

struct AgentTaskNode: Identifiable {
    let id: UUID
    let toolName: String
    let arguments: [String: Any]
    let dependencies: [UUID]

    init(id: UUID = UUID(), toolName: String, arguments: [String: Any], dependencies: [UUID] = []) {
        self.id = id
        self.toolName = toolName
        self.arguments = arguments
        self.dependencies = dependencies
    }

    func toParsedToolCall() -> ParsedToolCall {
        ParsedToolCall(tool: toolName, arguments: arguments)
    }
}

enum AgentTaskNodeStatus {
    case pending
    case running
    case completed(ToolCallRecord)
    case failed(String)
}

final class AgentScheduler {
    private let maxConcurrency: Int

    init(maxConcurrency: Int = 4) {
        self.maxConcurrency = max(1, maxConcurrency)
    }

    func execute(
        nodes: [AgentTaskNode],
        progress: (@MainActor (AgentTaskNode, AgentTaskNodeStatus) -> Void)? = nil,
        executor: @escaping (AgentTaskNode) async -> ToolCallRecord
    ) async -> [ToolCallRecord] {
        guard !nodes.isEmpty else { return [] }

        let semaphore = AsyncSemaphore(value: maxConcurrency)
        let nodeMap = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        var cache: [UUID: Task<ToolCallRecord, Never>] = [:]

        func run(for node: AgentTaskNode) -> Task<ToolCallRecord, Never> {
            if let existing = cache[node.id] {
                return existing
            }

            let task = Task {
                for dep in node.dependencies {
                    if let depNode = nodeMap[dep] {
                        _ = await run(for: depNode).value
                    }
                }

                await semaphore.acquire()
                await MainActor.run {
                    progress?(node, .running)
                }

                let record = await executor(node)

                await semaphore.release()
                await MainActor.run {
                    progress?(node, .completed(record))
                }

                return record
            }

            cache[node.id] = task
            return task
        }

        var results: [ToolCallRecord] = []
        for node in nodes {
            let record = await run(for: node).value
            results.append(record)
        }
        return results
    }
}
