//
//  StagehandParityTests.swift
//  Ollama UITests
//
//  Runs the TypeScript Stagehand eval corpus in Swift to ensure parity.
//

import XCTest
@testable import Ollama_UI

@MainActor
final class StagehandParityTests: XCTestCase {
    private var dockerManager: DockerManager!

    override func setUpWithError() throws {
        dockerManager = DockerManager()
    }

    override func tearDownWithError() throws {
        let manager = dockerManager
        dockerManager = nil
        Task {
            await manager?.cleanupStagehand()
        }
    }

    func testStagehandParityScenarios() async throws {
        let loader = StagehandParityLoader()
        guard let scenarios = try loader.loadScenarios() else {
            throw XCTSkip("No parity scenarios found. Run the Stagehand parity exporter to generate reference data.")
        }

        try await dockerManager.startContainer()

        for scenario in scenarios {
            try await runScenario(scenario)
        }
    }

    private func log(_ message: String) {
        let text = "\(Date()): \(message)\n"
        let path = "/tmp/parity-test.log"
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(text.data(using: .utf8)!)
            handle.closeFile()
        } else {
            FileManager.default.createFile(atPath: path, contents: text.data(using: .utf8))
        }
    }

    private func runScenario(_ scenario: StagehandParityScenario) async throws {
        log("Running scenario: \(scenario.task)")
        let integration = try await dockerManager.getStagehandIntegration()
        let automation = dockerManager.browserAutomation
        try await automation.ensureConnected()
        log(" Browser connected")

        for (index, step) in scenario.interactions.enumerated() {
            log(" Step \(index + 1): \(step.type)")
            switch step.type {
            case .goto:
                guard let url = step.url else {
                    XCTFail("Missing URL for goto step in \(scenario.task)")
                    continue
                }
                log(" Navigating to: \(url)")
                try await integration.goto(url)
                log(" Navigation complete")
            case .act:
                guard let instruction = step.resolvedInstruction ?? step.instruction else {
                    XCTFail("Missing instruction for act step in \(scenario.task)")
                    continue
                }
                log(" Executing act: '\(instruction)'")
                let result = try await integration.act(instruction)
                log(" Act result: success=\(result.success), message=\(result.message)")
                if let expected = step.result?.successFlag {
                    log(" Expected success: \(expected)")
                    XCTAssertEqual(result.success, expected, "Act success mismatch for \(scenario.task): got \(result.success), expected \(expected), message: \(result.message)")
                }
            case .observe:
                guard let instruction = step.resolvedInstruction ?? step.instruction else { continue }
                let result = try await integration.observe(instruction)
                if let expected = step.result?.successFlag {
                    XCTAssertEqual(!result.actions.isEmpty, expected, "Observe mismatch for \(scenario.task)")
                }
            case .extract:
                guard let instruction = step.resolvedInstruction ?? step.instruction else { continue }
                _ = try await integration.extract(instruction, schema: [String: String].self)
            }
        }

        log(" Running \(scenario.verifications.count) verifications")
        for (index, verification) in scenario.verifications.enumerated() {
            let scriptWrapper = """
            (function() {
                return \(verification.javascript);
            })();
            """
            log(" Verification \(index + 1): \(verification.description)")
            log(" Script: \(verification.javascript)")
            let (rawResult, _) = try await automation.executeJavaScript(scriptWrapper)
            let normalizedActual = rawResult.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedExpected = verification.expectedValueDescription
            log(" Result: '\(normalizedActual)' (expected: '\(normalizedExpected)')")
            XCTAssertEqual(
                normalizedActual,
                normalizedExpected,
                "Verification \"\(verification.description)\" failed for \(scenario.task)"
            )
        }

        if let expected = scenario.taskResult.successFlag {
            log(" Task result expected: \(expected)")
            XCTAssertTrue(expected, "Reference task result for \(scenario.task) reported failure.")
        }
        log(" Scenario \(scenario.task) completed")
    }
}

// MARK: - Scenario Loading

private struct StagehandParityLoader {
    func loadScenarios() throws -> [StagehandParityScenario]? {
        guard let root = parityRoot else { return nil }
        let files = try FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "json" }

        if files.isEmpty {
            return nil
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try files.map { url in
            let data = try Data(contentsOf: url)
            return try decoder.decode(StagehandParityScenario.self, from: data)
        }
    }

    private var parityRoot: URL? {
        if let envPath = ProcessInfo.processInfo.environment["STAGEHAND_PARITY_ROOT"] {
            let url = URL(fileURLWithPath: envPath)
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }

        var url = URL(fileURLWithPath: #filePath)
        // Strip StagehandParityTests.swift → "Ollama UITests/"
        url.deleteLastPathComponent()
        // Strip "Ollama UITests" → "Ollama UI/" (repo root)
        url.deleteLastPathComponent()
        // url is now at repo root, append stagehand/parity/reference
        let defaultPath = url
            .appendingPathComponent("stagehand")
            .appendingPathComponent("parity")
            .appendingPathComponent("reference")
        if FileManager.default.fileExists(atPath: defaultPath.path) {
            return defaultPath
        }
        return nil
    }
}

// MARK: - Scenario Models

private struct StagehandParityScenario: Decodable {
    enum InteractionType: String, Decodable {
        case goto
        case act
        case observe
        case extract
    }

    struct Interaction: Decodable {
        let type: InteractionType
        let url: String?
        let instruction: String?
        let resolvedInstruction: String?
        let result: StagehandInteractionResult?
    }

    struct Verification: Decodable {
        let id: String?
        let description: String
        let javascript: String
        let expectedValue: JSONValue

        var expectedValueDescription: String {
            expectedValue.stringRepresentation
        }
    }

    let task: String
    let modelName: String
    let interactions: [Interaction]
    let verifications: [Verification]
    let taskResult: StagehandTaskResult
}

private struct StagehandTaskResult: Decodable {
    let raw: [String: JSONValue]

    var successFlag: Bool? {
        raw["_success"]?.boolValue
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        raw = try container.decode([String: JSONValue].self)
    }
}

private struct StagehandInteractionResult: Decodable {
    let raw: [String: JSONValue]

    var successFlag: Bool? {
        raw["success"]?.boolValue ?? raw["_success"]?.boolValue
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        raw = try container.decode([String: JSONValue].self)
    }
}

private enum JSONValue: Codable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    var boolValue: Bool? {
        switch self {
        case .bool(let value):
            return value
        case .number(let number):
            return number != 0
        case .string(let string):
            return Bool(string)
        default:
            return nil
        }
    }

    var stringRepresentation: String {
        switch self {
        case .string(let value):
            return value
        case .number(let value):
            return String(value)
        case .bool(let value):
            return value ? "true" : "false"
        case .object(let object):
            if let data = try? JSONEncoder().encode(object),
               let string = String(data: data, encoding: .utf8) {
                return string
            }
            return "{}"
        case .array(let array):
            if let data = try? JSONEncoder().encode(array),
               let string = String(data: data, encoding: .utf8) {
                return string
            }
            return "[]"
        case .null:
            return "null"
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported JSON value"
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value):
            try container.encode(value)
        case .number(let value):
            try container.encode(value)
        case .bool(let value):
            try container.encode(value)
        case .object(let object):
            try container.encode(object)
        case .array(let array):
            try container.encode(array)
        case .null:
            try container.encodeNil()
        }
    }
}
