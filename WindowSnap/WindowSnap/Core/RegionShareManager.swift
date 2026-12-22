import Foundation
import AppKit
import WindowSnapCapture

enum RegionShareState {
    case idle
    case selecting
    case streaming
}

@MainActor
final class RegionShareManager {
    static let shared = RegionShareManager()
    
    private let userDefaults: UserDefaults
    private let storageKey = "WindowSnap_RegionShareSingleRegion"
    private let zonesStorageKey = "WindowSnap_RegionShareZones"
    
    private(set) var currentRegion: ShareRegion?
    private(set) var state: RegionShareState = .idle

    /// Persistent set of named screen zones, each shown as its own mirror window.
    private(set) var zones: [ShareRegion] = []
    
    var onStateChanged: ((RegionShareState) -> Void)?
    var onRegionChanged: ((ShareRegion?) -> Void)?
    var onZonesChanged: (([ShareRegion]) -> Void)?
    
    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        loadRegion()
        validateRegionDisplay()
        loadZones()
    }
    
    private func loadRegion() {
        guard let data = userDefaults.data(forKey: storageKey) else {
            currentRegion = nil
            return
        }
        
        do {
            currentRegion = try JSONDecoder().decode(ShareRegion.self, from: data)
            AppLog.regionShare.info("Loaded saved region for display \(self.currentRegion?.displayID ?? 0)")
        } catch {
            AppLog.regionShare.error("Failed to load region: \(error.localizedDescription, privacy: .public)")
            currentRegion = nil
        }
    }
    
    private func validateRegionDisplay() {
        guard let region = currentRegion else { return }
        
        let activeDisplays = getAllDisplays()
        if !activeDisplays.contains(region.displayID) {
            AppLog.regionShare.notice("Saved region display \(region.displayID) is unavailable; clearing region")
            clearRegion()
        }
    }
    
    func isDisplayValid(_ displayID: CGDirectDisplayID) -> Bool {
        return getAllDisplays().contains(displayID)
    }
    
    private func saveRegion() {
        guard let region = currentRegion else {
            userDefaults.removeObject(forKey: storageKey)
            return
        }
        
        do {
            let data = try JSONEncoder().encode(region)
            userDefaults.set(data, forKey: storageKey)
            AppLog.regionShare.info("Saved region for display \(region.displayID)")
        } catch {
            AppLog.regionShare.error("Failed to save region: \(error.localizedDescription, privacy: .public)")
        }
    }
    
    func setRegion(_ region: ShareRegion) {
        currentRegion = region
        saveRegion()
        onRegionChanged?(region)
        AppLog.regionShare.info("Region set: \(String(describing: region.normalizedRect), privacy: .public)")
    }
    
    func clearRegion() {
        currentRegion = nil
        saveRegion()
        onRegionChanged?(nil)
        AppLog.regionShare.info("Region cleared")
    }
    
    func updateMirrorWindowFrame(_ frame: CGRect) {
        guard let region = currentRegion else { return }
        currentRegion = region.withUpdatedMirrorFrame(frame)
        saveRegion()
    }

    // MARK: - Screen Zones

    private func loadZones() {
        guard let data = userDefaults.data(forKey: zonesStorageKey) else {
            zones = []
            return
        }
        do {
            zones = try JSONDecoder().decode([ShareRegion].self, from: data)
            AppLog.regionShare.info("Loaded \(self.zones.count) screen zone(s)")
        } catch {
            AppLog.regionShare.error("Failed to load zones: \(error.localizedDescription, privacy: .public)")
            zones = []
        }
    }

    private func saveZones() {
        do {
            let data = try JSONEncoder().encode(zones)
            userDefaults.set(data, forKey: zonesStorageKey)
        } catch {
            AppLog.regionShare.error("Failed to save zones: \(error.localizedDescription, privacy: .public)")
        }
        onZonesChanged?(zones)
    }

    func zone(id: UUID) -> ShareRegion? {
        zones.first { $0.id == id }
    }

    func addZone(_ zone: ShareRegion) {
        zones.append(zone)
        saveZones()
        AppLog.regionShare.info("Zone added: \(zone.name, privacy: .public)")
    }

    func updateZone(_ zone: ShareRegion) {
        guard let index = zones.firstIndex(where: { $0.id == zone.id }) else { return }
        zones[index] = zone
        saveZones()
    }

    func removeZone(id: UUID) {
        zones.removeAll { $0.id == id }
        saveZones()
        AppLog.regionShare.info("Zone removed")
    }

    func renameZone(id: UUID, name: String) {
        guard let index = zones.firstIndex(where: { $0.id == id }) else { return }
        zones[index].name = name
        saveZones()
    }

    func setZoneOpen(id: UUID, isOpen: Bool) {
        guard let index = zones.firstIndex(where: { $0.id == id }), zones[index].isOpen != isOpen else { return }
        zones[index].isOpen = isOpen
        saveZones()
    }

    /// Clears restore intent even for zones without a connected display or a live window.
    func markAllZonesClosed() {
        guard zones.contains(where: { $0.isOpen }) else { return }
        for index in zones.indices { zones[index].isOpen = false }
        saveZones()
    }

    func updateZoneMirrorFrame(id: UUID, frame: CGRect) {
        guard let index = zones.firstIndex(where: { $0.id == id }) else { return }
        guard zones[index].lastMirrorWindowFrame != frame else { return }
        zones[index].lastMirrorWindowFrame = frame
        saveZones()
    }
    
    func setState(_ newState: RegionShareState) {
        state = newState
        onStateChanged?(newState)
        AppLog.regionShare.debug("State changed: \(String(describing: newState), privacy: .public)")
    }
    
    func getDisplayBounds(for displayID: CGDirectDisplayID) -> CGRect? {
        Self.getDisplayBounds(for: displayID)
    }

    nonisolated static func getDisplayBounds(for displayID: CGDirectDisplayID) -> CGRect? {
        let displayBounds = CGDisplayBounds(displayID)
        guard displayBounds.width > 0 && displayBounds.height > 0 else {
            return nil
        }
        return displayBounds
    }
    
    func getActiveDisplayID() -> CGDirectDisplayID {
        if let region = currentRegion, isDisplayValid(region.displayID) {
            return region.displayID
        }
        return CGMainDisplayID()
    }
    
    func getAllDisplays() -> [CGDirectDisplayID] {
        var displayCount: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &displayCount)
        
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        CGGetActiveDisplayList(displayCount, &displays, &displayCount)
        
        return displays
    }
    
    func getDisplayForPoint(_ point: CGPoint) -> CGDirectDisplayID? {
        for displayID in getAllDisplays() {
            let bounds = CGDisplayBounds(displayID)
            if bounds.contains(point) {
                return displayID
            }
        }
        return nil
    }
    
    /// Resolves the display currently under the mouse cursor. Uses NSScreen so the
    /// AppKit (bottom-left origin) mouse location is matched correctly.
    func getDisplayUnderCursor() -> CGDirectDisplayID? {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return number.uint32Value
    }
}
