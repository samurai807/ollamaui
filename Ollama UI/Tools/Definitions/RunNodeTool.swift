//
//  RunNodeTool.swift
//  Ollama UI
//
//  Executes Node.js/JavaScript code through the NodeExecutor
//

import Foundation

struct RunNodeTool: AgentTool {
    static var name: String { "run_node" }

    static var description: String {
        "Execute JavaScript/Node.js code inside the sandboxed workspace. Supports ES modules, npm packages, and TypeScript (via tsx). Valid intents: external_api, data_processing, automation, build_tool."
    }

    static var allowedIntents: Set<String> {
        ["external_api", "data_processing", "automation", "build_tool"]
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "code",
                type: .string,
                description: "JavaScript/TypeScript code to execute",
                required: true
            ),
            ToolParameter(
                name: "intent",
                type: .string,
                description: "Purpose of the script (external_api, data_processing, automation, build_tool). Required to prevent casual misuse.",
                required: true
            ),
            ToolParameter(
                name: "typescript",
                type: .bool,
                description: "If true, execute as TypeScript using tsx",
                required: false,
                defaultValue: AnyCodableValue(false)
            ),
            ToolParameter(
                name: "label",
                type: .string,
                description: "Optional label for the script file",
                required: false
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Print Node.js version info",
                arguments: [
                    "code": AnyCodableValue("console.log(`Node.js ${process.version}`);"),
                    "intent": AnyCodableValue("data_processing")
                ],
                expectedOutput: "Node.js v20.x.x"
            ),
            ToolExample(
                description: "Fetch data from API",
                arguments: [
                    "code": AnyCodableValue("""
const response = await fetch('https://api.github.com');
const data = await response.json();
console.log(data.current_user_url);
"""),
                    "intent": AnyCodableValue("external_api")
                ],
                expectedOutput: "https://api.github.com/user"
            ),
            ToolExample(
                description: "Run TypeScript code",
                arguments: [
                    "code": AnyCodableValue("""
interface User { name: string; age: number; }
const user: User = { name: 'Alice', age: 30 };
console.log(`${user.name} is ${user.age} years old`);
"""),
                    "intent": AnyCodableValue("data_processing"),
                    "typescript": AnyCodableValue(true)
                ],
                expectedOutput: "Alice is 30 years old"
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        guard let code = arguments["code"] as? String else {
            throw ToolError.missingRequiredArgumentWithHint(
                argument: "code",
                tool: "run_node",
                receivedKeys: Array(arguments.keys)
            )
        }

        guard let intent = arguments["intent"] as? String else {
            throw ToolError.missingRequiredArgumentWithHint(
                argument: "intent",
                tool: "run_node",
                receivedKeys: Array(arguments.keys)
            )
        }

        guard Self.allowedIntents.contains(intent) else {
            return ToolResult.failure(
                error: "Invalid intent '\(intent)'. Use one of: \(Self.allowedIntents.joined(separator: ", "))."
            )
        }

        let useTypeScript = arguments["typescript"] as? Bool ?? false
        let label = arguments["label"] as? String
        let workspacePath = await MainActor.run { dockerManager.workspaceHostPath }
        let sessionPath = await MainActor.run { dockerManager.sessionRelativePath }
        let containerBasePath = await MainActor.run { dockerManager.workspaceMountPoint }

        let executor = NodeExecutor(
            workspaceProvider: { workspacePath },
            sessionRelativePathProvider: { sessionPath },
            containerBaseProvider: { containerBasePath }
        )

        do {
            try executor.ensureReady()
            let result = try executor.run(code: code, label: label, useTypeScript: useTypeScript)

            if result.exitCode == 0 {
                return ToolResult.success(
                    output: result.stdout,
                    executionTime: 0,
                    metadata: [
                        "script_path": AnyCodableValue(result.scriptPath),
                        "intent": AnyCodableValue(intent),
                        "typescript": AnyCodableValue(useTypeScript)
                    ]
                )
            } else {
                let combinedError = result.stderr.isEmpty ? "Exit code \(result.exitCode)" : result.stderr
                return ToolResult.failure(
                    error: combinedError,
                    executionTime: 0,
                    metadata: [
                        "script_path": AnyCodableValue(result.scriptPath),
                        "intent": AnyCodableValue(intent)
                    ]
                )
            }
        } catch {
            return ToolResult.failure(from: error, executionTime: 0)
        }
    }
}
