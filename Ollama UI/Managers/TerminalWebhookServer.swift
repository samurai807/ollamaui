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

    // Debug: Store raw hook messages for inspection
    @Published var hookMessages: [HookMessage] = []
    private let maxHookMessages = 100  // Keep last 100 messages

    private var listener: NWListener?
    private var connections: [NWConnection] = []

    // Output storage keyed by command ID
    private var outputStore: [String: TerminalOutput] = [:]
    private let outputLock = NSLock()

    // Session context cache - stores context by session ID for stop hook enrichment
    private var sessionContextCache: [String: ClaudeCodeContext] = [:]
    private let contextCacheLock = NSLock()

    private init() {}

    // MARK: - Hook Message Recording

    /// Record a raw hook message for debugging
    private func recordHookMessage(endpoint: String, rawData: [String: Any], processedSummary: String) {
        let message = HookMessage(
            endpoint: endpoint,
            rawData: rawData,
            processedSummary: processedSummary,
            timestamp: Date()
        )

        hookMessages.insert(message, at: 0)

        // Trim to max size
        if hookMessages.count > maxHookMessages {
            hookMessages = Array(hookMessages.prefix(maxHookMessages))
        }
    }

    /// Clear all recorded hook messages
    func clearHookMessages() {
        hookMessages.removeAll()
    }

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

        // Try to get enriched context
        var enrichedContext: ClaudeCodeContext? = nil

        // 1. Check cache first (context hook may have fired before stop)
        contextCacheLock.lock()
        enrichedContext = sessionContextCache[sessionId]
        contextCacheLock.unlock()

        // 2. Fallback: parse transcript if no cached context
        if enrichedContext == nil, let path = transcriptPath {
            enrichedContext = parseTranscript(at: path, sessionId: sessionId, cwd: cwd, stopReason: stopReason)
        }

        let event = ClaudeCodeEvent(
            type: .stop,
            sessionId: sessionId,
            transcriptPath: transcriptPath,
            cwd: cwd,
            stopReason: stopReason,
            lastResponse: enrichedContext?.lastResponse,
            messageCount: enrichedContext?.messageCount,
            timestamp: Date()
        )

        latestClaudeCompletion = event

        // Update latestClaudeContext if we have enriched data
        if let ctx = enrichedContext {
            latestClaudeContext = ctx
        }

        // Post notification for observers with enriched context
        NotificationCenter.default.post(
            name: .claudeCodeCompleted,
            object: nil,
            userInfo: [
                "event": event,
                "session_id": sessionId,
                "stop_reason": stopReason,
                "context": enrichedContext as Any,
                "last_response": enrichedContext?.lastResponse ?? "",
                "message_count": enrichedContext?.messageCount ?? 0
            ]
        )

        let contextStatus = enrichedContext != nil ? "with context (\(enrichedContext!.messageCount) msgs)" : "no context"

        // Record hook message for debugging
        recordHookMessage(
            endpoint: "/api/claude/stop",
            rawData: data,
            processedSummary: "session: \(sessionId.prefix(8))..., reason: \(stopReason), \(contextStatus)"
        )

        sendResponse(connection: connection, statusCode: 200, body: "{\"status\":\"received\",\"event\":\"stop\",\"enriched\":\(enrichedContext != nil)}", contentType: "application/json")
        print("🤖 Claude Code STOP received - session: \(sessionId), reason: \(stopReason), \(contextStatus)")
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

        // Record hook message for debugging
        recordHookMessage(
            endpoint: "/api/claude/session-start",
            rawData: data,
            processedSummary: "session: \(sessionId.prefix(8))..., cwd: \(cwd ?? "nil")"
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

        // Record hook message for debugging
        recordHookMessage(
            endpoint: "/api/claude/session-end",
            rawData: data,
            processedSummary: "session: \(sessionId.prefix(8))..., reason: \(reason)"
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

        // Record hook message for debugging
        recordHookMessage(
            endpoint: "/api/claude/tool",
            rawData: data,
            processedSummary: "session: \(sessionId.prefix(8))..., tool: \(toolName)"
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
        let terminalId = data["terminal_id"] as? String  // Terminal window number
        let tabId = data["tab_id"] as? String  // Tab index within window
        let transcriptPath = data["transcript_path"] as? String  // For file watcher streaming
        let lastResponse = data["last_response"] as? String ?? ""
        let messageCount = data["message_count"] as? Int ?? 0
        let stopReason = data["stop_reason"] as? String ?? "completed"

        print("📥 Received context: session=\(sessionId.prefix(8))..., tty=\(tty ?? "nil"), terminal=\(terminalId ?? "?"):\(tabId ?? "?"), transcript=\(transcriptPath?.suffix(30) ?? "nil")")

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

        // Process context with TTY discovery in async task
        Task { @MainActor in
            var effectiveTty = tty

            // Auto-discover TTY if not provided but cwd is available
            if (tty == nil || tty?.isEmpty == true) && cwd != nil {
                print("🔍 TTY not provided, attempting to discover from cwd...")
                if let discoveredTty = await TerminalInspector.shared.discoverTTY(forCwd: cwd) {
                    effectiveTty = discoveredTty
                    print("✅ Auto-discovered TTY: \(discoveredTty)")
                }
            }

            // Register session with organizer (includes discovered tty)
            SessionOrganizer.shared.registerSession(sessionId: sessionId, cwd: cwd, tty: effectiveTty, terminalId: terminalId, tabId: tabId)

            // Create context with discovered TTY
            let context = ClaudeCodeContext(
                sessionId: sessionId,
                cwd: cwd,
                tty: effectiveTty,
                terminalId: terminalId,
                tabId: tabId,
                transcriptPath: transcriptPath,
                messages: messages,
                lastResponse: lastResponse,
                toolCalls: toolCalls,
                messageCount: messageCount,
                stopReason: stopReason,
                timestamp: Date(),
                userContext: nil
            )

            self.latestClaudeContext = context

            // Cache context by session ID for stop hook enrichment
            self.contextCacheLock.lock()
            self.sessionContextCache[sessionId] = context
            self.contextCacheLock.unlock()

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

            self.latestClaudeCompletion = completionEvent

            NotificationCenter.default.post(
                name: .claudeCodeCompleted,
                object: nil,
                userInfo: [
                    "event": completionEvent,
                    "context": context,
                    "session_id": sessionId
                ]
            )
        }

        // Record hook message for debugging
        recordHookMessage(
            endpoint: "/api/claude/context",
            rawData: data,
            processedSummary: "session: \(sessionId.prefix(8))..., messages: \(messageCount), last_response: \(lastResponse.prefix(50))..."
        )

        sendResponse(connection: connection, statusCode: 200, body: "{\"status\":\"received\",\"event\":\"context\",\"message_count\":\(messageCount)}", contentType: "application/json")
        print("🤖 Claude Code CONTEXT received - session: \(sessionId), messages: \(messageCount), last response: \(lastResponse.prefix(50))...")
    }

    // MARK: - Transcript Parsing

    /// Parse JSONL transcript file to extract conversation context
    /// Returns ClaudeCodeContext or nil if parsing fails
    private func parseTranscript(at path: String, sessionId: String, cwd: String?, stopReason: String) -> ClaudeCodeContext? {
        guard FileManager.default.fileExists(atPath: path) else {
            print("⚠️ Transcript file not found: \(path)")
            return nil
        }

        guard let fileData = FileManager.default.contents(atPath: path),
              let content = String(data: fileData, encoding: .utf8) else {
            print("⚠️ Could not read transcript file: \(path)")
            return nil
        }

        let lines = content.components(separatedBy: .newlines).filter { !$0.isEmpty }
        var messages: [[String: Any]] = []
        var toolCalls: [ClaudeCodeContext.ToolCallInfo] = []
        var lastResponse = ""

        for line in lines {
            guard let lineData = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }

            let messageType = json["type"] as? String

            // Handle human/user messages
            if messageType == "human" || json["role"] as? String == "user" {
                messages.append(json)
            }

            // Handle assistant messages
            if messageType == "assistant" || json["role"] as? String == "assistant" {
                messages.append(json)

                // Extract response text
                if let content = json["content"] as? String {
                    lastResponse = content
                } else if let contentArray = json["content"] as? [[String: Any]] {
                    // Handle content blocks format
                    let texts = contentArray.compactMap { block -> String? in
                        if block["type"] as? String == "text" {
                            return block["text"] as? String
                        }
                        return nil
                    }
                    if !texts.isEmpty {
                        lastResponse = texts.joined(separator: "\n")
                    }

                    // Extract tool use from content blocks
                    for block in contentArray {
                        if block["type"] as? String == "tool_use",
                           let toolName = block["name"] as? String,
                           let toolInput = block["input"] as? [String: Any] {
                            toolCalls.append(ClaudeCodeContext.ToolCallInfo(tool: toolName, input: toolInput))
                        }
                    }
                }
            }

            // Handle tool_use messages
            if messageType == "tool_use" {
                if let toolName = json["name"] as? String ?? json["tool"] as? String,
                   let toolInput = json["input"] as? [String: Any] {
                    toolCalls.append(ClaudeCodeContext.ToolCallInfo(tool: toolName, input: toolInput))
                }
            }
        }

        guard !messages.isEmpty else {
            print("⚠️ No messages found in transcript: \(path)")
            return nil
        }

        print("📖 Parsed transcript: \(messages.count) messages, \(toolCalls.count) tool calls")

        return ClaudeCodeContext(
            sessionId: sessionId,
            cwd: cwd,
            tty: nil,
            terminalId: nil,
            tabId: nil,
            transcriptPath: path,
            messages: messages,
            lastResponse: lastResponse,
            toolCalls: toolCalls,
            messageCount: messages.count,
            stopReason: stopReason,
            timestamp: Date(),
            userContext: nil
        )
    }

    /// Clean up old cached sessions (older than 1 hour)
    func cleanupOldSessions() {
        let oneHourAgo = Date().addingTimeInterval(-3600)

        contextCacheLock.lock()
        let keysToRemove = sessionContextCache.filter { $0.value.timestamp < oneHourAgo }.map { $0.key }
        for key in keysToRemove {
            sessionContextCache.removeValue(forKey: key)
        }
        contextCacheLock.unlock()

        if !keysToRemove.isEmpty {
            print("🧹 Cleaned up \(keysToRemove.count) old session contexts")
        }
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
    let lastResponse: String?      // Enriched from context
    let messageCount: Int?         // Enriched from context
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
        lastResponse: String? = nil,
        messageCount: Int? = nil,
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
        self.lastResponse = lastResponse
        self.messageCount = messageCount
        self.timestamp = timestamp
    }
}

