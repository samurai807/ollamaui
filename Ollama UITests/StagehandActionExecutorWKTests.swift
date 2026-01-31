//
//  StagehandActionExecutorWKTests.swift
//  Ollama UITests
//
//  Validates StagehandActionExecutor against the native WKWebView-based browser automation.
//

import XCTest
import Network
@testable import Stagehand
@testable import Ollama_UI

@MainActor
final class StagehandActionExecutorWKTests: XCTestCase {
    private var automation: WKBrowserAutomationManager!
    private var page: BrowserAutomationPageAdapter!
    private var executor: StagehandActionExecutor!

    override func setUp() async throws {
        automation = WKBrowserAutomationManager()
        try await automation.ensureConnected()
        try await automation.navigate(to: "about:blank")

        page = BrowserAutomationPageAdapter(automation: automation, pageID: "stagehand-executor-test")
        executor = StagehandActionExecutor(page: page)

        try await loadFixture()
    }

    override func tearDown() async throws {
        automation?.disconnect()
        automation = nil
        page = nil
        executor = nil
    }

    func testClickActionInteractsWithMainDocument() async throws {
        let action = makeAction(
            method: "click",
            selector: "//button[@id='primary-button']",
            description: "Click primary button"
        )

        let result = try await executor.execute(action)
        XCTAssertTrue(result.success)

        let clicked = try await evaluateBool("window.__testState.clicks.includes('primary')")
        XCTAssertTrue(clicked)
    }

    func testDeepClickTargetsIframeElement() async throws {
        let action = makeAction(
            method: "click",
            selector: "//iframe[@id='test-frame']//button[@id='frame-button']",
            description: "Click iframe button"
        )

        let result = try await executor.execute(action)
        XCTAssertTrue(result.success)

        let iframeClicks = try await evaluateInt("window.__testState.iframeClicks")
        XCTAssertEqual(iframeClicks, 1)
    }

    func testShadowClickTargetsShadowDom() async throws {
        let action = makeAction(
            method: "click",
            selector: "#shadow-host >>> #shadow-button",
            description: "Click shadow button"
        )

        let result = try await executor.execute(action)
        XCTAssertTrue(result.success)

        let shadowClicks = try await evaluateInt("window.__testState.shadowClicks")
        XCTAssertEqual(shadowClicks, 1)
    }

    func testTypeActionWritesIntoInput() async throws {
        let action = makeAction(
            method: "type",
            selector: "//input[@id='text-input']",
            description: "Type main input",
            value: "hello world"
        )

        let result = try await executor.execute(action)
        XCTAssertTrue(result.success)

        let typed = try await evaluateString("document.getElementById('text-input').value")
        XCTAssertEqual(typed, "hello world")
    }

    func testDeepTypeWritesInsideIframe() async throws {
        let action = makeAction(
            method: "type",
            selector: "//iframe[@id='test-frame']//input[@id='frame-input']",
            description: "Type inside iframe",
            value: "frame text"
        )

        let result = try await executor.execute(action)
        XCTAssertTrue(result.success)

        let typed = try await evaluateString("window.__testState.deepTyped")
        XCTAssertEqual(typed, "frame text")
    }

    func testShadowTypeWritesInsideShadowDom() async throws {
        let action = makeAction(
            method: "type",
            selector: "#shadow-host >>> #shadow-input",
            description: "Type shadow input",
            value: "shadow text"
        )

        let result = try await executor.execute(action)
        XCTAssertTrue(result.success)

        let typed = try await evaluateString("window.__testState.shadowTyped")
        XCTAssertEqual(typed, "shadow text")
    }

    func testScrollActionMovesViewport() async throws {
        let startingOffset = try await evaluateDouble("window.scrollY")

        let action = makeAction(
            method: "scroll",
            selector: "",
            description: "Scroll down",
            value: "down"
        )

        let result = try await executor.execute(action)
        XCTAssertTrue(result.success)

        let newOffset = try await evaluateDouble("window.scrollY")
        XCTAssertGreaterThan(newOffset, startingOffset)
    }

    func testPercentageScrollMovesToRoughPosition() async throws {
        let action = makeAction(
            method: "scroll",
            selector: "",
            description: "Scroll halfway",
            value: "scroll 50% down"
        )

        let result = try await executor.execute(action)
        XCTAssertTrue(result.success)

        let offset = try await evaluateDouble("window.scrollY")
        let maxScroll = try await evaluateDouble("document.documentElement.scrollHeight - window.innerHeight")
        let expected = maxScroll * 0.5
        XCTAssertLessThan(abs(offset - expected), max(50.0, maxScroll * 0.1))
    }

