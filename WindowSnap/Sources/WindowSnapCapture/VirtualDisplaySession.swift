import CoreGraphics
import Foundation

package enum VirtualDisplayConnectionState: Equatable {
    case disconnected
    case unavailable
    case connecting
    case connected(displayID: CGDirectDisplayID)

    package var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

package enum VirtualDisplayWakeAction: Equatable {
    case none
    case refreshCapture
    case recreate
}

/// Connection state for a single virtual screen, independent of AppKit and SPI.
package struct VirtualDisplaySession: Equatable {
    package init() {}

    package private(set) var state: VirtualDisplayConnectionState = .disconnected
    package private(set) var wantsConnection = false

    package var isConnected: Bool {
        if case .connected = state { return true }
        return false
    }

    package var connectedDisplayID: CGDirectDisplayID? {
        if case .connected(let displayID) = state { return displayID }
        return nil
    }

    package mutating func markUnavailable() {
        state = .unavailable
        wantsConnection = false
    }

    /// Transitions from disconnected to connecting. Returns false if the session cannot start.
    package mutating func beginConnect() -> Bool {
        switch state {
        case .disconnected:
            wantsConnection = true
            state = .connecting
            return true
        case .unavailable, .connecting, .connected:
            return false
        }
    }

    package mutating func didConnect(displayID: CGDirectDisplayID) {
        guard wantsConnection else { return }
        state = .connected(displayID: displayID)
    }

    package mutating func failConnect() {
        wantsConnection = false
        if state != .unavailable {
            state = .disconnected
        }
    }

    /// Keeps reconnect intent after a failed recovery so wake or Connect can retry.
    package mutating func failRecovery() {
        guard wantsConnection else { return }
        if state != .unavailable {
            state = .disconnected
        }
    }

    package mutating func disconnect() {
        wantsConnection = false
        if state != .unavailable {
            state = .disconnected
        }
    }

    /// Decides whether wake recovery should rebuild the display or only restart capture.
    package mutating func recoverAfterWake(isDisplayPresent: Bool) -> VirtualDisplayWakeAction {
        guard wantsConnection else { return .none }
        switch state {
        case .connected:
            if isDisplayPresent {
                return .refreshCapture
            }
            state = .connecting
            return .recreate
        case .connecting:
            return .recreate
        case .disconnected:
            state = .connecting
            return .recreate
        case .unavailable:
            return .none
        }
    }
}
