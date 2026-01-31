//
//  ClaudeCodeManager.swift
//  Ollama UI
//
//  Orchestrates Claude Code CLI integration - sending commands and
//  receiving completion notifications via hooks.
//

import Foundation
import Combine

/// Manages interaction with Claude Code CLI
@MainActor
class ClaudeCodeManager: ObservableObject {
    static let shared = ClaudeCodeManager()

    // MARK: - Published State

    @Published var isClaudeRunning: Bool = false
    @Published var currentSessionId: String?
    @Published var lastCompletionEvent: ClaudeCodeEvent?
    @Published var lastContext: ClaudeCodeContext?
    @Published var pendingInstructions: [String] = []
    @Published var executionHistory: [ClaudeExecution] = []
    @Published var conversationHistory: [ConversationMessage] = []

    // MARK: - Configuration

    /// Path to Claude Code CLI executable (auto-detected)
    var claudeExecutablePath: String = {
        let paths = [
            "\(NSHomeDirectory())/.local/bin/claude",
            "/usr/local/bin/claude",
            "/opt/homebrew/bin/claude"
        ]
        return paths.first { FileManager.default.fileExists(atPath: $0) } ?? "/usr/local/bin/claude"
    }()

    /// Working directory for Claude Code sessions
    var workingDirectory: String?

    /// Auto-continue to next instruction when Claude completes
    var autoContinue: Bool = true

    /// Delay between instructions (seconds)
    var instructionDelay: TimeInterval = 0.5

    // MARK: - Private Properties

    private var cancellables = Set<AnyCancellable>()
    private var completionContinuation: CheckedContinuation<ClaudeCodeEvent, Error>?
    private var currentProcess: Process?
    private let webhookServer = TerminalWebhookServer.shared

    // MARK: - Initialization

    private init() {
        setupNotificationObservers()
    }

    private func setupNotificationObservers() {
        // Listen for Claude Code completion events
        NotificationCenter.default.publisher(for: .claudeCodeCompleted)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                guard let self = self else { return }
                if let event = notification.userInfo?["event"] as? ClaudeCodeEvent {
                    self.handleCompletionEvent(event)
                }
                // Also capture context if available
                if let context = notification.userInfo?["context"] as? ClaudeCodeContext {
                    self.handleContextReceived(context)
                }
            }
            .store(in: &cancellables)

