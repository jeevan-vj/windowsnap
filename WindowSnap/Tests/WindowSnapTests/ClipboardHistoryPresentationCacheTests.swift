import Foundation
@testable import WindowSnap
import XCTest
import WindowSnapClipboard

@MainActor
final class ClipboardHistoryPresentationCacheTests: XCTestCase {
    func testClearNotificationPurgesAllCachedHistoryArraysImmediately() {
        let center = NotificationCenter()
        let item = ClipboardHistoryItem(content: "sensitive cached value", type: .text)
        let cache = ClipboardHistoryPresentationCache(notificationCenter: center)
        cache.history = [item]
        cache.filteredHistory = [item]
        cache.displayItems = [.item(item)]
        cache.selectedIndex = 2
        cache.lastHistoryCount = 1

        center.post(name: .clipboardHistoryDidClear, object: nil)

        XCTAssertTrue(cache.history.isEmpty)
        XCTAssertTrue(cache.filteredHistory.isEmpty)
        XCTAssertTrue(cache.displayItems.isEmpty)
        XCTAssertEqual(cache.selectedIndex, 0)
        XCTAssertEqual(cache.lastHistoryCount, 0)
    }

    func testClearNotificationInvokesWindowRefreshCallbackAfterPurge() {
        let center = NotificationCenter()
        let cache = ClipboardHistoryPresentationCache(notificationCenter: center)
        cache.history = [ClipboardHistoryItem(content: "cached", type: .text)]
        var callbackSawEmptyState = false
        cache.onPurge = { [weak cache] in callbackSawEmptyState = cache?.history.isEmpty == true }

        center.post(name: .clipboardHistoryDidClear, object: nil)

        XCTAssertTrue(callbackSawEmptyState)
    }

    func testDisableRemovesPreviewsBeforeRefreshingOnlyAffectedRows() {
        let center = NotificationCenter()
        let cache = ClipboardHistoryPresentationCache(notificationCenter: center)
        let link = ClipboardHistoryItem(
            content: "https://example.com", type: .url, isPinned: true,
            sourceBundleIdentifier: "com.example.browser", sourceAppName: "Browser"
        )
        let titled = link.withURLMetadata(title: "Page title", faviconData: nil)
        let text = ClipboardHistoryItem(content: "Selected", type: .text)
        let iconOnly = ClipboardHistoryItem(content: "https://example.org", type: .url, faviconData: "icon")
        let plain = ClipboardHistoryItem(content: "https://example.net", type: .url)
        cache.history = [titled, text, iconOnly, plain]
        cache.filteredHistory = cache.history
        cache.displayItems = [.header("Pinned"), .item(titled), .header("Today"), .item(text), .item(iconOnly), .item(plain)]
        cache.selectedIndex = 3
        cache.lastHistoryCount = 4
        var reloads: [IndexSet] = []
        cache.onURLPreviewsRemoved = { [weak cache] rows in
            guard let cache else { return XCTFail("Missing cache") }
            reloads.append(rows)
            XCTAssertNil(cache.history[0].urlTitle)
            XCTAssertNil(cache.filteredHistory[2].faviconData)
            for row in rows {
                guard case .item(let item) = cache.displayItems[row] else { return XCTFail("Unexpected header") }
                XCTAssertNil(item.urlTitle)
                XCTAssertNil(item.faviconData)
            }
        }

        center.post(name: .clipboardURLPreviewsDidDisable, object: nil)
        center.post(name: .clipboardURLPreviewsDidDisable, object: nil)

        XCTAssertEqual(reloads, [IndexSet([1, 4])])
        XCTAssertEqual(cache.selectedIndex, 3)
        XCTAssertEqual(cache.lastHistoryCount, 4)
        XCTAssertEqual(cache.filteredHistory.map(\.id), [link.id, text.id, iconOnly.id, plain.id])
        XCTAssertEqual(cache.history[0].content, link.content)
        XCTAssertEqual(cache.history[0].sourceAppName, link.sourceAppName)
        XCTAssertEqual(cache.history[0].sourceBundleIdentifier, link.sourceBundleIdentifier)
        XCTAssertTrue(cache.history[0].isPinned)
        XCTAssertTrue(cache.matchesHistory([link, text, cache.history[2], plain]))
        XCTAssertFalse(cache.matchesHistory([titled, text, iconOnly, plain]))
        XCTAssertFalse(cache.matchesHistory([link.withPinState(false), text, cache.history[2], plain]))
    }

    func testDisableScrubsFilteredOutLinksWithoutAWindowOrRowReload() {
        let center = NotificationCenter()
        let cache = ClipboardHistoryPresentationCache(notificationCenter: center)
        let link = ClipboardHistoryItem(content: "https://example.com", type: .url)
        cache.history = [link.withURLMetadata(title: "Cached", faviconData: "icon")]
        cache.onURLPreviewsRemoved = { _ in XCTFail("No matching rows") }

        center.post(name: .clipboardURLPreviewsDidDisable, object: nil)

        XCTAssertTrue(cache.matchesHistory([link]))
        XCTAssertTrue(cache.filteredHistory.isEmpty)
        XCTAssertTrue(cache.displayItems.isEmpty)
    }

    func testDisableEvictsOnlyDecodedFaviconsAndClearEvictsBothImageTypes() throws {
        let center = NotificationCenter()
        let cache = ClipboardHistoryPresentationCache(notificationCenter: center)
        let pixel = "R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw=="
        let link = ClipboardHistoryItem(content: "https://example.com", type: .url, faviconData: pixel)
        let image = ClipboardHistoryItem(content: pixel, type: .image, thumbnail: pixel)
        let favicon = try XCTUnwrap(cache.images.image(for: link))
        let thumbnail = try XCTUnwrap(cache.images.image(for: image))
        XCTAssertTrue(cache.images.image(for: link) === favicon)

        center.post(name: .clipboardURLPreviewsDidDisable, object: nil)

        let decodedAgain = try XCTUnwrap(cache.images.image(for: link))
        XCTAssertFalse(decodedAgain === favicon)
        XCTAssertTrue(cache.images.image(for: image) === thumbnail)

        center.post(name: .clipboardHistoryDidClear, object: nil)

        XCTAssertFalse(cache.images.image(for: link) === decodedAgain)
        XCTAssertFalse(cache.images.image(for: image) === thumbnail)
    }
}
