import XCTest
@testable import WindowSnap

/// Property-based coverage for the clipboard "paste at cursor" flow.
///
/// These guard the two pure cores extracted from `ClipboardHistoryPasteCoordinator`:
/// the step ordering (`ClipboardHistoryPastePlanner`) and the activation timing
/// gate (`ClipboardPasteGate`) that fixes the bug where a selected item was copied
/// to the clipboard but never pasted into the previous app.
final class ClipboardHistoryPasteFlowTests: XCTestCase {

    /// Deterministic generator so any failing case is reproducible from the seed.
    private var rng = SeededGenerator(seed: 0xC11B0A2DEADBEEF)

    // MARK: - Planner properties

    func testCopyAlwaysPrecedesPaste() {
        for _ in 0..<2_000 {
            let hasPrev = Bool.random(using: &rng)
            let steps = ClipboardHistoryPastePlanner.steps(hasPreviousApp: hasPrev)

            let copyIndex = steps.firstIndex(of: .copyToPasteboard)
            let pasteIndex = steps.firstIndex(of: .sendPasteKeystroke)

            XCTAssertNotNil(copyIndex, "copy step must exist")
            XCTAssertNotNil(pasteIndex, "paste step must exist")
            if let copyIndex, let pasteIndex {
                XCTAssertLessThan(copyIndex, pasteIndex,
                                  "must copy to the pasteboard before pasting")
            }
        }
    }

    func testStepsHaveExactlyOneCopyAndOnePaste() {
        for _ in 0..<2_000 {
            let steps = ClipboardHistoryPastePlanner.steps(hasPreviousApp: Bool.random(using: &rng))
            XCTAssertEqual(steps.filter { $0 == .copyToPasteboard }.count, 1)
            XCTAssertEqual(steps.filter { $0 == .sendPasteKeystroke }.count, 1)
            XCTAssertEqual(steps.first, .copyToPasteboard)
            XCTAssertEqual(steps.last, .sendPasteKeystroke)
        }
    }

    func testActivationPlannedExactlyWhenPreviousAppKnown() {
        for _ in 0..<2_000 {
            let hasPrev = Bool.random(using: &rng)
            let steps = ClipboardHistoryPastePlanner.steps(hasPreviousApp: hasPrev)
            let activateIndex = steps.firstIndex(of: .activatePreviousApp)

            if hasPrev {
                guard let activateIndex,
                      let copyIndex = steps.firstIndex(of: .copyToPasteboard),
                      let pasteIndex = steps.firstIndex(of: .sendPasteKeystroke) else {
                    return XCTFail("activation step missing when a previous app is known")
                }
                // Activate after copying, before pasting, so the copied content
                // lands in the reactivated app at its cursor.
                XCTAssertLessThan(copyIndex, activateIndex)
                XCTAssertLessThan(activateIndex, pasteIndex)
            } else {
                XCTAssertNil(activateIndex, "must not activate when no previous app is known")
            }
        }
    }

    // MARK: - Timing gate properties

    func testConfirmedActivationAlwaysPastes() {
        for _ in 0..<5_000 {
            let elapsed = TimeInterval.random(in: 0...2, using: &rng)
            let timeout = TimeInterval.random(in: 0...2, using: &rng)
            XCTAssertEqual(
                ClipboardPasteGate.decide(activationConfirmed: true, elapsed: elapsed, timeout: timeout),
                .paste,
                "a confirmed activation must always paste immediately"
            )
        }
    }

    func testUnconfirmedBeforeTimeoutWaitsOtherwisePastes() {
        for _ in 0..<5_000 {
            let timeout = TimeInterval.random(in: 0.01...2, using: &rng)
            let elapsed = TimeInterval.random(in: 0...(timeout * 2), using: &rng)
            let decision = ClipboardPasteGate.decide(
                activationConfirmed: false, elapsed: elapsed, timeout: timeout
            )
            if elapsed >= timeout {
                XCTAssertEqual(decision, .paste, "fallback must paste once the timeout elapses")
            } else {
                XCTAssertEqual(decision, .waitForActivation, "must keep waiting before the timeout")
            }
        }
    }

    func testPasteDecisionIsMonotonicInElapsedTime() {
        for _ in 0..<5_000 {
            let timeout = TimeInterval.random(in: 0.01...2, using: &rng)
            let early = TimeInterval.random(in: 0...2, using: &rng)
            let later = early + TimeInterval.random(in: 0...2, using: &rng)

            let earlyDecision = ClipboardPasteGate.decide(
                activationConfirmed: false, elapsed: early, timeout: timeout
            )
            if earlyDecision == .paste {
                XCTAssertEqual(
                    ClipboardPasteGate.decide(activationConfirmed: false, elapsed: later, timeout: timeout),
                    .paste,
                    "once the gate opens it must stay open as more time elapses"
                )
            }
        }
    }
}

/// Small reproducible RNG (SplitMix64) so property failures are deterministic.
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