        // Listen for full context events
        NotificationCenter.default.publisher(for: .claudeCodeContextReceived)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                guard let self = self else { return }
                if let context = notification.userInfo?["context"] as? ClaudeCodeContext {
                    self.handleContextReceived(context)
                }
            }
            .store(in: &cancellables)

        // Listen for session start events
        NotificationCenter.default.publisher(for: .claudeCodeStarted)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                guard let self = self else { return }
                if let sessionId = notification.userInfo?["session_id"] as? String {
                    self.currentSessionId = sessionId
                    self.isClaudeRunning = true
                }
            }
            .store(in: &cancellables)
    }

    private func handleContextReceived(_ context: ClaudeCodeContext) {
        lastContext = context

        // Update conversation history from context
        conversationHistory = context.messages.compactMap { msg -> ConversationMessage? in
            let role = msg["type"] as? String ?? msg["role"] as? String ?? "unknown"
            var content = ""

            if let c = msg["content"] as? String {
                content = c
            } else if let contentArray = msg["content"] as? [[String: Any]] {
                content = contentArray.compactMap { $0["text"] as? String }.joined(separator: "\n")
            }

            guard !content.isEmpty else { return nil }

            return ConversationMessage(
                role: role == "human" ? .user : (role == "assistant" ? .assistant : .system),
                content: content,
                timestamp: Date()
            )
        }

        print("📝 Context received: \(context.messageCount) messages, last response: \(context.lastResponse.prefix(100))...")
    }

    // MARK: - Public API

    /// Execute a single instruction and wait for completion
    /// - Parameter instruction: The prompt to send to Claude Code
    /// - Returns: The completion event when Claude finishes
    func execute(_ instruction: String) async throws -> ClaudeCodeEvent {
        guard !isClaudeRunning else {
            throw ClaudeCodeError.alreadyRunning
        }

        isClaudeRunning = true

        var execution = ClaudeExecution(
            instruction: instruction,
            startTime: Date(),
            status: .running
        )
        executionHistory.append(execution)

        do {
            // Launch Claude Code with the instruction
            try await launchClaude(with: instruction)

            // Wait for completion notification
            let event = try await waitForCompletion(timeout: 300) // 5 min timeout

            // Update execution history with context
            if let index = executionHistory.firstIndex(where: { $0.id == execution.id }) {
                executionHistory[index].endTime = Date()
                executionHistory[index].status = .completed
                executionHistory[index].sessionId = event.sessionId
                executionHistory[index].lastResponse = lastContext?.lastResponse
                executionHistory[index].context = lastContext
            }

            lastCompletionEvent = event
            isClaudeRunning = false

            return event
        } catch {
            // Update execution history on failure
            if let index = executionHistory.firstIndex(where: { $0.id == execution.id }) {
                executionHistory[index].endTime = Date()
                executionHistory[index].status = .failed
                executionHistory[index].error = error.localizedDescription
            }

            isClaudeRunning = false
            throw error
        }
    }

    /// Execute an instruction and return the full context (including Claude's response)
    /// - Parameter instruction: The prompt to send to Claude Code
    /// - Returns: Tuple of completion event and full context
    func executeWithContext(_ instruction: String) async throws -> (event: ClaudeCodeEvent, context: ClaudeCodeContext?) {
        let event = try await execute(instruction)
        return (event, lastContext)
    }

    /// Get Claude's last response text
    var lastResponse: String? {
        lastContext?.lastResponse
    }

    /// Get all tool calls from the last execution
    var lastToolCalls: [ClaudeCodeContext.ToolCallInfo] {
        lastContext?.toolCalls ?? []
    }

    /// Execute multiple instructions in sequence
    /// - Parameter instructions: Array of prompts to execute
    /// - Parameter onProgress: Callback after each instruction completes
    func executeSequence(
        _ instructions: [String],
        onProgress: ((Int, ClaudeCodeEvent) -> Void)? = nil
    ) async throws {
        for (index, instruction) in instructions.enumerated() {
            let event = try await execute(instruction)
            onProgress?(index, event)

            // Wait between instructions if configured
            if instructionDelay > 0 && index < instructions.count - 1 {
                try await Task.sleep(nanoseconds: UInt64(instructionDelay * 1_000_000_000))
            }
        }
    }

    /// Continue an existing session with a new instruction
    /// - Parameter instruction: The follow-up prompt
    /// - Parameter sessionId: Optional session ID to resume (defaults to current)
    func continueSession(_ instruction: String, sessionId: String? = nil) async throws -> ClaudeCodeEvent {
        let targetSession = sessionId ?? currentSessionId

        guard let session = targetSession else {
            throw ClaudeCodeError.noActiveSession
        }

        isClaudeRunning = true

        do {
            try await launchClaude(with: instruction, resumeSession: session)
            let event = try await waitForCompletion(timeout: 300)

            lastCompletionEvent = event
            isClaudeRunning = false

            return event
        } catch {
            isClaudeRunning = false
            throw error
        }
    }

    /// Queue instructions to be executed when Claude becomes available
    func queueInstructions(_ instructions: [String]) {
        pendingInstructions.append(contentsOf: instructions)

        // Start processing if not already running
        if !isClaudeRunning && !pendingInstructions.isEmpty {
            Task {
                await processPendingInstructions()
            }
        }
    }

    /// Cancel the current Claude Code execution
    func cancel() {
        currentProcess?.terminate()
        currentProcess = nil
        isClaudeRunning = false
        completionContinuation?.resume(throwing: ClaudeCodeError.cancelled)
        completionContinuation = nil
    }

    /// Check if Claude Code CLI is installed
    func isClaudeInstalled() -> Bool {
        FileManager.default.fileExists(atPath: claudeExecutablePath)
    }

    /// Send a message to the running Claude Code session in Terminal
    /// This types the message into the active Terminal window
    func sendMessage(_ message: String) async throws {
        // Escape special characters for AppleScript
        let escapedMessage = message
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")

        // AppleScript to type text into Terminal and press Return
        let script = """
        tell application "Terminal"
            activate
            delay 0.1
            tell application "System Events"
                tell process "Terminal"
                    keystroke "\(escapedMessage)"
                    delay 0.05
                    keystroke return
                end tell
            end tell
        end tell
        """

        let appleScript = NSAppleScript(source: script)
        var errorInfo: NSDictionary?

        await MainActor.run {
            appleScript?.executeAndReturnError(&errorInfo)
        }

        if let error = errorInfo {
            let errorMessage = error[NSAppleScript.errorMessage] as? String ?? "Unknown AppleScript error"
            throw ClaudeCodeError.launchFailed(errorMessage)
        }

        print("📤 Sent message to Claude Code: \(message.prefix(50))...")
    }

    // MARK: - Private Methods

    private func launchClaude(with instruction: String, resumeSession: String? = nil) async throws {
        guard isClaudeInstalled() else {
            throw ClaudeCodeError.notInstalled
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: claudeExecutablePath)

        var arguments = ["-p", instruction]

        // Add resume flag if continuing a session
        if let sessionId = resumeSession {
            arguments.append(contentsOf: ["--resume", sessionId])
        }

        // Add working directory if set
        if let cwd = workingDirectory {
            process.currentDirectoryURL = URL(fileURLWithPath: cwd)
        }

        process.arguments = arguments

        // Capture output
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        currentProcess = process

        do {
            try process.run()
            print("🚀 Claude Code launched with instruction: \(instruction.prefix(50))...")
        } catch {
            currentProcess = nil
            throw ClaudeCodeError.launchFailed(error.localizedDescription)
        }
    }

    private func waitForCompletion(timeout: TimeInterval) async throws -> ClaudeCodeEvent {
        try await withCheckedThrowingContinuation { continuation in
            self.completionContinuation = continuation

            // Set up timeout
            Task {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))

                // If we still have a pending continuation, it timed out
                if self.completionContinuation != nil {
                    self.completionContinuation?.resume(throwing: ClaudeCodeError.timeout)
                    self.completionContinuation = nil
                    self.isClaudeRunning = false
                }
            }
        }
    }

    private func handleCompletionEvent(_ event: ClaudeCodeEvent) {
        print("✅ Claude Code completed - session: \(event.sessionId)")

        // Resume the waiting continuation
        completionContinuation?.resume(returning: event)
        completionContinuation = nil

        // Process next instruction if auto-continue is enabled
        if autoContinue && !pendingInstructions.isEmpty {
            Task {
                await processPendingInstructions()
            }
        }
    }

    private func processPendingInstructions() async {
        guard !pendingInstructions.isEmpty else { return }

        let instruction = pendingInstructions.removeFirst()

        do {
            _ = try await execute(instruction)
        } catch {
            print("❌ Failed to execute queued instruction: \(error)")
        }
    }
}

