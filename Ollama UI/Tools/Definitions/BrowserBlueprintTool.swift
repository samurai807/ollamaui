//
//  BrowserBlueprintTool.swift
//  Ollama UI
//
//  Generates a deterministic blueprint for the current page, validates selectors,
//  and returns structured JSON for caching.
//

import Foundation

/// Blueprint generation + validation tool
struct BrowserBlueprintTool: BrowserAutomationTool {
    static var name: String { "browser_blueprint" }
    static var description: String {
        """
        Analyze the current page and build a deterministic blueprint JSON with page classification,
        stable interaction steps, extraction mappings, fallback strategies, and cache hints.
        Automatically validates selectors before returning the blueprint.
        """
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "instruction",
                type: .string,
                description: "Optional custom instruction overriding the default blueprint prompt.",
                required: false
            ),
            ToolParameter(
                name: "schema_hint",
                type: .string,
                description: "Optional schema hint for the blueprint JSON.",
                required: false
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Generate blueprint for the current page",
                arguments: [:],
                expectedOutput: "Blueprint JSON with classification, interaction steps, and extraction map."
            )
        ]
    }

    private static let defaultInstruction = """
    You are a deterministic page analyst. Inspect the current page and produce a stable blueprint JSON that captures how to interact with and extract information from this page.

    Requirements:
    - Identify the pageClassification (purpose) and pageType (concrete layout label, e.g. "docs.article", "product.detail").
    - Provide pathTemplate describing the URL path pattern (include placeholders for IDs, e.g. "/docs/[topic]/[article]").
    - Summarize the page in summary (1-2 sentences).
    - interactionSteps: array describing the minimal stable actions to reach the main content.
      Each step must include: name, action ("click", "type", "wait", etc.), selector (CSS), fallback (text instructions), and goal.
    - extractionMap: array of fields to extract (name, selector, attribute or "text", valueType, required).
    - fallbackStrategies: array of human-readable recovery ideas when selectors fail.
    - cacheKeys: ordered array of strings describing how to cache this blueprint (domain, pageType, pathTemplate, etc.).

    Return ONLY valid JSON matching the schema hint. Do not include markdown fences.
    """

    private static let defaultSchemaHint = """
    object with pageClassification (string), pageType (string), pathTemplate (string), summary (string),
    interactionSteps (array of { name: string, action: string, selector: string, goal: string, fallback: string }),
    extractionMap (array of { name: string, selector: string, attribute: string?, valueType: string?, required: boolean? }),
    fallbackStrategies (array of string), cacheKeys (array of string)
    """

    private static let maxRepairs = 2

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let automation = try await ensureAutomationAvailable(dockerManager)
        try await automation.ensureConnected()
        let snapshot = try await automation.captureSnapshot(limitElements: 80, contentLimit: 8000)

        let instruction = (arguments["instruction"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? Self.defaultInstruction
        let schemaHint = (arguments["schema_hint"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? Self.defaultSchemaHint

        let integration = try await dockerManager.getStagehandIntegration()
        var blueprintResult: StagehandExtractResult<PageBlueprint> = try await integration.extract(
            instruction,
            schema: PageBlueprint.self,
            schemaHint: schemaHint
        )

        var blueprint = blueprintResult.data
        var validation = try await validateBlueprint(blueprint, automation: automation)
        var repairAttempts = 0

        while !validation.isValid && repairAttempts < Self.maxRepairs {
            repairAttempts += 1
            let repairInstruction = Self.makeRepairInstruction(
                baseInstruction: instruction,
                blueprint: blueprint,
                validation: validation
            )

            blueprintResult = try await integration.extract(
                repairInstruction,
                schema: PageBlueprint.self,
                schemaHint: schemaHint
            )
            blueprint = blueprintResult.data
            validation = try await validateBlueprint(blueprint, automation: automation)
        }

        guard validation.isValid else {
            let message = "Blueprint validation failed for selectors: \(validation.failedSelectors.joined(separator: ", "))"
            var metadata: [String: AnyCodableValue] = [
                "dom_hash": AnyCodableValue(snapshot.domHash),
                "url": AnyCodableValue(snapshot.url),
                "selector_validation": AnyCodableValue(validation.metadataPayload)
            ]
            if let summary = blueprint.summary {
                metadata["summary"] = AnyCodableValue(summary)
            }
            return ToolResult.failure(error: message, metadata: metadata)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let blueprintData = try encoder.encode(blueprint)
        guard let blueprintJSON = String(data: blueprintData, encoding: .utf8) else {
            throw ToolError.executionFailed("Unable to encode blueprint JSON")
        }

        var metadata: [String: AnyCodableValue] = [
            "blueprint": AnyCodableValue(blueprintJSON),
            "page_type": AnyCodableValue(blueprint.pageType),
            "page_classification": AnyCodableValue(blueprint.pageClassification),
            "path_template": AnyCodableValue(blueprint.pathTemplate),
            "dom_hash": AnyCodableValue(snapshot.domHash),
            "url": AnyCodableValue(snapshot.url),
            "selector_validation": AnyCodableValue(validation.metadataPayload),
            "repair_attempts": AnyCodableValue(repairAttempts)
        ]

        if let cacheKeys = blueprint.cacheKeys, !cacheKeys.isEmpty {
            metadata["cache_keys"] = AnyCodableValue(cacheKeys)
        }
        if let summary = blueprint.summary {
            metadata["summary"] = AnyCodableValue(summary)
        }

        return ToolResult.success(
            output: blueprintJSON,
            metadata: metadata
        )
    }

    // MARK: - Validation Helpers

    private func validateBlueprint(_ blueprint: PageBlueprint, automation: any BrowserAutomationProtocol) async throws -> BlueprintValidation {
        let selectors = blueprint.selectorsForValidation
        let selectorFailures = try await validateSelectors(selectors, automation: automation)

        var sampleFailures: [String] = []
        if selectorFailures.isEmpty, let sampleFailure = try await validateSampleExtraction(blueprint, automation: automation) {
            sampleFailures = [sampleFailure]
        }

        let combined = selectorFailures + sampleFailures
        return BlueprintValidation(failedSelectors: combined, sampleFailure: sampleFailures.first)
    }

    private func validateSelectors(_ selectors: [String], automation: any BrowserAutomationProtocol) async throws -> [String] {
        guard !selectors.isEmpty else { return [] }
        let data = try JSONSerialization.data(withJSONObject: selectors, options: [])
        guard let selectorJSON = String(data: data, encoding: .utf8) else { return [] }

        let script = """
        (function() {
            const selectors = \(selectorJSON);
            return selectors.map(selector => {
                try {
                    const matches = document.querySelectorAll(selector);
                    return { selector, exists: matches.length > 0 };
                } catch (error) {
                    return { selector, exists: false, error: String(error) };
                }
            });
        })();
        """

        let (_, resultDict) = try await automation.executeJavaScript(script)
        guard let rawResults = resultDict["result"] as? [[String: Any]] else {
            return selectors
        }

        var missing: [String] = []
        for entry in rawResults {
            let exists = entry["exists"] as? Bool ?? false
            if !exists, let selector = entry["selector"] as? String {
                missing.append(selector)
            }
        }

        return missing
    }

    private func validateSampleExtraction(_ blueprint: PageBlueprint, automation: any BrowserAutomationProtocol) async throws -> String? {
        guard let sampleField = blueprint.extractionMap.first else { return nil }
        let selectorJSON = try JSONSerialization.data(withJSONObject: [sampleField.selector], options: [])
        guard let selectorArray = String(data: selectorJSON, encoding: .utf8) else { return nil }

        let attributeValue = sampleField.attribute ?? "text"
        let script = """
        (function() {
            const selectors = \(selectorArray);
            const selector = selectors[0];
            if (!selector) { return { selector: null, value: null }; }
            const element = document.querySelector(selector);
            if (!element) { return { selector, value: null }; }
            let value = "";
            if ("\(attributeValue)" === "text") {
                value = element.innerText || element.textContent || "";
            } else {
                value = element.getAttribute("\(attributeValue)") || "";
            }
            return { selector, value: value.trim() };
        })();
        """

        let (_, resultDict) = try await automation.executeJavaScript(script)
        guard let result = resultDict["result"] as? [String: Any],
              let selector = result["selector"] as? String else {
            return sampleField.selector
        }

        let value = (result["value"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if value.isEmpty {
            return selector
        }
        return nil
    }

    private static func makeRepairInstruction(baseInstruction: String, blueprint: PageBlueprint, validation: BlueprintValidation) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let priorJSON = (try? String(data: encoder.encode(blueprint), encoding: .utf8)) ?? "{}"

        var message = baseInstruction
        message += """

Earlier attempt produced this blueprint:
\(priorJSON)

The following selectors failed validation: \(validation.failedSelectors.joined(separator: ", ")).
Provide an updated blueprint with corrected selectors. Keep the same JSON structure.
"""
        return message
    }
}

// MARK: - Blueprint Types

private struct PageBlueprint: Codable {
    struct InteractionStep: Codable {
        let name: String
        let action: String
        let selector: String?
        let goal: String?
        let fallback: String?
    }

    struct ExtractionField: Codable {
        let name: String
        let selector: String
        let attribute: String?
        let valueType: String?
        let required: Bool?
    }

    let pageClassification: String
    let pageType: String
    let pathTemplate: String
    let summary: String?
    let interactionSteps: [InteractionStep]
    let extractionMap: [ExtractionField]
    let fallbackStrategies: [String]
    let cacheKeys: [String]?

    enum CodingKeys: String, CodingKey {
        case pageClassification
        case pageType
        case pathTemplate
        case summary
        case interactionSteps
        case extractionMap
        case fallbackStrategies
        case cacheKeys
    }
}

private extension PageBlueprint {
    var selectorsForValidation: [String] {
        var selectors: [String] = []
        selectors.append(contentsOf: interactionSteps.compactMap { $0.selector })
        selectors.append(contentsOf: extractionMap.map { $0.selector })
        return Array(Set(selectors.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }))
    }
}

private struct BlueprintValidation {
    let failedSelectors: [String]
    let sampleFailure: String?

    var isValid: Bool { failedSelectors.isEmpty }

    var metadataPayload: [String: Any] {
        var payload: [String: Any] = [
            "failures": failedSelectors
        ]
        if let sampleFailure {
            payload["sampleFailure"] = sampleFailure
        }
        return payload
    }
}
