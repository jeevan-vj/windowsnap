import AppKit
@testable import WindowSnap
import XCTest

@MainActor
final class PermissionDragPanelTests: XCTestCase {
    private let appURL = URL(fileURLWithPath: "/Test Apps/WindowSnap.app", isDirectory: true)
    private let permissions = DragPermissionProvider()
    private let store = DragOnboardingStore()

    override func setUp() async throws {
        try await super.setUp()
        await MainActor.run { _ = NSApplication.shared }
    }

    func testDragItemWritesBundleFileURLAndUsesProvidedFrame() throws {
        let frame = NSRect(x: 12, y: 18, width: 64, height: 64)
        let item = PermissionDragPanel.dragItem(for: appURL, image: NSImage(size: frame.size), frame: frame)
        let writer = try XCTUnwrap(item.item as? NSURL)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        XCTAssertEqual(item.draggingFrame, frame)
        XCTAssertTrue(pasteboard.writeObjects([writer]))
        XCTAssertEqual(pasteboard.string(forType: .fileURL), appURL.absoluteString)
    }

    func testPanelFitsBesideSettingsOnEitherEdgeOfNegativeOriginDisplay() {
        let panel = PermissionDragPanel(appURL: appURL, onCancel: {})
        let visible = NSRect(x: -1920, y: -320, width: 1920, height: 1080)

        for x in [visible.minX, visible.maxX - 800] {
            let settings = NSRect(x: x, y: -180, width: 800, height: 800)
            panel.position(near: settings, in: visible)

            XCTAssertTrue(visible.contains(panel.frame))
            XCTAssertFalse(panel.frame.intersects(settings))
        }
    }

    func testPanelStaysInsideSmallDisplayWithOrWithoutSettingsFrame() {
        let panel = PermissionDragPanel(appURL: appURL, onCancel: {})
        let visible = NSRect(x: 90, y: 40, width: panel.frame.width + 60, height: panel.frame.height + 60)

        panel.position(near: visible.offsetBy(dx: 40, dy: -120), in: visible)
        XCTAssertTrue(visible.contains(panel.frame))
        panel.position(near: nil, in: visible)
        XCTAssertTrue(visible.contains(panel.frame))
    }

    func testNonBundleAndRemoteURLsOpenSettingsWithoutDragPanelOrPrompt() throws {
        let binary = URL(fileURLWithPath: "/Test Apps/WindowSnap")
        let remote = try XCTUnwrap(URL(string: "https://example.invalid/WindowSnap.app"))
        for url in [binary, remote] {
            let controller = makeController(appURL: url)
            defer { controller.cancelDragSetup() }
            let previousCount = permissions.openSettingsCount

            controller.openSettings()

            XCTAssertEqual(permissions.openSettingsCount, previousCount + 1)
            XCTAssertEqual(permissions.requestCount, 0)
            XCTAssertNil(controller.dragPanel)
        }
    }

    func testCancelRemovesPanelImmediatelyAndAllowsRetryWithoutPrompt() throws {
        let controller = makeController(appURL: appURL)
        defer { controller.cancelDragSetup() }
        controller.openSettings()
        let panel = try XCTUnwrap(controller.dragPanel)
        XCTAssertEqual(permissions.openSettingsCount, 1)

        controller.cancelDragSetup()

        XCTAssertNil(controller.dragPanel)
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(store.accessibilityOnboardingState, .presented)

        controller.openSettings()
        XCTAssertNotNil(controller.dragPanel)
        XCTAssertEqual(permissions.openSettingsCount, 2)
        XCTAssertEqual(permissions.requestCount, 0)
    }

    func testRefreshRecordsGrantBeforePanelFinishesFading() {
        let controller = makeController(appURL: appURL)
        defer { controller.cancelDragSetup() }
        controller.openSettings()
        controller.refreshPermissionStatus()
        XCTAssertEqual(store.accessibilityOnboardingState, .presented)

        permissions.status = .granted
        controller.refreshPermissionStatus()

        XCTAssertEqual(store.accessibilityOnboardingState, .completed)
        XCTAssertNotNil(controller.dragPanel)
    }

    func testPollingDetectsGrantAndDismissesWithoutManualRefresh() async {
        let controller = makeController(appURL: appURL)
        defer { controller.cancelDragSetup() }
        let dismissed = expectation(description: "Onboarding dismissed after grant")
        controller.onDismiss = { dismissed.fulfill() }
        controller.openSettings()
        XCTAssertNotNil(controller.dragPanel)

        permissions.status = .granted
        await fulfillment(of: [dismissed], timeout: 4)

        XCTAssertEqual(store.accessibilityOnboardingState, .completed)
        XCTAssertNil(controller.dragPanel)
        XCTAssertEqual(permissions.openSettingsCount, 1)
        XCTAssertEqual(permissions.requestCount, 0)
    }

    private func makeController(appURL: URL) -> AccessibilityOnboardingWindowController {
        let model = AccessibilityOnboardingModel(permissionProvider: permissions, store: store)
        return AccessibilityOnboardingWindowController(model: model, appURL: appURL)
    }
}

private final class DragPermissionProvider: AccessibilityPermissionProviding {
    var status: AccessibilityAuthorizationStatus = .notGranted
    private(set) var requestCount = 0
    private(set) var openSettingsCount = 0

    func currentStatus() -> AccessibilityAuthorizationStatus { status }
    func requestPermission() { requestCount += 1 }
    func openSystemSettings() { openSettingsCount += 1 }
}

private final class DragOnboardingStore: AccessibilityOnboardingStoring {
    var accessibilityOnboardingState: AccessibilityOnboardingState = .presented
}