    func testWaitActionDelaysCompletion() async throws {
        let action = makeAction(
            method: "wait",
            selector: "",
            description: "Wait briefly",
            value: "0.2"
        )

        let start = CFAbsoluteTimeGetCurrent()
        let result = try await executor.execute(action)
        XCTAssertTrue(result.success)
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        XCTAssertGreaterThanOrEqual(elapsed, 0.18)
    }

    func testPressActionDispatchesKeyboardEvents() async throws {
        let action = makeAction(
            method: "press",
            selector: "",
            description: "Press Enter",
            value: "Enter"
        )

        let result = try await executor.execute(action)
        XCTAssertTrue(result.success)

        let pressed = try await evaluateBool("window.__testState.keys.includes('Enter')")
        XCTAssertTrue(pressed)
    }

    func testSelectActionChoosesOption() async throws {
        let action = makeAction(
            method: "select",
            selector: "#flavor-select",
            description: "Select Mint",
            value: "Mint"
        )

        let result = try await executor.execute(action)
        XCTAssertTrue(result.success)

        let value = try await evaluateString("document.getElementById('flavor-select').value")
        XCTAssertEqual(value, "mint")
    }

    func testHoverActionTriggersHandler() async throws {
        let action = makeAction(
            method: "hover",
            selector: "#hover-target",
            description: "Hover target"
        )

        let result = try await executor.execute(action)
        XCTAssertTrue(result.success)

        let hoverCount = try await evaluateInt("window.__testState.hovered")
        XCTAssertEqual(hoverCount, 1)
    }

    func testNavigateActionLoadsRemotePage() async throws {
        let server = try TestHTTPServer(html: "<html><body><h1>Server Ready</h1></body></html>")
        let url = try await server.start()

        let action = makeAction(
            method: "navigate",
            selector: "",
            description: "Navigate to local server",
            value: url.absoluteString
        )

        let result = try await executor.execute(action)
        XCTAssertTrue(result.success)

        let currentURL = try await page.getCurrentURL()
        XCTAssertEqual(currentURL.absoluteString, url.absoluteString)
        await server.stop()
    }
}

// MARK: - Helpers

@MainActor
private extension StagehandActionExecutorWKTests {
    func loadFixture() async throws {
        let htmlLiteral = StagehandExecutorFixture.encodedHTML
        let script = """
        (function() {
            document.open();
            document.write(\(htmlLiteral));
            document.close();
            return true;
        })();
        """
        let _: Bool = try await page.executeJavaScript(script)
        try? await Task.sleep(nanoseconds: 200_000_000)
    }

    func makeAction(
        method: String,
        selector: String,
        description: String,
        arguments: [String]? = nil,
        value: String? = nil
    ) -> StagehandPrompts.ActResponse.ActAction {
        StagehandPrompts.ActResponse.ActAction(
            method: method,
            selector: selector,
            description: description,
            arguments: arguments,
            value: value
        )
    }

    func evaluateBool(_ expression: String) async throws -> Bool {
        try await page.executeJavaScript("""
        (function() {
            return Boolean(\(expression));
        })();
        """)
    }

    func evaluateInt(_ expression: String) async throws -> Int {
        try await page.executeJavaScript("""
        (function() {
            return Number(\(expression));
        })();
        """)
    }

    func evaluateDouble(_ expression: String) async throws -> Double {
        try await page.executeJavaScript("""
        (function() {
            return Number(\(expression));
        })();
        """)
    }

    func evaluateString(_ expression: String) async throws -> String {
        try await page.executeJavaScript("""
        (function() {
            return \(expression);
        })();
        """)
    }
}

// MARK: - Fixture HTML

