import AppKit
import Foundation
import WindowSnapClipboard

/// A timeout can recover a missed notification, but never substitutes for focus.
struct ClipboardPasteFlow {
    enum Event: Sendable {
        case checkFocus, lostFocus, activationTimeout, settled
    }

    enum Action {
        case wait, startSettling, cancel, paste
    }

    private enum Phase {
        case waitingForActivation, settling, finished
    }

    let changeCount: Int
    private var phase = Phase.waitingForActivation

    init(changeCount: Int) {
        self.changeCount = changeCount
    }

    /// Consume an observation and decide whether this request can advance.
    mutating func receive(_ event: Event, isFrontmost: Bool, changeCount: Int) -> Action {
        guard phase != .finished else { return .wait }
        guard changeCount == self.changeCount else {
            phase = .finished
            return .cancel
        }

        switch phase {
        case .waitingForActivation:
            guard event == .checkFocus || event == .activationTimeout else { return .wait }
            if isFrontmost {
                phase = .settling
                return .startSettling
            }
            guard event == .activationTimeout else { return .wait }
            phase = .finished
            return .cancel
        case .settling:
            // A switch away and back invalidates the original confirmation.
            guard event != .lostFocus, isFrontmost else {
                phase = .finished
                return .cancel
            }
            guard event == .settled else { return .wait }
            phase = .finished
            return .paste
        case .finished:
            return .wait
        }
    }
}

/// Provides the effects and observations for a single clipboard selection.
@MainActor
protocol ClipboardPasteEnvironment {
    associatedtype Application: Equatable & Sendable

    var frontmostApplication: Application? { get }
    var changeCount: Int { get }
    func copy(_ item: ClipboardHistoryItem) -> Int?
    func activate(_ app: Application)
    func observeFocus(of app: Application, _ report: @escaping @MainActor @Sendable (Bool) -> Void) -> () -> Void
    func schedule(after delay: TimeInterval, _ action: @escaping @MainActor @Sendable () -> Void) -> () -> Void
    func paste(into app: Application, changeCount: Int)
}

/// Owns one pending paste. Callbacks can outlive cancellation, even for the same app.
@MainActor
final class ClipboardPasteExecutor<Environment: ClipboardPasteEnvironment> {
    private let environment: Environment
    private var generation: UInt64 = 0
    private var flow: ClipboardPasteFlow?
    private var stopObserving: (() -> Void)?
    private var cancelTimer: (() -> Void)?

    init(environment: Environment) {
        self.environment = environment
    }

    /// Copy even when the previous app is unavailable, cancelling any earlier paste.
    func copyAndPaste(item: ClipboardHistoryItem, previousApp: Environment.Application?) {
        generation &+= 1
        let id = generation
        finish()
        guard let count = environment.copy(item), let app = previousApp, generation == id else { return }
        flow = ClipboardPasteFlow(changeCount: count)

        stopObserving = environment.observeFocus(of: app) { [weak self] focused in
            self?.receive(focused ? .checkFocus : .lostFocus, for: app, id: id)
        }
        cancelTimer = environment.schedule(after: 0.6) { [weak self] in
            self?.receive(.activationTimeout, for: app, id: id)
        }
        if environment.frontmostApplication != app {
            environment.activate(app)
        }
        receive(.checkFocus, for: app, id: id)
    }

    private func receive(_ event: ClipboardPasteFlow.Event, for app: Environment.Application, id: UInt64) {
        guard generation == id, let count = flow?.changeCount else { return }
        let isFrontmost = environment.frontmostApplication == app
        let currentCount = environment.changeCount
        guard generation == id,
              let action = flow?.receive(event, isFrontmost: isFrontmost, changeCount: currentCount) else { return }

        switch action {
        case .wait:
            return
        case .startSettling:
            cancelTimer?()
            cancelTimer = environment.schedule(after: 0.06) { [weak self] in
                self?.receive(.settled, for: app, id: id)
            }
        case .cancel:
            finish()
        case .paste:
            finish()
            guard generation == id else { return }
            environment.paste(into: app, changeCount: count)
        }
    }

    private func finish() {
        flow = nil
        cancelTimer?()
        cancelTimer = nil
        stopObserving?()
        stopObserving = nil
    }
}

/// Copies the selection and restores the app that opened clipboard history.
@MainActor
enum ClipboardHistoryPasteCoordinator {
    private static let executor = ClipboardPasteExecutor(environment: SystemPasteEnvironment())

    static func copyAndPaste(item: ClipboardHistoryItem, previousApp: NSRunningApplication?) {
        let target = previousApp.flatMap { app in
            app != .current && !app.isTerminated && app.processIdentifier > 0 ? app : nil
        }
        executor.copyAndPaste(item: item, previousApp: target)
    }
}

@MainActor
private struct SystemPasteEnvironment: ClipboardPasteEnvironment {
    var frontmostApplication: NSRunningApplication? { NSWorkspace.shared.frontmostApplication }
    var changeCount: Int { NSPasteboard.general.changeCount }

    func copy(_ item: ClipboardHistoryItem) -> Int? {
        ClipboardManager.shared.copyToClipboard(item)
        let count = changeCount
        guard NSPasteboard.general.types?.isEmpty == false else { return nil }
        return count
    }

    func activate(_ app: NSRunningApplication) {
        if #available(macOS 14, *) {
            app.activate(options: [])
        } else {
            app.activate(options: .activateIgnoringOtherApps)
        }
    }

    func observeFocus(
        of app: NSRunningApplication,
        _ report: @escaping @MainActor @Sendable (Bool) -> Void
    ) -> () -> Void {
        let center = NSWorkspace.shared.notificationCenter
        let activation = center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let active = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { report(active == app) }
        }
        let deactivation = center.addObserver(
            forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let inactive = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard inactive == app else { return }
            MainActor.assumeIsolated { report(false) }
        }
        return {
            center.removeObserver(activation)
            center.removeObserver(deactivation)
        }
    }

    func schedule(after delay: TimeInterval, _ action: @escaping @MainActor @Sendable () -> Void) -> () -> Void {
        let work = DispatchWorkItem { MainActor.assumeIsolated { action() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        return { work.cancel() }
    }

    func paste(into app: NSRunningApplication, changeCount: Int) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false) else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand

        // Compare application identity before using the PID, which macOS can reuse.
        let pid = app.processIdentifier
        guard pid > 0, !app.isTerminated, self.changeCount == changeCount, frontmostApplication == app else { return }
        down.postToPid(pid)
        up.postToPid(pid)
    }
}
