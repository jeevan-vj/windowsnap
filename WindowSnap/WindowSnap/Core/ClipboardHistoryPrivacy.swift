import AppKit
import Foundation

extension Notification.Name {
    static let clipboardHistoryDidClear = Notification.Name("ClipboardHistoryDidClear")
    static let clipboardHistoryDidChange = Notification.Name("ClipboardHistoryDidChange")
    static let clipboardPauseStateDidChange = Notification.Name("ClipboardPauseStateDidChange")
}

final class ClipboardPauseStateObserver {
    private let notificationCenter: NotificationCenter
    private var token: NSObjectProtocol?

    init(
        notificationCenter: NotificationCenter = .default,
        handler: @escaping (Bool) -> Void
    ) {
        self.notificationCenter = notificationCenter
        token = notificationCenter.addObserver(
            forName: .clipboardPauseStateDidChange,
            object: nil,
            queue: nil
        ) { notification in
            guard let isPaused = notification.userInfo?["isPaused"] as? Bool else { return }
            handler(isPaused)
        }
    }

    deinit {
        if let token { notificationCenter.removeObserver(token) }
    }
}
