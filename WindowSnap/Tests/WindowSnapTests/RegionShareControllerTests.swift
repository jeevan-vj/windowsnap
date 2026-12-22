import XCTest
@testable import WindowSnap
import WindowSnapCapture

final class RegionShareControllerTests: XCTestCase {
    @MainActor
    func testDeniedZoneSelectionsLeaveNoEditOrReselectionPending() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = RegionShareManager(userDefaults: defaults)
        let zone = ShareRegion(displayID: 0, normalizedRect: .zero, name: "Work", isOpen: true)
        manager.addZone(zone)
        manager.setState(.streaming)
        var requests = 0
        let controller = RegionShareController(manager: manager) { reply in
            requests += 1
            reply(false)
        }
        controller.addZone()
        XCTAssertNil(controller.selection)
        controller.reselectZoneArea(zone.id)
        XCTAssertNil(controller.selection)
        controller.startRegionSelection()
        XCTAssertNil(controller.selection)
        XCTAssertEqual(requests, 3)
        XCTAssertEqual(manager.state, .streaming)
        XCTAssertEqual(manager.zones, [zone])
    }

    @MainActor
    func testHideAllClearsUnavailableZonesAcrossRelaunch() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = RegionShareManager(userDefaults: defaults)
        let zone = ShareRegion(displayID: 0, normalizedRect: .zero, isOpen: true)
        manager.addZone(zone)
        let controller = RegionShareController(manager: manager) { _ in XCTFail("Unexpected permission request") }
        XCTAssertFalse(controller.isZoneOpen(zone.id))
        XCTAssertEqual(manager.zone(id: zone.id)?.isOpen, true)
        controller.hideAllZones()
        let reloaded = RegionShareManager(userDefaults: defaults)
        XCTAssertEqual(reloaded.zone(id: zone.id)?.isOpen, false)
    }
}
