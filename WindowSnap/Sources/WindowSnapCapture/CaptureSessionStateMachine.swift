import Foundation

/// Serializes capture lifecycle requests without owning the capture implementation.
/// Callers use the returned generation as a ticket for their asynchronous work.
package actor CaptureSessionStateMachine {
    package init() {}

    package enum State: Equatable {
        case idle
        case starting(token: UInt64)
        case running
        case stopping
    }

    package private(set) var state: State = .idle
    private var generation: UInt64 = 0
    package typealias StopOperation = @Sendable () async -> Void
    private var stopRunning: StopOperation?
    private var stopWaiters: [CheckedContinuation<Void, Never>] = []
    private var startupFailure: Error?

    /// Owns the resource returned by `launch` until a stop or a stream failure.
    package func start(_ launch: (UInt64) async throws -> StopOperation) async throws {
        guard let token = requestStart() else { return }
        do {
            try Task.checkCancellation()
            let shutdown = try await launch(token)
            guard !Task.isCancelled, startupFailure == nil, completeStart(token: token) else {
                await shutdown()
                throw startupFailure ?? CancellationError()
            }
            stopRunning = shutdown
        } catch {
            startupFailure = nil
            if state == .starting(token: token) {
                state = .idle
            } else if state == .stopping {
                completeStop(token: generation)
            }
            throw error
        }
    }

    /// Waits for an outstanding launch to release its resource before returning.
    package func stop() async {
        guard state != .idle else { return }
        if let token = requestStop(), let shutdown = stopRunning {
            stopRunning = nil
            await shutdown()
            completeStop(token: token)
        } else {
            await withCheckedContinuation { stopWaiters.append($0) }
        }
    }

    /// Returns true when a running stream failed and its owner needs notification.
    package func didFail(token: UInt64, error: Error) -> Bool {
        guard token == generation else { return false }
        switch state {
        case .starting:
            startupFailure = error
            return false
        case .running:
            stopRunning = nil
            state = .idle
            return true
        case .idle, .stopping:
            return false
        }
    }

    /// Starts a new generation when idle. Duplicate starts are intentionally ignored.
    func requestStart() -> UInt64? {
        guard state == .idle else { return nil }
        generation &+= 1
        state = .starting(token: generation)
        return generation
    }

    /// Commits a completed start only when it still belongs to the active generation.
    @discardableResult
    func completeStart(token: UInt64) -> Bool {
        guard state == .starting(token: token), generation == token else { return false }
        state = .running
        return true
    }

    /// Moves an in-flight start or running session to stopping and invalidates old work.
    /// The returned token must be supplied to `completeStop(token:)`.
    func requestStop() -> UInt64? {
        switch state {
        case .idle, .stopping:
            return nil
        case .starting, .running:
            generation &+= 1
            state = .stopping
            return generation
        }
    }

    /// Returns to idle only for the currently active stop generation.
    @discardableResult
    func completeStop(token: UInt64) -> Bool {
        guard state == .stopping, generation == token else { return false }
        state = .idle
        for waiter in stopWaiters { waiter.resume() }
        stopWaiters.removeAll()
        return true
    }
}
