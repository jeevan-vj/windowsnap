import XCTest
@testable import WindowSnapCapture

final class CaptureSessionStateMachineTests: XCTestCase {
    func testConcurrentStartRequestsCreateOnlyOneGeneration() async {
        let machine = CaptureSessionStateMachine()

        async let first = machine.requestStart()
        async let second = machine.requestStart()
        let results = await [first, second]

        XCTAssertEqual(results.compactMap { $0 }.count, 1)
    }

    func testStartTransitionsFromIdleToRunning() async throws {
        let machine = CaptureSessionStateMachine()

        let requestedToken = await machine.requestStart()
        let token = try XCTUnwrap(requestedToken)
        let startingState = await machine.state
        let didComplete = await machine.completeStart(token: token)
        let runningState = await machine.state
        XCTAssertEqual(startingState, .starting(token: token))
        XCTAssertTrue(didComplete)
        XCTAssertEqual(runningState, .running)
    }

    func testDuplicateStartIsIgnored() async throws {
        let machine = CaptureSessionStateMachine()
        let requestedToken = await machine.requestStart()
        let token = try XCTUnwrap(requestedToken)

        let duplicateStart = await machine.requestStart()
        let didComplete = await machine.completeStart(token: token)
        let startWhileRunning = await machine.requestStart()
        XCTAssertNil(duplicateStart)
        XCTAssertTrue(didComplete)
        XCTAssertNil(startWhileRunning)
    }

    func testStopDuringStartCancelsStaleCompletion() async throws {
        let machine = CaptureSessionStateMachine()
        let requestedStartToken = await machine.requestStart()
        let startToken = try XCTUnwrap(requestedStartToken)
        let requestedStopToken = await machine.requestStop()
        let stopToken = try XCTUnwrap(requestedStopToken)

        let stoppingState = await machine.state
        let staleStartCompleted = await machine.completeStart(token: startToken)
        let stopCompleted = await machine.completeStop(token: stopToken)
        let idleState = await machine.state
        XCTAssertEqual(stoppingState, .stopping)
        XCTAssertFalse(staleStartCompleted)
        XCTAssertTrue(stopCompleted)
        XCTAssertEqual(idleState, .idle)
    }

    func testDuplicateStopAndStaleStopCompletionAreIgnored() async throws {
        let machine = CaptureSessionStateMachine()
        let requestedStartToken = await machine.requestStart()
        let startToken = try XCTUnwrap(requestedStartToken)
        let startCompleted = await machine.completeStart(token: startToken)
        XCTAssertTrue(startCompleted)
        let requestedStopToken = await machine.requestStop()
        let stopToken = try XCTUnwrap(requestedStopToken)

        let duplicateStop = await machine.requestStop()
        let staleStopCompleted = await machine.completeStop(token: stopToken &+ 1)
        let stoppingState = await machine.state
        let stopCompleted = await machine.completeStop(token: stopToken)
        XCTAssertNil(duplicateStop)
        XCTAssertFalse(staleStopCompleted)
        XCTAssertEqual(stoppingState, .stopping)
        XCTAssertTrue(stopCompleted)
    }

    func testNewGenerationCannotBeCompletedByOldStart() async throws {
        let machine = CaptureSessionStateMachine()
        let requestedFirstStart = await machine.requestStart()
        let firstStart = try XCTUnwrap(requestedFirstStart)
        let requestedStop = await machine.requestStop()
        let stop = try XCTUnwrap(requestedStop)
        let stopCompleted = await machine.completeStop(token: stop)
        XCTAssertTrue(stopCompleted)
        let requestedSecondStart = await machine.requestStart()
        let secondStart = try XCTUnwrap(requestedSecondStart)

        XCTAssertNotEqual(firstStart, secondStart)
        let staleStartCompleted = await machine.completeStart(token: firstStart)
        let state = await machine.state
        XCTAssertFalse(staleStartCompleted)
        XCTAssertEqual(state, .starting(token: secondStart))
    }

    func testDuplicateLaunchAndConcurrentStopReleaseOneResource() async throws {
        let session = CaptureSessionStateMachine()
        let recorder = ShutdownRecorder()
        try await session.start { _ in { await recorder.record() } }
        try await session.start { _ in
            XCTFail("Duplicate request launched a stream")
            return {}
        }
        async let first: Void = session.stop()
        async let second: Void = session.stop()
        _ = await (first, second)
        let count = await recorder.count
        let state = await session.state
        XCTAssertEqual(count, 1)
        XCTAssertEqual(state, .idle)
    }

    func testStopDuringLaunchDisposesLateStreamBeforeReturning() async throws {
        let session = CaptureSessionStateMachine()
        let recorder = ShutdownRecorder()
        let launch = Task {
            try await session.start { _ in
                while await session.state != .stopping { await Task.yield() }
                return { await recorder.record() }
            }
        }
        while await session.state == .idle { await Task.yield() }
        await session.stop()
        let count = await recorder.count
        XCTAssertEqual(count, 1)
        do {
            try await launch.value
            XCTFail("A cancelled launch must not report success")
        } catch is CancellationError {}
        try await session.start { _ in { await recorder.record() } }
        await session.stop()
        let finalCount = await recorder.count
        XCTAssertEqual(finalCount, 2)
    }

    func testLaunchFailureCanRetryAndOldFailureCannotStopReplacement() async throws {
        let session = CaptureSessionStateMachine()
        do {
            try await session.start { _ in throw TestFailure.interrupted }
            XCTFail("Launch failure must propagate")
        } catch TestFailure.interrupted {}
        let idle = await session.state
        XCTAssertEqual(idle, .idle)
        try await session.start { _ in {} }
        let failed = await session.didFail(token: 2, error: TestFailure.interrupted)
        XCTAssertTrue(failed)
        try await session.start { _ in {} }
        let stale = await session.didFail(token: 2, error: TestFailure.interrupted)
        let running = await session.state
        XCTAssertFalse(stale)
        XCTAssertEqual(running, .running)
        await session.stop()
    }

    func testFailureBeforeLaunchCompletesCannotCommitBrokenStream() async throws {
        let session = CaptureSessionStateMachine()
        let recorder = ShutdownRecorder()
        do {
            try await session.start { token in
                let notify = await session.didFail(token: token, error: TestFailure.interrupted)
                XCTAssertFalse(notify)
                return { await recorder.record() }
            }
            XCTFail("A failed stream must not reach running")
        } catch TestFailure.interrupted {}
        let count = await recorder.count
        let state = await session.state
        XCTAssertEqual(count, 1)
        XCTAssertEqual(state, .idle)
    }

    private enum TestFailure: Error { case interrupted }

    private actor ShutdownRecorder {
        private(set) var count = 0
        func record() { count += 1 }
    }
}
