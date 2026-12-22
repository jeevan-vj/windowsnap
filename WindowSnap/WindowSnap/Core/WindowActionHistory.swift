import Foundation
import AppKit
import WindowSnapCore

final class WindowActionHistory {
    static let shared = WindowActionHistory()

    private var cycle = SnapCycle()

    private var undoStack: [WindowState] = []
    private var redoStack: [WindowState] = []
    private let maxHistorySize = 50

    struct WindowState {
        let windowInfo: WindowInfo
        let frame: CGRect
        let timestamp: Date
        let actionName: String

        init(window: WindowInfo, frame: CGRect, action: String) {
            self.windowInfo = window
            self.frame = frame
            self.timestamp = Date()
            self.actionName = action
        }
    }

    private init() {}

    func getNextCyclePosition(for position: GridPosition, window: WindowInfo) -> GridPosition {
        cycle.next(position, window: getWindowIdentifier(window), at: ProcessInfo.processInfo.systemUptime)
    }

    private func getWindowIdentifier(_ window: WindowInfo) -> String {
        return "\(window.applicationName)_\(window.windowTitle)_\(window.processID)"
    }

    // SPECTACLE PRODUCTIVITY: Undo/Redo methods
    func saveState(before action: String, window: WindowInfo) {
        // Save current window state before performing action
        let state = WindowState(window: window, frame: window.frame, action: action)
        undoStack.append(state)

        // Clear redo stack when new action is performed
        redoStack.removeAll()

        // Limit stack size
        if undoStack.count > maxHistorySize {
            undoStack.removeFirst()
        }

        AppLog.windowManagement.debug("Saved \(action, privacy: .public) state for \(window.windowTitle, privacy: .private) at \(String(describing: window.frame), privacy: .public)")
    }

    func canUndo() -> Bool {
        return !undoStack.isEmpty
    }

    func canRedo() -> Bool {
        return !redoStack.isEmpty
    }

    func undo() -> WindowState? {
        guard !undoStack.isEmpty else {
            AppLog.windowManagement.debug("No actions to undo")
            return nil
        }

        let lastState = undoStack.removeLast()
        let currentFrame = WindowManager.shared.currentAXFrame(of: lastState.windowInfo)
            ?? lastState.windowInfo.frame
        redoStack.append(WindowState(
            window: lastState.windowInfo,
            frame: currentFrame,
            action: "Redo: \(lastState.actionName)"
        ))

        AppLog.windowManagement.info("Undo restoring \(lastState.windowInfo.windowTitle, privacy: .private) to \(String(describing: lastState.frame), privacy: .public)")
        return lastState
    }

    func redo() -> WindowState? {
        guard !redoStack.isEmpty else {
            AppLog.windowManagement.debug("No actions to redo")
            return nil
        }

        let nextState = redoStack.removeLast()
        let currentFrame = WindowManager.shared.currentAXFrame(of: nextState.windowInfo)
            ?? nextState.windowInfo.frame
        undoStack.append(WindowState(
            window: nextState.windowInfo,
            frame: currentFrame,
            action: nextState.actionName
        ))

        AppLog.windowManagement.info("Redo restoring \(nextState.windowInfo.windowTitle, privacy: .private) to \(String(describing: nextState.frame), privacy: .public)")
        return nextState
    }

    func getUndoDescription() -> String? {
        return undoStack.last?.actionName
    }

    func getRedoDescription() -> String? {
        return redoStack.last?.actionName
    }
}
