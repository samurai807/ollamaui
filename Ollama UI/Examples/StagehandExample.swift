//
//  StagehandExample.swift
//  Ollama UI
//
//  Example demonstrating the new Stagehand-style browser automation
//  Updated to use real Stagehand library via StagehandIntegration
//

import Foundation

// MARK: - Example: Using Stagehand Browser Tools

@MainActor
struct StagehandExample {
    let dockerManager: DockerManager

    init(dockerManager: DockerManager) {
        self.dockerManager = dockerManager
    }

    /// Example 1: Simple natural language automation
    func example1_SimpleAct() async throws {
        print("=== Example 1: Natural Language Browser Control ===\n")

        // Activate agent mode first
        try await dockerManager.startContainer()

        // Navigate to a page
        let automation = dockerManager.browserAutomation
        try await automation.navigate(to: "https://example.com")

        // Using real Stagehand library for natural language control
        let integration = try await dockerManager.getStagehandIntegration()

        print("1. Clicking submit button...")
        let result1 = try await integration.act("click the submit button")
        print("   ✓ \(result1.message)")

        print("\n2. Typing in search box...")
        let result2 = try await integration.act("type 'hello world' in the search box and press enter")
        print("   ✓ \(result2.message)")

        print("\n3. Scrolling down...")
        let result3 = try await integration.act("scroll down to see more content")
        print("   ✓ \(result3.message)")
    }

    /// Example 2: Data extraction
    func example2_DataExtraction() async throws {
        print("\n=== Example 2: Extract Structured Data ===\n")

        let integration = try await dockerManager.getStagehandIntegration()

        // Navigate to a product page
        let automation = dockerManager.browserAutomation
        try await automation.navigate(to: "https://example-shop.com")

        // Using Stagehand's natural language extraction
        struct Product: Codable {
            let name: String
            let price: String
            let rating: String
        }

        let result = try await integration.extract(
            "extract all product names, prices and ratings",
            schema: [Product].self
        )

        print("Found \(result.data.count) products:")
        for (index, product) in result.data.enumerated() {
            print("  \(index + 1). \(product.name) - \(product.price) (\(product.rating))")
        }
    }

    /// Example 3: Action planning
    func example3_ObserveBeforeActing() async throws {
        print("\n=== Example 3: Plan Actions Before Executing ===\n")

        let integration = try await dockerManager.getStagehandIntegration()
        let automation = dockerManager.browserAutomation
        try await automation.navigate(to: "https://example.com")

        // Plan actions without executing
        let observation = try await integration.observe("sign up for the newsletter")

        print("Planned actions:")
        for (index, action) in observation.actions.enumerated() {
            print("  \(index + 1). \(action.description)")
        }

        if let reasoning = observation.reasoning {
            print("\nReasoning: \(reasoning)")
        }

        // Now execute if happy with the plan
        print("\nExecuting planned actions...")
        for action in observation.actions {
            let result = try await integration.act(action.description)
            print("  ✓ \(result.message)")
        }
    }

    /// Example 4: Multi-step agent execution
    func example4_AgentExecution() async throws {
        print("\n=== Example 4: Multi-Step Agent Execution ===\n")

        let integration = try await dockerManager.getStagehandIntegration()
        let automation = dockerManager.browserAutomation
        try await automation.navigate(to: "https://example.com")

        // Create an agent for complex multi-step tasks
        let agent = try integration.agent()

        // Execute a multi-step task
        let result = try await agent.execute(
            "Search for 'machine learning' and extract the first 3 results",
            maxSteps: 10
        )

        print("Agent Result:")
        print("  Success: \(result.success)")
        print("  Message: \(result.message)")
        print("  Completed: \(result.completed)")
        print("  Steps used: \(result.steps)")
        print("  Duration: \(String(format: "%.2f", result.duration))s")
    }

    /// Example 5: Caching benefits
    func example5_CachingBenefits() async throws {
        print("\n=== Example 5: Caching Performance ===\n")

        let integration = try await dockerManager.getStagehandIntegration()
        let automation = dockerManager.browserAutomation
        try await automation.navigate(to: "https://example.com")

        // First call - will use LLM and cache the result
        print("First execution (with LLM)...")
        let start1 = Date()
        let result1 = try await integration.act("click the home button")
        let time1 = Date().timeIntervalSince(start1)
        print("  ✓ Took \(String(format: "%.2f", time1))s (fromCache: \(result1.fromCache))")

        // Second call - will use cache (much faster!)
        print("\nSecond execution (from cache)...")
        let start2 = Date()
        let result2 = try await integration.act("click the home button")
        let time2 = Date().timeIntervalSince(start2)
        print("  ✓ Took \(String(format: "%.2f", time2))s (fromCache: \(result2.fromCache))")

        let speedup = time1 / max(time2, 0.001)
        print("\nSpeedup: \(String(format: "%.1fx", speedup))x faster from cache!")

        // Get cache statistics
        if let stats = try await integration.getCacheStats() {
            print("\nCache Stats:")
            print("  Total entries: \(stats.totalEntries)")
            print("  Hit rate: \(String(format: "%.1f", stats.hitRate * 100))%")
            print("  Total size: \(stats.totalSize) bytes")
        }
    }
}

// MARK: - Usage in Agent Code

/// Example of how agents can now use browser_act tool
struct AgentExample {

    /// OLD WAY - Agent must know specific tools
    func oldWay_executeTask(automation: any BrowserAutomationProtocol) async throws {
        // Agent has to manually:
        // 1. View the page
        let snapshot = try await automation.captureSnapshot()

        // 2. Find the right element
        guard let buttonIndex = snapshot.elements.firstIndex(where: { $0.label.contains("Submit") }) else {
            throw NSError(domain: "Agent", code: 1, userInfo: [NSLocalizedDescriptionKey: "Submit button not found"])
        }

        // 3. Call the specific tool
        try await automation.clickElement(index: buttonIndex, x: nil, y: nil);

        // 4. Find input field
        guard let inputIndex = snapshot.elements.firstIndex(where: { $0.tag == "input" }) else {
            throw NSError(domain: "Agent", code: 2, userInfo: [NSLocalizedDescriptionKey: "Input not found"])
        }

        // 5. Input text
        try await automation.inputText(index: inputIndex, x: nil, y: nil, text: "hello", pressEnter: true)
    }

    /// NEW WAY - Agent uses natural language with real Stagehand
    func newWay_executeTask(integration: StagehandIntegration) async throws {
        // Agent just says what they want!
        _ = try await integration.act("click the submit button")
        _ = try await integration.act("type 'hello' in the input field and press enter")

        // That's it! Much simpler and more reliable.
        // Stagehand handles element detection, retry logic, and caching automatically.
    }
}