// MARK: - Supporting Types

enum ClaudeCodeError: LocalizedError {
    case notInstalled
    case alreadyRunning
    case noActiveSession
    case launchFailed(String)
    case timeout
    case cancelled
    case hookNotConfigured

    var errorDescription: String? {
        switch self {
        case .notInstalled:
            return "Claude Code CLI is not installed at the expected path"
        case .alreadyRunning:
            return "Claude Code is already running"
        case .noActiveSession:
            return "No active Claude Code session to continue"
        case .launchFailed(let reason):
            return "Failed to launch Claude Code: \(reason)"
        case .timeout:
            return "Claude Code execution timed out"
        case .cancelled:
            return "Claude Code execution was cancelled"
        case .hookNotConfigured:
            return "Claude Code hooks are not configured for this project"
        }
    }
}

struct ClaudeExecution: Identifiable {
    let id = UUID()
    let instruction: String
    let startTime: Date
    var endTime: Date?
    var status: ExecutionStatus
    var sessionId: String?
    var error: String?
    var lastResponse: String?
    var context: ClaudeCodeContext?

    enum ExecutionStatus {
        case pending
        case running
        case completed
        case failed
    }
}

/// Represents a message in the Claude Code conversation
struct ConversationMessage: Identifiable {
    let id = UUID()
    let role: Role
    let content: String
    let timestamp: Date

    enum Role {
        case user
        case assistant
        case system
        case tool
    }
}

// MARK: - Hook Configuration Helper

extension ClaudeCodeManager {

