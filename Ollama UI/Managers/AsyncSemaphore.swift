//
//  AsyncSemaphore.swift
//  Ollama UI
//

import Foundation

actor AsyncSemaphore {
    private let maxPermits: Int
    private var permits: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(value: Int) {
        self.maxPermits = max(1, value)
        self.permits = self.maxPermits
    }

    func acquire() async {
        if permits > 0 {
            permits -= 1
            return
        }

        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        if !waiters.isEmpty {
            let continuation = waiters.removeFirst()
            continuation.resume()
        } else {
            permits = min(maxPermits, permits + 1)
        }
    }
}
