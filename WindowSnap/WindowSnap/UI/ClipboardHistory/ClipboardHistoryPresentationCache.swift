import Foundation
import WindowSnapClipboard

/// Invalidates clipboard payloads and decoded images even while the window is hidden.
@MainActor
final class ClipboardHistoryPresentationCache {
    let images = ClipboardHistoryImageCache()
    var history: [ClipboardHistoryItem] = []
    var filteredHistory: [ClipboardHistoryItem] = []
    var displayItems: [ClipboardHistorySectionItem] = []
    var selectedIndex = 0
    var lastHistoryCount = 0
    var onPurge: (() -> Void)?
    var onURLPreviewsRemoved: ((IndexSet) -> Void)?

    private let notificationCenter: NotificationCenter
    private var clearToken: NSObjectProtocol?
    private var disablePreviewsToken: NSObjectProtocol?

    init(notificationCenter: NotificationCenter = .default) {
        self.notificationCenter = notificationCenter
        clearToken = notificationCenter.addObserver(
            forName: .clipboardHistoryDidClear,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.purge() }
        }
        disablePreviewsToken = notificationCenter.addObserver(
            forName: .clipboardURLPreviewsDidDisable,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.removeURLPreviews() }
        }
    }

    isolated deinit {
        if let clearToken { notificationCenter.removeObserver(clearToken) }
        if let disablePreviewsToken { notificationCenter.removeObserver(disablePreviewsToken) }
    }

    /// The manager also posts a history change after each privacy notification.
    /// For a given capture ID only pin state, timestamp and URL metadata can change.
    func matchesHistory(_ items: [ClipboardHistoryItem]) -> Bool {
        history.elementsEqual(items) {
            $0.id == $1.id && $0.isPinned == $1.isPinned && $0.timestamp == $1.timestamp &&
                $0.urlTitle == $1.urlTitle && $0.faviconData == $1.faviconData
        }
    }

    private func removeURLPreviews() {
        images.removeFavicons()
        history = history.map(Self.removingURLPreview)
        filteredHistory = filteredHistory.map(Self.removingURLPreview)

        var rows = IndexSet()
        for index in displayItems.indices {
            guard case .item(let item) = displayItems[index],
                  item.urlTitle != nil || item.faviconData != nil else { continue }
            displayItems[index] = .item(Self.removingURLPreview(from: item))
            rows.insert(index)
        }
        if !rows.isEmpty { onURLPreviewsRemoved?(rows) }
    }

    private static func removingURLPreview(from item: ClipboardHistoryItem) -> ClipboardHistoryItem {
        guard item.urlTitle != nil || item.faviconData != nil else { return item }
        return ClipboardHistoryItem(
            id: item.id, content: item.content, type: item.type, timestamp: item.timestamp,
            preview: item.preview, thumbnail: item.thumbnail, imageWidth: item.imageWidth,
            imageHeight: item.imageHeight, isPinned: item.isPinned,
            sourceBundleIdentifier: item.sourceBundleIdentifier, sourceAppName: item.sourceAppName
        )
    }

    private func purge() {
        images.removeAll()
        history.removeAll(keepingCapacity: false)
        filteredHistory.removeAll(keepingCapacity: false)
        displayItems.removeAll(keepingCapacity: false)
        selectedIndex = 0
        lastHistoryCount = 0
        onPurge?()
    }
}
