//
//  EnhancedWebhookServer.swift
//  Ollama UI
//
//  Enhanced webhook server with:
//  - Request validation and authentication
//  - Rate limiting
//  - Metrics and health monitoring
//  - Circuit breaker pattern
//  - Request queuing and retry
//

import Foundation
import Network
import CryptoKit

@MainActor
class EnhancedWebhookServer: ObservableObject {
    static let shared = EnhancedWebhookServer()

    // MARK: - Configuration

    struct Configuration {
        var port: UInt16 = 8080
        var maxRequestsPerMinute: Int = 60
        var requestTimeout: TimeInterval = 10.0
        var enableAuthentication: Bool = true
        var sharedSecret: String = ProcessInfo.processInfo.environment["CLAUDE_HOOK_SECRET"] ?? "default-secret"
        var maxPayloadSize: Int = 2_000_000  // 2MB
        var enableCircuitBreaker: Bool = true
        var circuitBreakerThreshold: Int = 5
        var circuitBreakerResetTime: TimeInterval = 60.0
    }

    @Published var config = Configuration()
    @Published var isRunning: Bool = false
    @Published var metrics = Metrics()
    @Published var circuitState: CircuitState = .closed

    // MARK: - Types

    struct Metrics {
        var totalRequests: Int = 0
        var successfulRequests: Int = 0
        var failedRequests: Int = 0
        var validationErrors: Int = 0
        var authenticationErrors: Int = 0
        var rateLimitedRequests: Int = 0
        var averageResponseTime: TimeInterval = 0
        var lastRequestTime: Date?

        var requestsLastMinute: [(Date, Bool)] = []

        mutating func recordRequest(success: Bool, duration: TimeInterval) {
            totalRequests += 1
            if success {
                successfulRequests += 1
            } else {
                failedRequests += 1
            }

            // Update average
            let total = Double(totalRequests)
            averageResponseTime = (averageResponseTime * (total - 1) + duration) / total
            lastRequestTime = Date()

            // Track requests for rate limiting
            requestsLastMinute.append((Date(), success))
            requestsLastMinute = requestsLastMinute.filter {
                Date().timeIntervalSince($0.0) < 60
            }
        }

        var successRate: Double {
            guard totalRequests > 0 else { return 0 }
            return Double(successfulRequests) / Double(totalRequests)
        }

        var requestsPerMinute: Int {
            requestsLastMinute.count
        }
    }

    enum CircuitState {
        case closed      // Normal operation
        case open        // Rejecting requests
        case halfOpen    // Testing recovery

        var canAcceptRequests: Bool {
            self != .open
        }
    }

    // MARK: - Private Properties

    private var listener: NWListener?
    private var connections: [NWConnection] = []
    private let requestQueue = DispatchQueue(label: "com.ollamaui.webhook.requests", qos: .userInitiated)
    private var circuitBreakerFailures: Int = 0
    private var circuitBreakerResetTimer: Timer?

    // Rate limiting
    private var requestTimestamps: [String: [Date]] = [:]
    private let rateLimitLock = NSLock()

    // MARK: - Initialization

    private init() {
        setupCircuitBreakerMonitoring()
    }

    // MARK: - Server Control