/// Full conversation context received from Claude Code
struct ClaudeCodeContext: Identifiable {
    let id = UUID()
    let sessionId: String
    let cwd: String?
    let tty: String?  // Terminal tab identifier (e.g., /dev/ttys001)
    let terminalId: String?  // Terminal window number (e.g., "1", "2")
    let tabId: String?  // Tab index within window (e.g., "1", "2", "3")
    let transcriptPath: String?  // Path to JSONL transcript for streaming
    let messages: [[String: Any]]
    let lastResponse: String
    let toolCalls: [ToolCallInfo]
    let messageCount: Int
    let stopReason: String
    let timestamp: Date
    let userContext: String?  // User-provided context for AI suggestions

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

/// Raw hook message for debugging
struct HookMessage: Identifiable, Hashable {
    let id = UUID()
    let endpoint: String
    let rawData: [String: Any]
    let processedSummary: String
    let timestamp: Date

    /// Pretty-printed JSON representation of rawData
    var prettyJSON: String {
        do {
            let jsonData = try JSONSerialization.data(withJSONObject: rawData, options: [.prettyPrinted, .sortedKeys])
            return String(data: jsonData, encoding: .utf8) ?? "Unable to format JSON"
        } catch {
            return "Error formatting JSON: \(error.localizedDescription)"
        }
    }

    /// Truncated preview of the data
    var preview: String {
        let json = prettyJSON
        if json.count > 200 {
            return String(json.prefix(200)) + "..."
        }
        return json
    }

    /// Size of rawData in bytes
    var dataSizeBytes: Int {
        do {
            let jsonData = try JSONSerialization.data(withJSONObject: rawData, options: [])
            return jsonData.count
        } catch {
            return 0
        }
    }

    /// Formatted size string (e.g., "1.2 KB", "3.5 MB")
    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(dataSizeBytes), countStyle: .file)
    }

    // MARK: - Hashable conformance

    static func == (lhs: HookMessage, rhs: HookMessage) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
