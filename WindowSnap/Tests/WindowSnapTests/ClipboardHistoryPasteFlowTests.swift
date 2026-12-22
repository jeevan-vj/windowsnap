import WindowSnapClipboard
import XCTest
@testable import WindowSnap

final class ClipboardHistoryPasteFlowTests: XCTestCase {
    @MainActor
    func testMissingTargetCopiesAndCancelsEarlierPaste() throws {
        let system = FakePasteEnvironment()
        let executor = ClipboardPasteExecutor(environment: system)
        system.frontmostApplication = 1
        executor.copyAndPaste(item: system.item, previousApp: 1)
        let settle = try XCTUnwrap(system.timer)
        executor.copyAndPaste(item: system.item, previousApp: nil)
        settle()

        XCTAssertEqual(system.copies, 2)
        XCTAssertTrue(system.activations.isEmpty)
        XCTAssertTrue(system.deliveries.isEmpty)
        XCTAssertNil(system.timer)
        XCTAssertNil(system.observer)
    }

    @MainActor
    func testWrongAppAtTimeoutCancelsAndIgnoresLateActivation() throws {
        let system = FakePasteEnvironment()
        let executor = ClipboardPasteExecutor(environment: system)
        system.frontmostApplication = 2
        executor.copyAndPaste(item: system.item, previousApp: 1)
        let timeout = try XCTUnwrap(system.timer)
        let notify = try XCTUnwrap(system.observer)
        notify(true) // A stale notification cannot confirm the wrong frontmost app.
        timeout()
        system.frontmostApplication = 1
        notify(true)
        timeout()

        XCTAssertEqual(system.activations, [1])
        XCTAssertTrue(system.deliveries.isEmpty)
        XCTAssertNil(system.timer)
        XCTAssertNil(system.observer)
    }

    @MainActor
    func testTimeoutCanRecoverMissedNotificationOnlyAfterFocusCheckAndSettling() throws {
        let system = FakePasteEnvironment()
        let executor = ClipboardPasteExecutor(environment: system)
        executor.copyAndPaste(item: system.item, previousApp: 1)
        let timeout = try XCTUnwrap(system.timer)
        system.frontmostApplication = 1
        timeout()
        XCTAssertTrue(system.deliveries.isEmpty)
        let settle = try XCTUnwrap(system.timer)
        settle()
        XCTAssertEqual(system.deliveries, [1])
    }

    @MainActor
    func testActivationTimeoutAndRepeatedCallbacksDeliverOnce() throws {
        let system = FakePasteEnvironment()
        let executor = ClipboardPasteExecutor(environment: system)
        executor.copyAndPaste(item: system.item, previousApp: 1)
        let timeout = try XCTUnwrap(system.timer)
        let notify = try XCTUnwrap(system.observer)
        system.frontmostApplication = 1
        notify(true)
        let settle = try XCTUnwrap(system.timer)
        notify(true)
        timeout()
        XCTAssertTrue(system.deliveries.isEmpty)
        XCTAssertEqual(system.scheduledDelays, [0.6, 0.06])
        settle()
        settle()
        timeout()
        notify(true)
        XCTAssertEqual(system.deliveries, [1])
        XCTAssertNil(system.timer)
        XCTAssertNil(system.observer)
    }

    @MainActor
    func testFocusLossDuringSettlingCancelsEvenIfTargetReturns() throws {
        let system = FakePasteEnvironment()
        let executor = ClipboardPasteExecutor(environment: system)
        system.frontmostApplication = 1
        executor.copyAndPaste(item: system.item, previousApp: 1)
        let notify = try XCTUnwrap(system.observer)
        let settle = try XCTUnwrap(system.timer)
        notify(false)
        notify(true)
        settle()
        XCTAssertTrue(system.deliveries.isEmpty)
        XCTAssertNil(system.observer)
        XCTAssertNil(system.timer)
    }

    @MainActor
    func testSettlingRechecksFocusWithoutNotifications() throws {
        for otherApp in [2, nil] as [Int?] {
            let system = FakePasteEnvironment()
            let executor = ClipboardPasteExecutor(environment: system)
            system.frontmostApplication = 1
            executor.copyAndPaste(item: system.item, previousApp: 1)
            let settle = try XCTUnwrap(system.timer)
            system.frontmostApplication = otherApp
            settle()
            XCTAssertTrue(system.deliveries.isEmpty)
            XCTAssertNil(system.timer)
            XCTAssertNil(system.observer)
        }
    }

    @MainActor
    func testClipboardChangeInvalidatesWaitingAndSettlingRequests() throws {
        for alreadyFrontmost in [false, true] {
            let system = FakePasteEnvironment()
            let executor = ClipboardPasteExecutor(environment: system)
            system.frontmostApplication = alreadyFrontmost ? 1 : nil
            executor.copyAndPaste(item: system.item, previousApp: 1)
            let callback = try XCTUnwrap(system.timer)
            system.changeCount += 1
            system.frontmostApplication = 1
            callback()
            XCTAssertTrue(system.deliveries.isEmpty)
            XCTAssertNil(system.timer)
            XCTAssertNil(system.observer)
        }
    }

    @MainActor
    func testSupersededCallbacksCannotCancelOrDeliverNewSelectionForSameApp() throws {
        let system = FakePasteEnvironment()
        let executor = ClipboardPasteExecutor(environment: system)
        executor.copyAndPaste(item: system.item, previousApp: 1)
        let oldTimeout = try XCTUnwrap(system.timer)
        let oldObserver = try XCTUnwrap(system.observer)
        system.frontmostApplication = 1
        oldObserver(true)
        let oldSettle = try XCTUnwrap(system.timer)
        executor.copyAndPaste(item: system.item, previousApp: 1)
        let newSettle = try XCTUnwrap(system.timer)
        oldSettle()
        oldObserver(false)
        oldTimeout()
        XCTAssertTrue(system.deliveries.isEmpty)
        newSettle()
        XCTAssertEqual(system.deliveries, [1])
        XCTAssertEqual(system.copies, 2)
    }
}

/// Retain callbacks in tests to simulate work already queued when cancellation runs.
@MainActor
private final class FakePasteEnvironment: ClipboardPasteEnvironment {
    let item = ClipboardHistoryItem(content: "selection", type: .text)
    var frontmostApplication: Int?
    var changeCount = 0
    var copies = 0
    var activations: [Int] = []
    var deliveries: [Int] = []
    var scheduledDelays: [TimeInterval] = []
    var timer: (@MainActor @Sendable () -> Void)?
    var observer: (@MainActor @Sendable (Bool) -> Void)?

    func copy(_ item: ClipboardHistoryItem) -> Int? {
        copies += 1
        changeCount += 1
        return changeCount
    }

    func activate(_ app: Int) {
        XCTAssertGreaterThan(copies, 0)
        XCTAssertNotNil(observer)
        activations.append(app)
    }

    func observeFocus(of app: Int, _ report: @escaping @MainActor @Sendable (Bool) -> Void) -> () -> Void {
        XCTAssertNil(observer)
        observer = report
        return { self.observer = nil }
    }

    func schedule(after delay: TimeInterval, _ action: @escaping @MainActor @Sendable () -> Void) -> () -> Void {
        XCTAssertNil(timer)
        scheduledDelays.append(delay)
        timer = action
        return { self.timer = nil }
    }

    func paste(into app: Int, changeCount: Int) {
        XCTAssertEqual(changeCount, self.changeCount)
        XCTAssertEqual(frontmostApplication, app)
        deliveries.append(app)
    }
}
