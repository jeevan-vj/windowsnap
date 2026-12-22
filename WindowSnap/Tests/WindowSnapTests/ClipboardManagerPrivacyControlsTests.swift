import AppKit
import Foundation
@testable import WindowSnap
import XCTest
import WindowSnapClipboard

final class ClipboardManagerPrivacyControlsTests: XCTestCase {
    private var pasteboard: NSPasteboard!
    private var temporaryDirectory: URL!
    private var userDefaults: UserDefaults!
    private var suiteName: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        pasteboard = NSPasteboard.withUniqueName()
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipboardManagerPrivacyControlsTests-\(UUID().uuidString)")
        suiteName = "ClipboardManagerPrivacyControlsTests.\(UUID().uuidString)"
        userDefaults = UserDefaults(suiteName: suiteName)!
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDownWithError() throws {
        pasteboard.releaseGlobally()
        userDefaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: temporaryDirectory)
        try super.tearDownWithError()
    }

    func testPauseAndResumePersistMonitoringChoice() {
        let manager = makeManager()

        manager.pauseMonitoring()
        XCTAssertTrue(manager.isMonitoringPaused)

        manager.resumeMonitoring()
        XCTAssertFalse(manager.isMonitoringPaused)
        manager.stopMonitoring()
    }

    func testResumeSkipsEveryPausedChangeAndCapturesTheNextCopy() {
        let manager = makeManager()
        defer { manager.shutdown() }
        manager.startMonitoring()
        manager.pauseMonitoring()
        write("first paused copy")
        manager.captureClipboardIfChanged()
        write("last paused copy")
        manager.resumeMonitoring()
        manager.captureClipboardIfChanged()
        XCTAssertTrue(manager.getHistory().isEmpty)

        write("after resume")
        manager.captureClipboardIfChanged()
        XCTAssertEqual(manager.getHistory().map(\.content), ["after resume"])
        manager.copyToClipboard(makeItem(content: "own write"))
        manager.captureClipboardIfChanged()
        XCTAssertEqual(manager.getHistory().map(\.content), ["after resume"])
    }

    func testShutdownDrainsQueuedCaptureAndFlushesPendingSaveOnce() throws {
        let manager = makeManager()
        let store = makeStore()
        manager.startMonitoring()
        write("queued at quit")
        manager.captureClipboardIfChanged()
        manager.shutdown()
        XCTAssertEqual(store.load().map(\.content), ["queued at quit"])
        write("after shutdown")
        manager.captureClipboardIfChanged()
        XCTAssertEqual(manager.getHistory().map(\.content), ["queued at quit"])
        try store.clear()
        manager.shutdown()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.historyURL.path))
    }

    func testShutdownDoesNotRecreateClearedOrSessionOnlyHistory() {
        let manager = makeManager()
        let store = makeStore()
        manager.startMonitoring()
        write("clear before shutdown")
        manager.captureClipboardIfChanged()
        manager.clearHistory()
        manager.shutdown()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.historyURL.path))
        manager.retention = .sessionOnly
        manager.startMonitoring()
        write("keep in memory")
        manager.captureClipboardIfChanged()
        manager.shutdown()
        XCTAssertEqual(manager.getHistory().map(\.content), ["keep in memory"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.historyURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.backupURL.path))
    }

    func testPreviewsDefaultOffAndRemoveLegacyMetadataWithoutContactingSites() throws {
        let store = makeStore()
        let item = ClipboardHistoryItem(content: "https://example.invalid/old", type: .url,
                                        isPinned: true, urlTitle: "Old", faviconData: "icon")
        try store.save([item])
        let manager = makeManager()
        defer { manager.shutdown() }
        XCTAssertFalse(manager.urlPreviewsEnabled)
        let old = try XCTUnwrap(store.load().first)
        XCTAssertEqual(old.id, item.id)
        XCTAssertTrue(old.isPinned)
        XCTAssertNil(old.urlTitle)
        XCTAssertNil(old.faviconData)
        manager.startMonitoring()
        write("https://example.invalid/new")
        manager.captureClipboardIfChanged()
        XCTAssertEqual(manager.getHistory().filter { $0.type == .url }.count, 2)
    }

    func testOptInAppliesOnlyToNewLinksAndDisablePurgesSavedPreviews() throws {
        let center = NotificationCenter()
        let updated = expectation(description: "preview applied")
        let manager = ClipboardManager(store: makeStore(), userDefaults: userDefaults,
                                       notificationCenter: center, pasteboard: pasteboard) {
            StubMetadataService { url in
                XCTAssertEqual(url.path, "/new")
                return .init(title: "New", faviconBase64: "icon")
            }
        }
        defer { manager.shutdown() }
        manager.startMonitoring()
        write("https://example.invalid/old")
        manager.captureClipboardIfChanged()
        manager.urlPreviewsEnabled = true
        XCTAssertTrue(userDefaults.bool(forKey: ClipboardManager.urlPreviewsDefaultsKey))
        let token = center.addObserver(forName: .clipboardHistoryDidChange, object: nil, queue: nil) { _ in
            if manager.getHistory().contains(where: { $0.urlTitle == "New" }) { updated.fulfill() }
        }
        defer { center.removeObserver(token) }
        updated.assertForOverFulfill = false
        write("https://example.invalid/new")
        manager.captureClipboardIfChanged()
        wait(for: [updated], timeout: 3)
        manager.urlPreviewsEnabled = false
        let saved = makeStore().load()
        XCTAssertEqual(saved.count, 2)
        XCTAssertTrue(saved.allSatisfy { $0.urlTitle == nil && $0.faviconData == nil })
        XCTAssertFalse(makeManager().urlPreviewsEnabled)
    }

    func testClearDisableAndShutdownCancelRequestsAndDiscardPreviewSessions() {
        for action in ["clear", "disable", "shutdown"] {
            let started = expectation(description: "started before \(action)")
            let cancelled = expectation(description: "cancelled by \(action)")
            let (stream, continuation) = AsyncStream<Void>.makeStream()
            var sessions = 0
            let manager = ClipboardManager(store: makeStore(), userDefaults: userDefaults,
                                           notificationCenter: NotificationCenter(), pasteboard: pasteboard) {
                sessions += 1
                if sessions > 1 { return StubMetadataService { _ in nil } }
                return StubMetadataService { _ in
                    started.fulfill()
                    for await _ in stream {}
                    if Task.isCancelled { cancelled.fulfill() }
                    return .init(title: "Late", faviconBase64: nil)
                }
            }
            manager.clearHistory()
            manager.urlPreviewsEnabled = true
            manager.startMonitoring()
            write("https://example.invalid/\(action)")
            manager.captureClipboardIfChanged()
            wait(for: [started], timeout: 3)
            switch action {
            case "clear": manager.clearHistory()
            case "disable": manager.urlPreviewsEnabled = false
            default: manager.shutdown()
            }
            continuation.finish()
            wait(for: [cancelled], timeout: 3)
            XCTAssertEqual(sessions, 1)
            XCTAssertTrue(manager.getHistory().allSatisfy { $0.urlTitle == nil })
            if action == "clear" { XCTAssertTrue(manager.getHistory().isEmpty) }
            if action != "shutdown" {
                manager.urlPreviewsEnabled = true
                write("https://example.invalid/fresh")
                manager.captureClipboardIfChanged()
                XCTAssertFalse(manager.getHistory().isEmpty)
                XCTAssertEqual(sessions, 2)
            }
            manager.shutdown()
        }
    }

    func testBodyReaderNeverRequestsABytePastItsLimit() async throws {
        let data = try await URLMetadataService.readPrefix(LimitedBytes(), limit: 3)
        XCTAssertEqual(data, Data([1, 2, 3]))
    }

    func testClearAllRemovesMemoryAndPersistentHistory() throws {
        let store = makeStore()
        try store.save([makeItem(content: "remove-me")])
        let manager = makeManager()
        XCTAssertEqual(manager.getHistory().count, 1)

        manager.clearHistory()

        XCTAssertEqual(manager.getHistory().count, 0)
        XCTAssertEqual(store.load().count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.historyURL.path))
    }

    func testDefaultRetentionDoesNotDropOldLegacyEntriesBeforeExplicitChoice() throws {
        let oldItem = ClipboardHistoryItem(
            id: UUID(),
            content: "old-but-not-consented",
            type: .text,
            timestamp: Date(timeIntervalSinceNow: -90 * 86_400),
            preview: "old-but-not-consented",
            isPinned: false
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        userDefaults.set(
            try encoder.encode([oldItem]),
            forKey: ClipboardHistoryStore.legacyDefaultsKey
        )

        let firstLaunch = makeManager()
        XCTAssertEqual(firstLaunch.getHistory().map(\.content), ["old-but-not-consented"])

        let secondLaunch = makeManager()
        XCTAssertEqual(secondLaunch.getHistory().map(\.content), ["old-but-not-consented"])
        XCTAssertTrue(userDefaults.bool(forKey: ClipboardManager.migratedHistoryProtectionDefaultsKey))

        secondLaunch.retention = .sevenDays
        XCTAssertTrue(secondLaunch.getHistory().isEmpty)
        XCTAssertFalse(userDefaults.bool(forKey: ClipboardManager.migratedHistoryProtectionDefaultsKey))
        XCTAssertTrue(userDefaults.bool(forKey: ClipboardManager.explicitRetentionChoiceDefaultsKey))
    }

    func testPauseStateChangeNotifiesAllUIObservers() {
        let manager = makeManager()
        var preferencesStates: [Bool] = []
        var menuStates: [Bool] = []
        let preferencesObserver = ClipboardPauseStateObserver { preferencesStates.append($0) }
        let menuObserver = ClipboardPauseStateObserver { menuStates.append($0) }

        manager.pauseMonitoring()
        manager.resumeMonitoring()
        manager.stopMonitoring()

        XCTAssertEqual(preferencesStates, [true, false])
        XCTAssertEqual(menuStates, [true, false])
        withExtendedLifetime([preferencesObserver, menuObserver]) {}
    }

    @MainActor
    func testManagerClearEventPurgesPresentationCacheSynchronously() throws {
        let center = NotificationCenter()
        let store = makeStore()
        try store.save([makeItem(content: "cached-sensitive-value")])
        let manager = ClipboardManager(
            store: store,
            userDefaults: userDefaults,
            notificationCenter: center,
            pasteboard: pasteboard
        )
        let cache = ClipboardHistoryPresentationCache(notificationCenter: center)
        cache.history = manager.getHistory()
        cache.filteredHistory = cache.history
        cache.displayItems = cache.history.map(ClipboardHistorySectionItem.item)

        manager.clearHistory()

        XCTAssertTrue(cache.history.isEmpty)
        XCTAssertTrue(cache.filteredHistory.isEmpty)
        XCTAssertTrue(cache.displayItems.isEmpty)
    }

    private func write(_ value: String) {
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString(value, forType: .string))
    }

    private func makeManager() -> ClipboardManager {
        ClipboardManager(store: makeStore(), userDefaults: userDefaults, pasteboard: pasteboard) {
            XCTFail("An opted-out capture must not create a preview session")
            return StubMetadataService { _ in nil }
        }
    }

    private func makeStore() -> ClipboardHistoryStore {
        ClipboardHistoryStore(
            applicationSupportDirectory: temporaryDirectory,
            userDefaults: userDefaults
        )
    }

    private func makeItem(content: String) -> ClipboardHistoryItem {
        ClipboardHistoryItem(
            id: UUID(),
            content: content,
            type: .text,
            timestamp: Date(),
            preview: content,
            isPinned: false
        )
    }
}

private final class StubMetadataService: URLMetadataProviding {
    let load: @Sendable (URL) async -> URLMetadataService.Metadata?

    init(load: @escaping @Sendable (URL) async -> URLMetadataService.Metadata?) {
        self.load = load
    }

    func metadata(for url: URL) async -> URLMetadataService.Metadata? {
        await load(url)
    }
}

private struct LimitedBytes: AsyncSequence, AsyncIteratorProtocol {
    typealias Element = UInt8
    private var count: UInt8 = 0

    func makeAsyncIterator() -> Self { self }

    mutating func next() async throws -> UInt8? {
        guard count < 3 else { throw URLError(.dataLengthExceedsMaximum) }
        count += 1
        return count
    }
}
