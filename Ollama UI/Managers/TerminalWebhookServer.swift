//
//  TerminalWebhookServer.swift
//  Ollama UI
//
//  Created by Claude on 1/30/26.
//

import Foundation
import Network

@MainActor
class TerminalWebhookServer: ObservableObject {
    static let shared = TerminalWebhookServer()

    @Published var isRunning: Bool = false
    @Published var serverPort: UInt16 = 8080
    @Published var latestOutput: TerminalOutput?

    private var listener: NWListener?
    private var connections: [NWConnection] = []

    // Output storage keyed by command ID
    private var outputStore: [String: TerminalOutput] = [:]
    private let outputLock = NSLock()

    private init() {}

    // MARK: - Server Control

    func startServer(port: UInt16 = 8080) async throws {
        guard !isRunning else { return }

        let parameters = NWParameters.tcp
        parameters.allowFastOpen = true

        listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port)!)

        listener?.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                self?.handleStateChange(state)
            }
        }

        listener?.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                self?.handleNewConnection(connection)
            }
        }

        listener?.start(queue: DispatchQueue.main)
        serverPort = port

        print("🌐 Webhook server started on port \(port)")
    }

    func stopServer() {
        listener?.cancel()
        listener = nil
        connections.forEach { $0.cancel() }
        connections.removeAll()
        isRunning = false
        print("🌐 Webhook server stopped")
    }

    // MARK: - State Handling

    private func handleStateChange(_ state: NWListener.State) {
        switch state {
        case .ready:
            isRunning = true
            print("🌐 Server ready")

        case .failed(let error):
            print("❌ Server failed: \(error)")
            stopServer()

        default:
            break
        }
    }

    // MARK: - Connection Handling

    private func handleNewConnection(_ connection: NWConnection) {
        connections.append(connection)

        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                self?.handleConnectionState(connection, state: state)
            }
        }

        connection.start(queue: DispatchQueue.main)
    }

    private func handleConnectionState(_ connection: NWConnection, state: NWConnection.State) {
        switch state {
        case .ready:
            receive(on: connection)

        case .failed(let error):
            print("❌ Connection failed: \(error)")
            connections.removeAll { $0 === connection }

        case .waiting:
            break

        default:
            break
        }
    }

    // MARK: - Request/Response

    // Accumulated data for chunked receives
    private var connectionBuffers: [ObjectIdentifier: Data] = [:]
    private let bufferLock = NSLock()

    private nonisolated func receive(on connection: NWConnection) {
        // Increased buffer size to 1MB to handle larger payloads
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1_048_576) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }

            if let data = data, !data.isEmpty {
                // Accumulate data for chunked receives
                let connectionId = ObjectIdentifier(connection)
                self.bufferLock.lock()
                if var existingData = self.connectionBuffers[connectionId] {
                    existingData.append(data)
                    self.connectionBuffers[connectionId] = existingData
                } else {
                    self.connectionBuffers[connectionId] = data
                }
                let accumulatedData = self.connectionBuffers[connectionId]!
                self.bufferLock.unlock()

                // Check if we have a complete HTTP request (ends with double CRLF and body)
                if let requestString = String(data: accumulatedData, encoding: .utf8),
                   self.isCompleteHTTPRequest(requestString) {
                    // Clear buffer and process
                    self.bufferLock.lock()
                    self.connectionBuffers.removeValue(forKey: connectionId)
                    self.bufferLock.unlock()

                    Task { @MainActor in
                        self.handleRequest(data: accumulatedData, connection: connection)
                    }
                    return
                }
            }

            if let error = error {
                print("❌ Receive error: \(error)")
                // Clean up buffer on error
                let connectionId = ObjectIdentifier(connection)
                self.bufferLock.lock()
                self.connectionBuffers.removeValue(forKey: connectionId)
                self.bufferLock.unlock()
                return
            }

            if !isComplete {
                self.receive(on: connection)
            } else {
                // Connection complete - process any remaining data
                let connectionId = ObjectIdentifier(connection)
                self.bufferLock.lock()
                let finalData = self.connectionBuffers.removeValue(forKey: connectionId)
                self.bufferLock.unlock()

                if let finalData = finalData, !finalData.isEmpty {
                    Task { @MainActor in
                        self.handleRequest(data: finalData, connection: connection)
                    }
                }
            }
        }
    }

    private nonisolated func isCompleteHTTPRequest(_ request: String) -> Bool {
        // Check for header/body separator
        guard let headerEndRange = request.range(of: "\r\n\r\n") else {
            return false
        }

        // Check Content-Length if present
        let headerPart = String(request[..<headerEndRange.lowerBound])
        let bodyPart = String(request[headerEndRange.upperBound...])

        if let contentLengthRange = headerPart.range(of: "Content-Length: ", options: .caseInsensitive) {
            let afterContentLength = headerPart[contentLengthRange.upperBound...]
            if let endOfLine = afterContentLength.firstIndex(of: "\r") ?? afterContentLength.firstIndex(of: "\n") {
                let lengthString = String(afterContentLength[..<endOfLine])
                if let expectedLength = Int(lengthString.trimmingCharacters(in: .whitespaces)) {
                    return bodyPart.utf8.count >= expectedLength
                }
            }
        }

        // No Content-Length header - assume complete if we have body separator
        return true
    }

    private func handleRequest(data: Data, connection: NWConnection) {
        guard let requestString = String(data: data, encoding: .utf8) else {
            sendResponse(connection: connection, statusCode: 400, body: "Invalid request")
            return
        }

        // Parse HTTP request
        let lines = requestString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendResponse(connection: connection, statusCode: 400, body: "Bad request")
            return
        }

        let parts = requestLine.components(separatedBy: " ")
        guard parts.count >= 2 else {
            sendResponse(connection: connection, statusCode: 400, body: "Bad request")
            return
        }

        let method = parts[0]
        let path = parts[1]

        // Get body if present
        var body = ""
        if let bodyStart = requestString.range(of: "\r\n\r\n") {
            body = String(requestString[bodyStart.upperBound...])
        }

        // Handle routes
        handleRoute(method: method, path: path, body: body, connection: connection)
    }

    private func handleRoute(method: String, path: String, body: String, connection: NWConnection) {
        switch (method, path) {
        case ("GET", "/health"):
            sendResponse(connection: connection, statusCode: 200, body: "{\"status\":\"ok\"}")

        case ("GET", "/api/output"):
            // Get latest output
            if let output = latestOutput {
                let json = """
                {
                    "command": "\(output.command)",
                    "output": \(escapeJSON(output.output)),
                    "timestamp": \(output.timestamp.timeIntervalSince1970),
                    "exitCode": \(output.exitCode ?? 0)
                }
                """
                sendResponse(connection: connection, statusCode: 200, body: json, contentType: "application/json")
            } else {
                sendResponse(connection: connection, statusCode: 404, body: "{\"error\":\"No output available\"}", contentType: "application/json")
            }

        case ("POST", "/api/output"):
            // Receive output from Claude hook
            if let hookData = parseJSON(body) {
                handleWebhookOutput(hookData, connection: connection)
            } else {
                sendResponse(connection: connection, statusCode: 400, body: "{\"error\":\"Invalid JSON\"}", contentType: "application/json")
            }

        // MARK: - Claude Code Integration Endpoints

        case ("POST", "/api/claude/stop"):
            // Claude Code Stop hook - fires when Claude finishes and is ready for next input
            if let hookData = parseJSON(body) {
                handleClaudeCodeStop(hookData, connection: connection)
            } else {
                sendResponse(connection: connection, statusCode: 400, body: "{\"error\":\"Invalid JSON\"}", contentType: "application/json")
            }

        case ("POST", "/api/claude/session-start"):
            // Claude Code session started
            if let hookData = parseJSON(body) {
                handleClaudeCodeSessionStart(hookData, connection: connection)
            } else {
                sendResponse(connection: connection, statusCode: 400, body: "{\"error\":\"Invalid JSON\"}", contentType: "application/json")
            }

        case ("POST", "/api/claude/session-end"):
            // Claude Code session ended
            if let hookData = parseJSON(body) {
                handleClaudeCodeSessionEnd(hookData, connection: connection)
            } else {
                sendResponse(connection: connection, statusCode: 400, body: "{\"error\":\"Invalid JSON\"}", contentType: "application/json")
            }

        case ("POST", "/api/claude/tool"):
            // Claude Code tool execution completed
            if let hookData = parseJSON(body) {
                handleClaudeCodeTool(hookData, connection: connection)
            } else {
                sendResponse(connection: connection, statusCode: 400, body: "{\"error\":\"Invalid JSON\"}", contentType: "application/json")
            }

        case ("POST", "/api/claude/context"):
            // Full conversation context from Claude Code
            if let hookData = parseJSON(body) {
                handleClaudeCodeContext(hookData, connection: connection)
            } else {
                sendResponse(connection: connection, statusCode: 400, body: "{\"error\":\"Invalid JSON\"}", contentType: "application/json")
            }

        default:
            sendResponse(connection: connection, statusCode: 404, body: "Not found")
        }
    }

    private func handleWebhookOutput(_ data: [String: Any], connection: NWConnection) {
        guard let command = data["command"] as? String,
              let output = data["output"] as? String else {
            sendResponse(connection: connection, statusCode: 400, body: "{\"error\":\"Missing command or output\"}", contentType: "application/json")
            return
        }

        let exitCode = data["exitCode"] as? Int
        let timestamp = Date()

        let terminalOutput = TerminalOutput(
            command: command,
            output: output,
            timestamp: timestamp,
            exitCode: exitCode
        )

        latestOutput = terminalOutput

        // Post notification
        NotificationCenter.default.post(
            name: .terminalOutputReceived,
            object: nil,
            userInfo: ["output": terminalOutput]
        )

        sendResponse(connection: connection, statusCode: 200, body: "{\"status\":\"received\"}", contentType: "application/json")
        print("📥 Received output via webhook for command: \(command.prefix(50))...")
    }

    // MARK: - Claude Code Hook Handlers

    /// Stores the latest Claude Code completion event
    @Published var latestClaudeCompletion: ClaudeCodeEvent?

    private func handleClaudeCodeStop(_ data: [String: Any], connection: NWConnection) {
        let sessionId = data["session_id"] as? String ?? "unknown"
        let transcriptPath = data["transcript_path"] as? String
        let cwd = data["cwd"] as? String
        let stopReason = data["stop_reason"] as? String ?? "completed"

        let event = ClaudeCodeEvent(
            type: .stop,
            sessionId: sessionId,
            transcriptPath: transcriptPath,
            cwd: cwd,
            stopReason: stopReason,
            timestamp: Date()
        )

        latestClaudeCompletion = event

        // Post notification for observers
        NotificationCenter.default.post(
            name: .claudeCodeCompleted,
            object: nil,
            userInfo: [
                "event": event,
                "session_id": sessionId,
                "stop_reason": stopReason
            ]
        )

        sendResponse(connection: connection, statusCode: 200, body: "{\"status\":\"received\",\"event\":\"stop\"}", contentType: "application/json")
        print("🤖 Claude Code STOP received - session: \(sessionId), reason: \(stopReason)")
    }

    private func handleClaudeCodeSessionStart(_ data: [String: Any], connection: NWConnection) {
        let sessionId = data["session_id"] as? String ?? "unknown"
        let cwd = data["cwd"] as? String

        let event = ClaudeCodeEvent(
            type: .sessionStart,
            sessionId: sessionId,
            cwd: cwd,
            timestamp: Date()
        )

        NotificationCenter.default.post(
            name: .claudeCodeStarted,
            object: nil,
            userInfo: [
                "event": event,
                "session_id": sessionId
            ]
        )

        sendResponse(connection: connection, statusCode: 200, body: "{\"status\":\"received\",\"event\":\"session_start\"}", contentType: "application/json")
        print("🤖 Claude Code SESSION START - session: \(sessionId)")
    }

    private func handleClaudeCodeSessionEnd(_ data: [String: Any], connection: NWConnection) {
        let sessionId = data["session_id"] as? String ?? "unknown"
        let reason = data["reason"] as? String ?? "unknown"

        let event = ClaudeCodeEvent(
            type: .sessionEnd,
            sessionId: sessionId,
            stopReason: reason,
            timestamp: Date()
        )

        NotificationCenter.default.post(
            name: Notification.Name("claudeCodeSessionEnded"),
            object: nil,
            userInfo: [
                "event": event,
                "session_id": sessionId,
                "reason": reason
            ]
        )

        sendResponse(connection: connection, statusCode: 200, body: "{\"status\":\"received\",\"event\":\"session_end\"}", contentType: "application/json")
        print("🤖 Claude Code SESSION END - session: \(sessionId), reason: \(reason)")
    }

    private func handleClaudeCodeTool(_ data: [String: Any], connection: NWConnection) {
        let sessionId = data["session_id"] as? String ?? "unknown"
        let toolName = data["tool_name"] as? String ?? "unknown"
        let toolInput = data["tool_input"] as? [String: Any]
        let toolOutput = data["tool_output"] as? String

        let event = ClaudeCodeEvent(
            type: .toolUse,
            sessionId: sessionId,
            toolName: toolName,
            toolInput: toolInput,
            toolOutput: toolOutput,
            timestamp: Date()
        )

        NotificationCenter.default.post(
            name: Notification.Name("claudeCodeToolUsed"),
            object: nil,
            userInfo: [
                "event": event,
                "session_id": sessionId,
                "tool_name": toolName
            ]
        )

        sendResponse(connection: connection, statusCode: 200, body: "{\"status\":\"received\",\"event\":\"tool_use\"}", contentType: "application/json")
        print("🤖 Claude Code TOOL - session: \(sessionId), tool: \(toolName)")
    }

    /// Stores the latest full context from Claude Code
    @Published var latestClaudeContext: ClaudeCodeContext?

    private func handleClaudeCodeContext(_ data: [String: Any], connection: NWConnection) {
        let sessionId = data["session_id"] as? String ?? "unknown"
        let cwd = data["cwd"] as? String
        let tty = data["tty"] as? String  // Terminal tab identifier
        let transcriptPath = data["transcript_path"] as? String  // For file watcher streaming
        let lastResponse = data["last_response"] as? String ?? ""
        let messageCount = data["message_count"] as? Int ?? 0
        let stopReason = data["stop_reason"] as? String ?? "completed"

        print("📥 Received context: session=\(sessionId.prefix(8))..., tty=\(tty ?? "nil"), transcript=\(transcriptPath?.suffix(30) ?? "nil")")

        // Register session with organizer (includes tty)
        Task { @MainActor in
            SessionOrganizer.shared.registerSession(sessionId: sessionId, cwd: cwd, tty: tty)
        }

        // Parse messages array
        let messages = data["messages"] as? [[String: Any]] ?? []

        // Parse tool calls
        let toolCallsRaw = data["tool_calls"] as? [[String: Any]] ?? []
        let toolCalls = toolCallsRaw.map { tc -> ClaudeCodeContext.ToolCallInfo in
            ClaudeCodeContext.ToolCallInfo(
                tool: tc["tool"] as? String ?? "unknown",
                input: tc["input"] as? [String: Any] ?? [:]
            )
        }

        let context = ClaudeCodeContext(
            sessionId: sessionId,
            cwd: cwd,
            tty: tty,
            transcriptPath: transcriptPath,
            messages: messages,
            lastResponse: lastResponse,
            toolCalls: toolCalls,
            messageCount: messageCount,
            stopReason: stopReason,
            timestamp: Date()
        )

        latestClaudeContext = context

        // Post notification with full context
        NotificationCenter.default.post(
            name: .claudeCodeContextReceived,
            object: nil,
            userInfo: [
                "context": context,
                "session_id": sessionId,
                "last_response": lastResponse,
                "message_count": messageCount
            ]
        )

        // Also trigger the completion notification
        let completionEvent = ClaudeCodeEvent(
            type: .stop,
            sessionId: sessionId,
            cwd: cwd,
            stopReason: stopReason,
            timestamp: Date()
        )

        latestClaudeCompletion = completionEvent

        NotificationCenter.default.post(
            name: .claudeCodeCompleted,
            object: nil,
            userInfo: [
                "event": completionEvent,
                "context": context,
                "session_id": sessionId
            ]
        )

        sendResponse(connection: connection, statusCode: 200, body: "{\"status\":\"received\",\"event\":\"context\",\"message_count\":\(messageCount)}", contentType: "application/json")
        print("🤖 Claude Code CONTEXT received - session: \(sessionId), messages: \(messageCount), last response: \(lastResponse.prefix(50))...")
    }

    // MARK: - Response

    private nonisolated func sendResponse(connection: NWConnection, statusCode: Int, body: String, contentType: String = "text/plain") {
        let status = HTTPStatusCodes[statusCode] ?? "Unknown"

        let response = """
        HTTP/1.1 \(statusCode) \(status)\r
        Content-Type: \(contentType)\r
        Content-Length: \(body.utf8.count)\r
        Connection: close\r
        \r
        \(body)
        """

        guard let responseData = response.data(using: .utf8) else { return }

        connection.send(content: responseData, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    // MARK: - Helpers

    private func escapeJSON(_ string: String) -> String {
        let escaped = string
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
        return "\"\(escaped)\""
    }

    private func parseJSON(_ string: String) -> [String: Any]? {
        guard let data = string.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private nonisolated let HTTPStatusCodes: [Int: String] = [
        200: "OK",
        400: "Bad Request",
        404: "Not Found",
        500: "Internal Server Error"
    ]
}

// MARK: - Notification

extension Notification.Name {
    static let terminalOutputReceived = Notification.Name("terminalOutputReceived")
    static let claudeCodeCompleted = Notification.Name("claudeCodeCompleted")
    static let claudeCodeStarted = Notification.Name("claudeCodeStarted")
    static let claudeCodeContextReceived = Notification.Name("claudeCodeContextReceived")
}

// MARK: - Models

struct TerminalOutput: Identifiable {
    let id = UUID()
    let command: String
    let output: String
    let timestamp: Date
    let exitCode: Int?
}

/// Event received from Claude Code hooks
struct ClaudeCodeEvent: Identifiable {
    let id = UUID()
    let type: EventType
    let sessionId: String
    let transcriptPath: String?
    let cwd: String?
    let stopReason: String?
    let toolName: String?
    let toolInput: [String: Any]?
    let toolOutput: String?
    let timestamp: Date

    enum EventType: String {
        case stop = "stop"
        case sessionStart = "session_start"
        case sessionEnd = "session_end"
        case toolUse = "tool_use"
    }

    init(
        type: EventType,
        sessionId: String,
        transcriptPath: String? = nil,
        cwd: String? = nil,
        stopReason: String? = nil,
        toolName: String? = nil,
        toolInput: [String: Any]? = nil,
        toolOutput: String? = nil,
        timestamp: Date = Date()
    ) {
        self.type = type
        self.sessionId = sessionId
        self.transcriptPath = transcriptPath
        self.cwd = cwd
        self.stopReason = stopReason
        self.toolName = toolName
        self.toolInput = toolInput
        self.toolOutput = toolOutput
        self.timestamp = timestamp
    }
}

/// Full conversation context received from Claude Code
struct ClaudeCodeContext: Identifiable {
    let id = UUID()
    let sessionId: String
    let cwd: String?
    let tty: String?  // Terminal tab identifier (e.g., /dev/ttys001)
    let transcriptPath: String?  // Path to JSONL transcript for streaming
    let messages: [[String: Any]]
    let lastResponse: String
    let toolCalls: [ToolCallInfo]
    let messageCount: Int
    let stopReason: String
    let timestamp: Date

    struct ToolCallInfo {
        let tool: String
        let input: [String: Any]
    }

    /// Extract the last N messages from the conversation
    func lastMessages(_ count: Int) -> [[String: Any]] {
        Array(messages.suffix(count))
    }

    /// Get all assistant responses as strings
    var assistantResponses: [String] {
        messages.compactMap { msg -> String? in
            guard msg["type"] as? String == "assistant" || msg["role"] as? String == "assistant" else {
                return nil
            }
            if let content = msg["content"] as? String {
                return content
            }
            if let contentArray = msg["content"] as? [[String: Any]] {
                let texts = contentArray.compactMap { $0["text"] as? String }
                return texts.joined(separator: "\n")
            }
            return nil
        }
    }

    /// Get all user messages as strings
    var userMessages: [String] {
        messages.compactMap { msg -> String? in
            guard msg["type"] as? String == "human" || msg["role"] as? String == "user" else {
                return nil
            }
            if let content = msg["content"] as? String {
                return content
            }
            return nil
        }
    }
}