    /// Generate the hook configuration JSON for a project
    /// - Parameter projectPath: Path to the project root
    /// - Returns: The JSON configuration to add to .claude/settings.json
    static func generateHookConfiguration(port: Int = 8080) -> String {
        """
        {
          "hooks": {
            "Stop": [
              {
                "hooks": [
                  {
                    "type": "command",
                    "command": "curl -s -X POST http://localhost:\(port)/api/claude/stop -H 'Content-Type: application/json' -d \\\"{\\\\\\"session_id\\\\\\": \\\\\\"$CLAUDE_SESSION_ID\\\\\\", \\\\\\"cwd\\\\\\": \\\\\\"$PWD\\\\\\", \\\\\\"stop_reason\\\\\\": \\\\\\"completed\\\\\\"}\\\""
                  }
                ]
              }
            ],
            "SessionStart": [
              {
                "hooks": [
                  {
                    "type": "command",
                    "command": "curl -s -X POST http://localhost:\(port)/api/claude/session-start -H 'Content-Type: application/json' -d \\\"{\\\\\\"session_id\\\\\\": \\\\\\"$CLAUDE_SESSION_ID\\\\\\", \\\\\\"cwd\\\\\\": \\\\\\"$PWD\\\\\\"}\\\""
                  }
                ]
              }
            ],
            "SessionEnd": [
              {
                "hooks": [
                  {
                    "type": "command",
                    "command": "curl -s -X POST http://localhost:\(port)/api/claude/session-end -H 'Content-Type: application/json' -d \\\"{\\\\\\"session_id\\\\\\": \\\\\\"$CLAUDE_SESSION_ID\\\\\\", \\\\\\"reason\\\\\\": \\\\\\"$CLAUDE_EXIT_REASON\\\\\\"}\\\""
                  }
                ]
              }
            ],
            "PostToolUse": [
              {
                "hooks": [
                  {
                    "type": "command",
                    "command": "curl -s -X POST http://localhost:\(port)/api/claude/tool -H 'Content-Type: application/json' -d \\\"{\\\\\\"session_id\\\\\\": \\\\\\"$CLAUDE_SESSION_ID\\\\\\", \\\\\\"tool_name\\\\\\": \\\\\\"$CLAUDE_TOOL_NAME\\\\\\"}\\\""
                  }
                ]
              }
            ]
          }
        }
        """
    }

    /// Install hooks to a project's .claude/settings.json
    /// - Parameter projectPath: Path to the project root
    /// - Parameter port: The webhook server port (default 8080)
    /// - Parameter includeFullContext: Whether to send full conversation context (default true)
    func installHooks(to projectPath: String, port: Int = 8080, includeFullContext: Bool = true) throws {
        let claudeDir = URL(fileURLWithPath: projectPath).appendingPathComponent(".claude")
        let settingsPath = claudeDir.appendingPathComponent("settings.json")
        let hooksDir = claudeDir.appendingPathComponent("hooks")

        // Create .claude directory if needed
        try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: hooksDir, withIntermediateDirectories: true)

        let hookScript: String
        let hookScriptName: String

