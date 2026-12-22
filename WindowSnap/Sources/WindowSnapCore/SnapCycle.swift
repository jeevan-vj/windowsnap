import Foundation

/// Tracks consecutive shortcuts using elapsed time, independent of the system clock.
package struct SnapCycle {
    private var last: (window: String, position: GridPosition, time: TimeInterval, count: Int)?

    package init() {}

    package mutating func next(_ position: GridPosition, window: String, at time: TimeInterval) -> GridPosition {
        let count: Int
        if let last, last.window == window, last.position.cycleGroup == position.cycleGroup,
           (0..<2).contains(time - last.time) {
            count = last.count + 1
        } else {
            count = 0
        }
        last = (window, position, time, count)
        return count == 0 ? position : getCyclePosition(for: position, count: count)
    }

    private func getCyclePosition(for position: GridPosition, count: Int) -> GridPosition {
        switch position.cycleGroup {
        case .leftSide:
            let cycle: [GridPosition] = [.leftHalf, .leftThird, .leftTwoThirds]
            return cycle[count % cycle.count]

        case .rightSide:
            let cycle: [GridPosition] = [.rightHalf, .rightThird, .rightTwoThirds]
            return cycle[count % cycle.count]

        case .topSide:
            let cycle: [GridPosition] = [.topHalf, .maximize]
            return cycle[count % cycle.count]

        case .bottomSide:
            let cycle: [GridPosition] = [.bottomHalf, .maximize]
            return cycle[count % cycle.count]

        case .corners:
            // Corners don't cycle, return same position
            return position

        case .center:
            let cycle: [GridPosition] = [.center, .maximize]
            return cycle[count % cycle.count]

        case .thirds:
            let cycle: [GridPosition] = [.leftThird, .centerThird, .rightThird]
            return cycle[count % cycle.count]

        case .none:
            return position
        }
    }

}

private extension GridPosition {
    enum CycleGroup {
        case leftSide, rightSide, topSide, bottomSide, corners, center, thirds, none
    }

    var cycleGroup: CycleGroup {
        switch self {
        case .leftHalf, .leftTwoThirds:
            return .leftSide
        case .rightHalf, .rightTwoThirds:
            return .rightSide
        case .leftThird, .centerThird, .rightThird:
            return .thirds
        case .topHalf:
            return .topSide
        case .bottomHalf:
            return .bottomSide
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            return .corners
        case .center:
            return .center
        case .maximize:
            return .none
        }
    }
}
