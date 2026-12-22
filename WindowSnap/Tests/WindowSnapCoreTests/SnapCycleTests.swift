import WindowSnapCore
import XCTest

final class SnapCycleTests: XCTestCase {
    func testLeftHalfCyclesThroughThirdAndTwoThirds() {
        var cycle = SnapCycle()

        XCTAssertEqual(cycle.next(.leftHalf, window: "one", at: 1), .leftHalf)
        XCTAssertEqual(cycle.next(.leftHalf, window: "one", at: 1), .leftThird)
        XCTAssertEqual(cycle.next(.leftHalf, window: "one", at: 1), .leftTwoThirds)
        XCTAssertEqual(cycle.next(.leftHalf, window: "one", at: 1), .leftHalf)
    }

    func testRightHalfCyclesThroughThirdAndTwoThirds() {
        var cycle = SnapCycle()

        XCTAssertEqual(cycle.next(.rightHalf, window: "one", at: 1), .rightHalf)
        XCTAssertEqual(cycle.next(.rightHalf, window: "one", at: 1), .rightThird)
        XCTAssertEqual(cycle.next(.rightHalf, window: "one", at: 1), .rightTwoThirds)
    }

    func testThirdsGroupStillCyclesLeftCenterRight() {
        var cycle = SnapCycle()

        XCTAssertEqual(cycle.next(.leftThird, window: "one", at: 1), .leftThird)
        XCTAssertEqual(cycle.next(.leftThird, window: "one", at: 1), .centerThird)
        XCTAssertEqual(cycle.next(.leftThird, window: "one", at: 1), .rightThird)
    }

    func testCycleResetsAtCooldownBoundary() {
        var cycle = SnapCycle()
        XCTAssertEqual(cycle.next(.leftHalf, window: "one", at: 10), .leftHalf)
        XCTAssertEqual(cycle.next(.leftHalf, window: "one", at: 11.9), .leftThird)
        XCTAssertEqual(cycle.next(.leftHalf, window: "one", at: 13.9), .leftHalf)
    }

    func testSwitchingWindowOrGroupResetsCycle() {
        var cycle = SnapCycle()
        XCTAssertEqual(cycle.next(.rightHalf, window: "one", at: 1), .rightHalf)
        XCTAssertEqual(cycle.next(.rightHalf, window: "two", at: 1.2), .rightHalf)
        XCTAssertEqual(cycle.next(.topHalf, window: "two", at: 1.3), .topHalf)
    }
}