        if includeFullContext {
            // Full context hook - reads transcript and sends all conversation data
            hookScriptName = "notify-with-context.sh"
            hookScript = """
            #!/bin/bash
            # Claude Code Full Context Hook for Ollama UI
            # Sends complete conversation context to native app

            OLLAMA_UI_PORT="\(port)"
            OLLAMA_UI_HOST="localhost"
            ENDPOINT="/api/claude/context"

            input=$(cat)

            # Capture TTY using parent process (most accurate method)
            # First try: Get TTY from parent process (the shell running Claude Code)
            CURRENT_TTY=$(ps -p $PPID -o tty= 2>/dev/null | tr -d ' ')
            # Fallback: Try tty command if ps failed
            if [ -z "$CURRENT_TTY" ] || [ "$CURRENT_TTY" = "??" ]; then
                CURRENT_TTY=$(tty 2>/dev/null || echo "")
            fi
            # Additional validation: clear TTY if it contains "not a tty"
            if [[ "$CURRENT_TTY" == *"not a tty"* ]]; then
                CURRENT_TTY=""
            fi

            parse_field() {
                echo "$input" | /usr/bin/python3 -c "
            import sys, json
            try:
                d = json.load(sys.stdin)
                print(d.get('$1', '$2'))
            except:
                print('$2')
            " 2>/dev/null
            }

            session_id=$(parse_field "session_id" "unknown")
            transcript_path=$(parse_field "transcript_path" "")
            cwd=$(parse_field "cwd" "$PWD")
            # Use captured TTY (fallback to parsing from input if available)
            tty=$(parse_field "tty" "$CURRENT_TTY")
            stop_hook_active=$(parse_field "stop_hook_active" "false")

            transcript_path_expanded=$(eval echo "$transcript_path")

            if [ "$stop_hook_active" = "true" ] || [ "$stop_hook_active" = "True" ]; then
                exit 0
            fi

            export TRANSCRIPT_PATH="$transcript_path_expanded"

            transcript_data=$(/usr/bin/python3 << 'PYTHON_SCRIPT'
            import sys, json, os

            transcript_path = os.environ.get('TRANSCRIPT_PATH', '')
            if not transcript_path or not os.path.exists(transcript_path):
                print('{"messages": [], "last_response": "", "tool_calls": []}')
                sys.exit(0)

            messages = []
            last_assistant_response = ""
            tool_calls = []

            try:
                with open(transcript_path, 'r') as f:
                    for line in f:
                        line = line.strip()
                        if not line:
                            continue
                        try:
                            entry = json.loads(line)
                            messages.append(entry)
                            if entry.get('type') == 'assistant' or entry.get('role') == 'assistant':
                                content = entry.get('content', entry.get('message', ''))
                                if isinstance(content, str):
                                    last_assistant_response = content
                                elif isinstance(content, list):
                                    text_parts = [c.get('text', '') for c in content if c.get('type') == 'text']
                                    last_assistant_response = '\\n'.join(text_parts)
                            if entry.get('type') == 'tool_use' or 'tool' in entry:
                                tool_calls.append({
                                    'tool': entry.get('name', entry.get('tool', 'unknown')),
                                    'input': entry.get('input', entry.get('arguments', {}))
                                })
                        except json.JSONDecodeError:
                            continue

                result = {
                    'messages': messages,
                    'last_response': last_assistant_response,
                    'tool_calls': tool_calls,
                    'message_count': len(messages)
                }
                print(json.dumps(result))
            except Exception as e:
                print(json.dumps({'error': str(e), 'messages': [], 'last_response': '', 'tool_calls': []}))
            PYTHON_SCRIPT
            )

            payload=$(/usr/bin/python3 << PYTHON_PAYLOAD
            import json
            from datetime import datetime

            session_id = "$session_id"
            cwd = "$cwd"
            tty = "$tty"
            transcript_data = '''$transcript_data'''

            try:
                parsed_transcript = json.loads(transcript_data)
            except:
                parsed_transcript = {"messages": [], "last_response": "", "tool_calls": []}

            # Validate and sanitize TTY value
            # Only pass valid TTY paths (e.g., /dev/ttys001 or ttys001)
            # Filter out empty strings, "not a tty", "??", etc.
            valid_tty = None
            if tty and tty.strip() and tty != "not a tty" and tty != "??":
                valid_tty = tty

            payload = {
                "session_id": session_id,
                "cwd": cwd,
                "tty": valid_tty,
                "timestamp": datetime.utcnow().isoformat() + "Z",
                "messages": parsed_transcript.get("messages", []),
                "last_response": parsed_transcript.get("last_response", ""),
                "tool_calls": parsed_transcript.get("tool_calls", []),
                "message_count": parsed_transcript.get("message_count", 0),
                "stop_reason": "completed"
            }
            print(json.dumps(payload))
            PYTHON_PAYLOAD
            )

            curl -s -X POST "http://${OLLAMA_UI_HOST}:${OLLAMA_UI_PORT}${ENDPOINT}" \\
              -H "Content-Type: application/json" \\
              -d "$payload" 2>/dev/null || true

            exit 0
            """
        } else {
            // Simple hook - just sends completion signal
            hookScriptName = "notify-completion.sh"
            hookScript = """
            #!/bin/bash
            # Claude Code completion hook - notifies Ollama UI

            input=$(cat)
            session_id=$(echo "$input" | /usr/bin/python3 -c "import sys, json; d=json.load(sys.stdin); print(d.get('session_id', 'unknown'))" 2>/dev/null || echo "unknown")
            cwd=$(echo "$input" | /usr/bin/python3 -c "import sys, json; d=json.load(sys.stdin); print(d.get('cwd', ''))" 2>/dev/null || echo "$PWD")

            curl -s -X POST "http://localhost:\(port)/api/claude/stop" \\
              -H "Content-Type: application/json" \\
              -d "{\\"session_id\\": \\"$session_id\\", \\"cwd\\": \\"$cwd\\", \\"stop_reason\\": \\"completed\\"}" \\
              2>/dev/null || true

            exit 0
            """
        }

        let hookScriptPath = hooksDir.appendingPathComponent(hookScriptName)
        try hookScript.write(to: hookScriptPath, atomically: true, encoding: .utf8)

        // Make executable
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: hookScriptPath.path
        )

        // Create settings.json with hook configuration
        let settings: [String: Any] = [
            "hooks": [
                "Stop": [
                    [
                        "hooks": [
                            [
                                "type": "command",
                                "command": hookScriptPath.path
                            ]
                        ]
                    ]
                ]
            ]
        ]

        let jsonData = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys])
        try jsonData.write(to: settingsPath)

        print("✅ Claude Code hooks installed to \(settingsPath.path)")
    }
}
