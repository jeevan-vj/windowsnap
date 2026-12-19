import AppKit
import Foundation

/// Ordered side effects needed to surface a clipboard item in the user's app.
enum ClipboardPasteStep: Equatable {
    case copyToPasteboard
    case activatePreviousApp
    case sendPasteKeystroke
}

/// Pure planner for the paste flow. Kept free of AppKit timing so the ordering
/// contract can be property-tested.
enum ClipboardHistoryPastePlanner {
    /// The steps, in order, required to deliver a clipboard item to the frontmost
    /// text cursor. Activation is only planned when a previous app is known.
    static func steps(hasPreviousApp: Bool) -> [ClipboardPasteStep] {
        var steps: [ClipboardPasteStep] = [.copyToPasteboard]
        if hasPreviousApp { steps.append(.activatePreviousApp) }
        steps.append(.sendPasteKeystroke)
        return steps
    }
}

/// Pure decision for when the paste keystroke may be sent after activation was
/// requested. Factored out of the executor so the timing contract is testable.
enum ClipboardPasteGate {
    enum Decision: Equatable {
        case waitForActivation
        case paste
    }

    /// Paste once the target app is confirmed frontmost, or once the fallback
    /// timeout elapses so a missed activation notification never drops the paste.
    static func decide(
        activationConfirmed: Bool,
        elapsed: TimeInterval,
        timeout: TimeInterval
    ) -> Decision {
        if activationConfirmed { return .paste }
        if elapsed >= timeout { return .paste }
        return .waitForActivation
    }
}

enum ClipboardHistoryPasteCoordinator {
    /// Copies the item to the pasteboard, then pastes it into the previous app at
    /// the text cursor once that app is frontmost again.
    static func copyAndPaste(
        item: ClipboardHistoryItem,
        previousApp: NSRunningApplication?
    ) {
        ClipboardManager.shared.copyToClipboard(item)
        ClipboardPasteExecutor.shared.run(previousApp: previousApp)
    }

    static func simulatePaste() {
        let source = CGEventSource(stateID: .hidSystemState)
        if let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true) {
            keyDown.flags = .maskCommand
            keyDown.post(tap: .cghidEventTap)
        }
        if let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false) {
            keyUp.flags = .maskCommand
            keyUp.post(tap: .cghidEventTap)
        }
    }
}

/// Drives the activate-then-paste sequence, waiting for the previous app to
/// actually become frontmost before sending Cmd+V.
///
/// The clipboard history window activates WindowSnap (an accessory app) to take
/// key focus, so on selection the previous app must regain activation before the
/// paste keystroke is delivered. macOS returns activation asynchronously, so a
/// fixed delay races and the paste lands nowhere. This waits for the real
/// activation, with a timeout fallback.
final class ClipboardPasteExecutor {
    static let shared = ClipboardPasteExecutor()

    /// Longest wait for activation before pasting anyway.
    private let activationTimeout: TimeInterval = 0.6
    /// Settle time after activation so the previous app restores first responder.
    private let settleDelay: TimeInterval = 0.06

    private var activationObserver: NSObjectProtocol?
    private var timeoutWorkItem: DispatchWorkItem?
    private var startedAt = Date()

    private init() {}

    func run(previousApp: NSRunningApplication?) {
        guard let app = previousApp else {
            // No app to restore: paste into whatever is frontmost after a short beat.
            schedulePaste(after: settleDelay)
            return
        }

        cancelPending()
        startedAt = Date()

        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let activated = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard activated?.processIdentifier == app.processIdentifier else { return }
            self?.resolve(activationConfirmed: true)
        }

        let timeout = DispatchWorkItem { [weak self] in
            self?.resolve(activationConfirmed: false)
        }
        timeoutWorkItem = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + activationTimeout, execute: timeout)

        app.activate(options: .activateIgnoringOtherApps)

        // If the app is already frontmost no activation notification will fire.
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
            resolve(activationConfirmed: true)
        }
    }

    private func resolve(activationConfirmed: Bool) {
        // Only the first of {notification, timeout, immediate check} should win.
        guard activationObserver != nil || timeoutWorkItem != nil else { return }

        let elapsed = Date().timeIntervalSince(startedAt)
        let decision = ClipboardPasteGate.decide(
            activationConfirmed: activationConfirmed,
            elapsed: elapsed,
            timeout: activationTimeout
        )
        guard decision == .paste else { return }

        cancelPending()
        schedulePaste(after: settleDelay)
    }

    private func schedulePaste(after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            ClipboardHistoryPasteCoordinator.simulatePaste()
        }
    }

    private func cancelPending() {
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
    }
}