private enum StagehandExecutorFixture {
    static let html = """
    <!DOCTYPE html>
    <html>
    <head>
        <meta charset="utf-8" />
        <title>Stagehand Executor Fixture</title>
        <style>
            body {
                font-family: -apple-system, BlinkMacSystemFont, sans-serif;
                margin: 0;
                padding: 24px;
                min-height: 4000px;
            }
            button,
            input,
            select {
                margin: 12px 0;
                font-size: 16px;
                padding: 8px 12px;
            }
            #hover-target {
                width: 240px;
                height: 160px;
                background: #f5f5f5;
                border: 1px solid #ccc;
                margin-top: 24px;
                display: flex;
                align-items: center;
                justify-content: center;
            }
            #spacer {
                height: 2500px;
            }
        </style>
    </head>
    <body>
        <h1>Stagehand Executor Fixture</h1>
        <button id="primary-button" onclick="window.__testState.clicks.push('primary')">Click Me</button>
        <input id="text-input" type="text" placeholder="Type here" oninput="window.__testState.typed = this.value" />
        <select id="flavor-select" onchange="window.__testState.selected = this.value">
            <option value="">Select a flavor</option>
            <option value="vanilla">Vanilla</option>
            <option value="mint">Mint</option>
        </select>
        <div id="hover-target">Hover Target</div>
        <div id="shadow-host"></div>
        <iframe id="test-frame" title="Test Frame" style="width: 320px; height: 200px; border: 1px solid #ccc;"></iframe>
        <div id="spacer"></div>
        <script>
            window.__testState = {
                clicks: [],
                iframeClicks: 0,
                shadowClicks: 0,
                typed: '',
                deepTyped: '',
                shadowTyped: '',
                hovered: 0,
                selected: '',
                keys: []
            };

            window.addEventListener('keydown', function(event) {
                window.__testState.keys.push(event.key);
            });

            const hoverTarget = document.getElementById('hover-target');
            hoverTarget.addEventListener('mouseenter', function() {
                window.__testState.hovered += 1;
            });

            const shadowRoot = document.getElementById('shadow-host').attachShadow({ mode: 'open' });
            shadowRoot.innerHTML = `
                <style>
                    :host {
                        display: block;
                        margin-top: 24px;
                        padding: 12px;
                        border: 1px dashed #aaa;
                    }
                    #shadow-button {
                        margin-bottom: 12px;
                    }
                </style>
                <button id="shadow-button">Shadow Button</button>
                <input id="shadow-input" placeholder="Shadow Input" />
            `;
            shadowRoot.getElementById('shadow-button').addEventListener('click', function() {
                window.__testState.shadowClicks += 1;
            });
            shadowRoot.getElementById('shadow-input').addEventListener('input', function(event) {
                window.__testState.shadowTyped = event.target.value;
            });

            const iframe = document.getElementById('test-frame');
            iframe.srcdoc = `
                <!DOCTYPE html>
                <html>
                <head>
                    <meta charset="utf-8" />
                    <style>
                        body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; margin: 12px; }
                        button, input { display: block; margin-bottom: 12px; width: 100%; }
                    </style>
                </head>
                <body>
                    <button id="frame-button" onclick="window.top.__testState.iframeClicks += 1">Frame Button</button>
                    <input id="frame-input" placeholder="Frame Input" oninput="window.top.__testState.deepTyped = this.value" />
                </body>
                </html>
            `;
        </script>
    </body>
    </html>
    """

    static var encodedHTML: String {
        let data = try! JSONEncoder().encode(html)
        return String(data: data, encoding: .utf8)!
    }
}

// MARK: - Local HTTP Server

private final class TestHTTPServer {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "StagehandExecutorHTTPServer")
    private let responseData: Data
    private var isRunning = false

    init(html: String) throws {
        let bodyData = Data(html.utf8)
        let headers = """
        HTTP/1.1 200 OK\r
        Content-Length: \(bodyData.count)\r
        Content-Type: text/html; charset=utf-8\r
        Connection: close\r
\r
"""
        responseData = Data(headers.utf8) + bodyData
        listener = try NWListener(using: .tcp, on: 0)
    }

    func start() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            var resumed = false

            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection)
            }

            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .failed(let error):
                    guard !resumed else { return }
                    resumed = true
                    continuation.resume(throwing: error)
                case .ready:
                    guard !resumed, let port = self.listener.port?.rawValue else { return }
                    resumed = true
                    self.isRunning = true
                    continuation.resume(returning: URL(string: "http://127.0.0.1:\(port)/")!)
                default:
                    break
                }
            }

            listener.start(queue: queue)
        }
    }

    func stop() async {
        guard isRunning else { return }
        listener.cancel()
        isRunning = false
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] _, _, _, _ in
            guard let self else { return }
            connection.send(content: self.responseData, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }
}