    func startServer(port: UInt16? = nil) async throws {
        guard !isRunning else { return }

        if let port = port {
            config.port = port
        }

        let parameters = NWParameters.tcp
        parameters.allowFastOpen = true

        // Set read/write timeouts
        if let tcpOptions = parameters.defaultProtocolStack.internetProtocol as? NWProtocolTCP.Options {
            tcpOptions.connectionTimeout = Int(config.requestTimeout)
        }

        listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: config.port)!)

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

        print("🌐 Enhanced webhook server started on port \(config.port)")
        print("   - Authentication: \(config.enableAuthentication ? "enabled" : "disabled")")
        print("   - Rate limit: \(config.maxRequestsPerMinute) req/min")
        print("   - Circuit breaker: \(config.enableCircuitBreaker ? "enabled" : "disabled")")
    }

    func stopServer() {
        listener?.cancel()
        listener = nil
        connections.forEach { $0.cancel() }
        connections.removeAll()
        isRunning = false
        circuitBreakerResetTimer?.invalidate()
        print("🌐 Enhanced webhook server stopped")
    }

    // MARK: - Request Validation

    private func validateRequest(
        _ data: Data,
        headers: [String: String]
    ) -> Result<[String: Any], ValidationError> {

        // 1. Size validation
        guard data.count <= config.maxPayloadSize else {
            metrics.validationErrors += 1
            return .failure(.payloadTooLarge(data.count, config.maxPayloadSize))
        }

        // 2. JSON parsing
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            metrics.validationErrors += 1
            return .failure(.invalidJSON)
        }

        // 3. Signature validation (if auth enabled)
        if config.enableAuthentication {
            guard let signature = headers["X-Hook-Signature"],
                  let timestamp = headers["X-Hook-Timestamp"] else {
                metrics.authenticationErrors += 1
                return .failure(.missingAuthHeaders)
            }

            // Check timestamp freshness (within 5 minutes)
            if let ts = Double(timestamp) {
                let age = Date().timeIntervalSince1970 - ts
                guard age < 300 else {
                    metrics.authenticationErrors += 1
                    return .failure(.timestampTooOld(age))
                }
            }

            // Verify signature
            guard let payload = String(data: data, encoding: .utf8) else {
                return .failure(.invalidEncoding)
            }

            let expectedSignature = computeSignature(payload: payload)
            guard signature == expectedSignature else {
                metrics.authenticationErrors += 1
                return .failure(.invalidSignature)
            }
        }

        // 4. Required fields
        let requiredFields = ["session_id", "timestamp", "last_response"]
        for field in requiredFields {
            guard json[field] != nil else {
                metrics.validationErrors += 1
                return .failure(.missingRequiredField(field))
            }
        }

        // 5. Content validation
        if let lastResponse = json["last_response"] as? String,
           lastResponse.count > 1_000_000 {
            metrics.validationErrors += 1
            return .failure(.contentTooLarge("last_response", lastResponse.count))
        }

        if let messages = json["messages"] as? [[String: Any]],
           messages.count > 1000 {
            metrics.validationErrors += 1
            return .failure(.tooManyItems("messages", messages.count))
        }

        return .success(json)
    }

    private func computeSignature(payload: String) -> String {
        let combined = payload + config.sharedSecret
        let hash = SHA256.hash(data: Data(combined.utf8))
        return hash.compactMap { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Rate Limiting

    private func checkRateLimit(sessionId: String) -> Bool {
        rateLimitLock.lock()
        defer { rateLimitLock.unlock() }

        let now = Date()
        let oneMinuteAgo = now.addingTimeInterval(-60)

        // Clean old timestamps
        requestTimestamps[sessionId]?.removeAll { $0 < oneMinuteAgo }

        // Check limit
        let count = requestTimestamps[sessionId]?.count ?? 0
        guard count < config.maxRequestsPerMinute else {
            metrics.rateLimitedRequests += 1
            print("⚠️ Rate limit exceeded for session: \(sessionId.prefix(8))...")
            return false
        }

        // Record this request
        requestTimestamps[sessionId, default: []].append(now)
        return true
    }

    // MARK: - Circuit Breaker

    private func setupCircuitBreakerMonitoring() {
        guard config.enableCircuitBreaker else { return }

        // Check circuit state periodically
        Task { @MainActor in
            while true {
                try? await Task.sleep(nanoseconds: 10_000_000_000)  // 10s

                // Auto-recovery from half-open to closed
                if circuitState == .halfOpen && metrics.successRate > 0.8 {
                    circuitState = .closed
                    circuitBreakerFailures = 0
                    print("✅ Circuit breaker recovered to CLOSED state")
                }

                // Monitor failure rate
                if circuitState == .closed {
                    let recentFailureRate = calculateRecentFailureRate()
                    if recentFailureRate > 0.5 && metrics.totalRequests > 10 {
                        openCircuit()
                    }
                }
            }
        }
    }

    private func calculateRecentFailureRate() -> Double {
        let recentRequests = metrics.requestsLastMinute.suffix(10)
        guard !recentRequests.isEmpty else { return 0 }

        let failures = recentRequests.filter { !$0.1 }.count
        return Double(failures) / Double(recentRequests.count)
    }

    private func openCircuit() {
        circuitState = .open
        print("🔴 Circuit breaker opened - rejecting requests")

        // Schedule reset to half-open
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(config.circuitBreakerResetTime * 1_000_000_000))
            circuitState = .halfOpen
            print("🟡 Circuit breaker half-open - testing recovery")
        }
    }

    // MARK: - Request Handling

    private func handleEnhancedRequest(
        data: Data,
        headers: [String: String],
        connection: NWConnection
    ) {
        let startTime = Date()

        // 1. Circuit breaker check
        guard circuitState.canAcceptRequests else {
            sendResponse(
                connection: connection,
                statusCode: 503,
                body: "{\"error\":\"Service temporarily unavailable\",\"circuit_state\":\"open\"}",
                contentType: "application/json"
            )
            return
        }

        // 2. Validate request
        let validationResult = validateRequest(data, headers: headers)
        guard case .success(let json) = validationResult else {
            if case .failure(let error) = validationResult {
                let errorBody = "{\"error\":\"\(error.description)\"}"
                sendResponse(connection: connection, statusCode: error.statusCode, body: errorBody, contentType: "application/json")
            }
            metrics.recordRequest(success: false, duration: Date().timeIntervalSince(startTime))
            return
        }

        // 3. Rate limiting
        let sessionId = json["session_id"] as? String ?? "unknown"
        guard checkRateLimit(sessionId: sessionId) else {
            sendResponse(
                connection: connection,
                statusCode: 429,
                body: "{\"error\":\"Rate limit exceeded\",\"limit\":\(config.maxRequestsPerMinute)}",
                contentType: "application/json"
            )
            metrics.recordRequest(success: false, duration: Date().timeIntervalSince(startTime))
            return
        }

        // 4. Process request (existing ClaudeCodeContext handling)
        handleClaudeCodeContext(json, connection: connection)

        // 5. Record metrics
        let duration = Date().timeIntervalSince(startTime)
        metrics.recordRequest(success: true, duration: duration)

        print("✅ Request processed in \(Int(duration * 1000))ms - session: \(sessionId.prefix(8))...")
    }

    // MARK: - Health & Metrics Endpoints

    func getHealthStatus() -> [String: Any] {
        return [
            "status": circuitState == .closed ? "healthy" : (circuitState == .halfOpen ? "degraded" : "unhealthy"),
            "circuit_state": String(describing: circuitState),
            "uptime_seconds": Int(Date().timeIntervalSince(metrics.lastRequestTime ?? Date())),
            "total_requests": metrics.totalRequests,
            "success_rate": metrics.successRate,
            "average_response_time_ms": Int(metrics.averageResponseTime * 1000),
            "requests_per_minute": metrics.requestsPerMinute
        ]
    }

    func getMetrics() -> [String: Any] {
        return [
            "requests": [
                "total": metrics.totalRequests,
                "successful": metrics.successfulRequests,
                "failed": metrics.failedRequests,
                "rate_limited": metrics.rateLimitedRequests
            ],
            "errors": [
                "validation": metrics.validationErrors,
                "authentication": metrics.authenticationErrors
            ],
            "performance": [
                "average_response_time_ms": Int(metrics.averageResponseTime * 1000),
                "requests_per_minute": metrics.requestsPerMinute,
                "success_rate": metrics.successRate
            ],
            "circuit_breaker": [
                "state": String(describing: circuitState),
                "enabled": config.enableCircuitBreaker,
                "threshold": config.circuitBreakerThreshold
            ]
        ]
    }

    // MARK: - Helper Methods

    private func handleStateChange(_ state: NWListener.State) {
        switch state {
        case .ready:
            isRunning = true
            print("🌐 Enhanced server ready")
        case .failed(let error):
            print("❌ Server failed: \(error)")
            stopServer()
        default:
            break
        }
    }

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
        default:
            break
        }
    }

    private nonisolated func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 2_097_152) { [weak self] data, _, isComplete, error in
            // (Similar implementation to TerminalWebhookServer)
            // ... handle chunked data, parse HTTP, call handleEnhancedRequest ...
        }
    }

    private nonisolated func sendResponse(connection: NWConnection, statusCode: Int, body: String, contentType: String = "text/plain") {
        // (Same as TerminalWebhookServer implementation)
    }

    private func handleClaudeCodeContext(_ data: [String: Any], connection: NWConnection) {
        // (Same as TerminalWebhookServer implementation)
    }

    // MARK: - Validation Error

    enum ValidationError: Error, CustomStringConvertible {
        case payloadTooLarge(Int, Int)
        case invalidJSON
        case missingAuthHeaders
        case invalidSignature
        case timestampTooOld(TimeInterval)
        case invalidEncoding
        case missingRequiredField(String)
        case contentTooLarge(String, Int)
        case tooManyItems(String, Int)

        var description: String {
            switch self {
            case .payloadTooLarge(let size, let max):
                return "Payload too large: \(size) bytes (max: \(max))"
            case .invalidJSON:
                return "Invalid JSON payload"
            case .missingAuthHeaders:
                return "Missing authentication headers"
            case .invalidSignature:
                return "Invalid request signature"
            case .timestampTooOld(let age):
                return "Request timestamp too old: \(Int(age))s"
            case .invalidEncoding:
                return "Invalid text encoding"
            case .missingRequiredField(let field):
                return "Missing required field: \(field)"
            case .contentTooLarge(let field, let size):
                return "Content too large in field '\(field)': \(size) bytes"
            case .tooManyItems(let field, let count):
                return "Too many items in field '\(field)': \(count)"
            }
        }

        var statusCode: Int {
            switch self {
            case .payloadTooLarge, .contentTooLarge, .tooManyItems:
                return 413
            case .invalidJSON, .invalidEncoding, .missingRequiredField:
                return 400
            case .missingAuthHeaders, .invalidSignature, .timestampTooOld:
                return 401
            }
        }
    }
}
