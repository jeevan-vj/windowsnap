import Foundation
import AppKit
import WindowSnapCapture

@MainActor
final class RegionShareController: NSObject {

    static let shared = RegionShareController(manager: .shared)

    enum Selection: Equatable {
        case region, reselectRegion, newZone, editZone(UUID)
    }

    private let manager: RegionShareManager
    private let requestPermission: (@escaping (Bool) -> Void) -> Void
    private(set) var selection: Selection?
    private var selectionWindows: [RegionSelectionOverlayWindow] = []
    private var mirrorWindow: RegionMirrorWindow?
    private var virtualCameraCaptureEngine: RegionCaptureEngine?
    private var wantsVirtualCameraCapture = false
    private var virtualCameraGeneration = 0
    private var pendingPresentationMode: RegionSharePresentationMode = .floatingMirror
    private var pendingWantsMirror = true
    private var regionBeforeReselection: ShareRegion?
    private var shouldRestoreMirrorOnCancel = false

    // Screen Zones: multiple persistent named regions, each with its own mirror window.
    private var zoneWindows: [UUID: RegionMirrorWindow] = [:]

    init(
        manager: RegionShareManager,
        requestPermission: @escaping (@escaping (Bool) -> Void) -> Void = ScreenRecordingPermissions.checkPermissionsWithAlert
    ) {
        self.manager = manager
        self.requestPermission = requestPermission
        super.init()
        setupNotifications()
    }

    private func setupNotifications() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(mirrorWindowDidClose(_:)),
            name: NSWindow.willCloseNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(displaysChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    @objc private func displaysChanged() {
        restoreOpenZonesIfNeeded()
    }

    @objc private func mirrorWindowDidClose(_ notification: Notification) {
        guard let window = notification.object as? RegionMirrorWindow,
              window === mirrorWindow else { return }
        mirrorWindow = nil
    }

    func showRegionShare() {
        showRegionShare(mode: .floatingMirror)
    }

    func showVirtualDisplayShare() {
        showRegionShare(mode: .virtualDisplayWindow)
    }

    func enableVirtualCameraShare() {
        wantsVirtualCameraCapture = true
        RegionFrameHub.shared.prepare()
        VirtualCameraExtensionManager.shared.activate()

        if let existingRegion = manager.currentRegion,
           manager.isDisplayValid(existingRegion.displayID) {
            startVirtualCameraCapture(for: existingRegion)
        } else {
            manager.clearRegion()
            pendingPresentationMode = .virtualDisplayWindow
            // Camera-only share: don't pop a visible mirror window after selection.
            pendingWantsMirror = false
            startRegionSelection()
        }
    }

    func stopVirtualCameraShare() {
        wantsVirtualCameraCapture = false
        stopVirtualCameraCapture()
    }

    private func showRegionShare(mode: RegionSharePresentationMode) {
        pendingPresentationMode = mode
        pendingWantsMirror = true
        if let existingMirror = mirrorWindow {
            existingMirror.updatePresentationMode(mode)
            if existingMirror.isVisible {
                bringMirrorWindowToFront()
                return
            }
        }

        if let existingRegion = manager.currentRegion {
            if manager.isDisplayValid(existingRegion.displayID) {
                startMirrorWithRegion(existingRegion, mode: mode)
            } else {
                AppLog.regionShare.notice("Saved region display is unavailable; starting a new selection")
                manager.clearRegion()
                startRegionSelection()
            }
        } else {
            startRegionSelection()
        }
    }

    func startRegionSelection() {
        requestSelection(.region)
    }

    func selectNewRegion() {
        requestSelection(.reselectRegion)
    }

    private func requestSelection(_ target: Selection) {
        guard selection == nil else { return }
        selection = target
        requestPermission { [weak self] granted in
            guard let self, self.selection == target else { return }
            guard granted else {
                self.selection = nil
                AppLog.permissions.notice("Screen recording permission is not granted")
                return
            }
            // Leave existing windows and streams untouched until the grant is confirmed.
            switch target {
            case .reselectRegion:
                self.regionBeforeReselection = self.manager.currentRegion
                self.pendingWantsMirror = self.mirrorWindow != nil
                self.shouldRestoreMirrorOnCancel = self.mirrorWindow != nil
                self.mirrorWindow?.stopCapture()
                self.mirrorWindow?.orderOut(nil)
                self.stopVirtualCameraCapture()
            case .editZone(let id):
                guard self.manager.zone(id: id) != nil else {
                    self.selection = nil
                    return
                }
                self.zoneWindows[id]?.stopCapture()
                self.zoneWindows[id]?.orderOut(nil)
            case .region, .newZone:
                break
            }
            self.showSelectionOverlay()
        }
    }

    func closeMirrorWindow() {
        mirrorWindow?.close()
        mirrorWindow = nil
    }

    private func closeSelectionOverlay() {
        for window in selectionWindows {
            window.close()
        }
        selectionWindows.removeAll()
    }

    private func showSelectionOverlay() {
        let displays = manager.getAllDisplays()
        guard !displays.isEmpty else {
            regionSelectionDidCancel()
            return
        }
        manager.setState(.selecting)

        for displayID in displays {
            let overlay = RegionSelectionOverlayWindow(displayID: displayID)
            overlay.selectionDelegate = self
            overlay.orderFront(nil)
            selectionWindows.append(overlay)
        }

        // Make the overlay on the display under the cursor key so it receives ESC/focus.
        let keyDisplay = manager.getDisplayUnderCursor() ?? CGMainDisplayID()
        if let keyOverlay = selectionWindows.first(where: { $0.displayID == keyDisplay }) ?? selectionWindows.first {
            keyOverlay.makeKeyAndOrderFront(nil)
        }

        NSApp.activate(ignoringOtherApps: true)
    }

    private func startMirrorWithRegion(_ region: ShareRegion, mode: RegionSharePresentationMode) {
        if ScreenRecordingPermissions.hasPermissions() {
            createAndShowMirrorWindow(for: region, mode: mode)
        } else {
            requestPermission { [weak self] hasPermission in
                if hasPermission {
                    self?.createAndShowMirrorWindow(for: region, mode: mode)
                } else {
                    AppLog.permissions.notice("Screen recording permission is not granted")
                    self?.manager.setState(.idle)
                }
            }
        }
    }

    private func createAndShowMirrorWindow(for region: ShareRegion, mode: RegionSharePresentationMode) {
        if let existingMirror = mirrorWindow {
            existingMirror.updatePresentationMode(mode)
            existingMirror.updateRegion(region)
            existingMirror.makeKeyAndOrderFront(nil)
            existingMirror.startCapture()
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = RegionMirrorWindow(region: region, presentationMode: mode)
        window.makeKeyAndOrderFront(nil)
        window.startCapture()
        mirrorWindow = window
        NSApp.activate(ignoringOtherApps: true)
    }

    private func startVirtualCameraCapture(for region: ShareRegion) {
        guard wantsVirtualCameraCapture else { return }

        guard let displayBounds = manager.getDisplayBounds(for: region.displayID) else {
            manager.clearRegion()
            RegionFrameHub.shared.markInactive()
            return
        }

        if !ScreenRecordingPermissions.hasPermissions() {
            requestPermission { [weak self] hasPermission in
                if hasPermission {
                    self?.startVirtualCameraCapture(for: region)
                } else {
                    RegionFrameHub.shared.markInactive()
                    self?.manager.setState(.idle)
                }
            }
            return
        }

        virtualCameraGeneration += 1
        let generation = virtualCameraGeneration
        let absoluteRect = region.absoluteRect(for: displayBounds)
        let oldEngine = virtualCameraCaptureEngine
        oldEngine?.frameSink = nil
        oldEngine?.requestStop()

        let engine = RegionCaptureEngine(displayID: region.displayID, cropRect: absoluteRect, frameRate: 30)
        engine.frameSink = RegionFrameHub.shared.beginSession()
        virtualCameraCaptureEngine = engine

        Task { [weak self] in
            await oldEngine?.stopCapture()
            guard let controller = self, controller.virtualCameraGeneration == generation,
                  controller.wantsVirtualCameraCapture, controller.virtualCameraCaptureEngine === engine else { return }

            do {
                try await engine.startCapture()
                await MainActor.run {
                    guard controller.virtualCameraGeneration == generation,
                          controller.wantsVirtualCameraCapture,
                          controller.virtualCameraCaptureEngine === engine else {
                        engine.frameSink = nil
                        Task { await engine.stopCapture() }
                        return
                    }
                    controller.manager.setState(.streaming)
                }
            } catch {
                await MainActor.run {
                    engine.frameSink = nil
                    if controller.virtualCameraCaptureEngine === engine {
                        controller.virtualCameraCaptureEngine = nil
                    }
                    guard controller.virtualCameraGeneration == generation else { return }
                    RegionFrameHub.shared.markInactive()
                    controller.manager.setState(.idle)
                    AppLog.regionShare.error("Failed to start virtual camera capture: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    private func stopVirtualCameraCapture() {
        virtualCameraGeneration += 1
        guard let engine = virtualCameraCaptureEngine else {
            RegionFrameHub.shared.markInactive()
            return
        }

        engine.frameSink = nil
        engine.requestStop()
        virtualCameraCaptureEngine = nil
        RegionFrameHub.shared.markInactive()
        Task {
            await engine.stopCapture()
        }
    }

    func recoverVirtualCameraAfterWake() {
        guard wantsVirtualCameraCapture,
              let region = manager.currentRegion else { return }

        // Wake is not a user action: never prompt or show permission UI here.
        guard ScreenRecordingPermissions.hasPermissions() else {
            ScreenRecordingPermissions.logDiagnostics(reason: "virtual camera wake without grant")
            stopVirtualCameraShare()
            manager.setState(.idle)
            return
        }

        if manager.isDisplayValid(region.displayID) {
            startVirtualCameraCapture(for: region)
        } else {
            manager.clearRegion()
            stopVirtualCameraShare()
        }
    }

    private func bringMirrorWindowToFront() {
        mirrorWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Screen Zones

    /// Starts selecting the area for a brand-new zone.
    func addZone() {
        requestSelection(.newZone)
    }

    /// Re-selects the capture area of an existing zone (may move it to another display).
    func reselectZoneArea(_ id: UUID) {
        guard manager.zone(id: id) != nil else { return }
        requestSelection(.editZone(id))
    }

    /// Tracks live windows. The saved flag records intent across display disconnects.
    func isZoneOpen(_ id: UUID) -> Bool {
        zoneWindows[id] != nil
    }

    func showZone(_ id: UUID) {
        guard let zone = manager.zone(id: id) else { return }
        guard manager.isDisplayValid(zone.displayID) else {
            closeZoneWindow(id)
            AppLog.regionShare.notice("Zone display is unavailable; cannot show zone")
            return
        }
        requestPermission { [weak self] granted in
            guard let self, granted, let current = self.manager.zone(id: id),
                  self.manager.isDisplayValid(current.displayID) else { return }
            self.presentZoneWindow(current)
        }
    }

    private func closeZoneWindow(_ id: UUID) {
        // Remove ownership first so windowWillClose preserves restore intent.
        zoneWindows.removeValue(forKey: id)?.close()
    }

    func hideZone(_ id: UUID) {
        closeZoneWindow(id)
        manager.setZoneOpen(id: id, isOpen: false)
    }

    func removeZone(_ id: UUID) {
        hideZone(id)
        manager.removeZone(id: id)
    }

    func renameZone(_ id: UUID, to name: String) {
        manager.renameZone(id: id, name: name)
        zoneWindows[id]?.updateTitle(name)
    }

    func showAllZones() {
        requestPermission { [weak self] granted in
            guard let self, granted else { return }
            for zone in self.manager.zones where self.manager.isDisplayValid(zone.displayID) {
                self.presentZoneWindow(zone)
            }
        }
    }

    func hideAllZones() {
        for id in Array(zoneWindows.keys) {
            closeZoneWindow(id)
        }
        manager.markAllZonesClosed()
    }

    /// Restores only missing windows or failed captures, without taking focus.
    func restoreOpenZonesIfNeeded() {
        guard manager.zones.contains(where: { $0.isOpen }) else { return }
        let displays = ScreenRecordingPermissions.hasPermissions() ? Set(manager.getAllDisplays()) : []
        for zone in manager.zones where zone.isOpen && selection != .editZone(zone.id) {
            guard displays.contains(zone.displayID) else {
                closeZoneWindow(zone.id)
                continue
            }
            presentZoneWindow(zone, restoring: true)
        }
    }

    private func presentZoneWindow(_ zone: ShareRegion, restoring: Bool = false) {
        let window: RegionMirrorWindow
        if let existing = zoneWindows[zone.id] {
            window = existing
            window.updateRegion(zone)
        } else {
            window = RegionMirrorWindow(region: zone, presentationMode: .virtualDisplayWindow, title: zone.name)
            window.zoneID = zone.id
            window.mirrorDelegate = self
            zoneWindows[zone.id] = window
            if restoring { window.orderBack(nil) }
        }
        if !restoring {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        window.startCapture(restoring: restoring)
        manager.setZoneOpen(id: zone.id, isOpen: true)
    }

    private func nextZoneName() -> String {
        let existing = Set(manager.zones.map { $0.name })
        var index = manager.zones.count + 1
        var candidate = "Zone \(index)"
        while existing.contains(candidate) {
            index += 1
            candidate = "Zone \(index)"
        }
        return candidate
    }

    private func handleZoneSelectionComplete(editingID: UUID?, displayID: CGDirectDisplayID, normalizedRect: CGRect) {
        if let editingID {
            guard let existing = manager.zone(id: editingID) else {
                manager.setState(.idle)
                return
            }
            let updated = existing.withUpdatedGeometry(displayID: displayID, normalizedRect: normalizedRect)
            manager.updateZone(updated)
            presentZoneWindow(updated)
        } else {
            let zone = ShareRegion(
                displayID: displayID,
                normalizedRect: normalizedRect,
                name: nextZoneName(),
                isOpen: true
            )
            manager.addZone(zone)
            presentZoneWindow(zone)
        }
    }

    func registerShortcut(with shortcutManager: ShortcutManager) {
        let success = shortcutManager.registerGlobalShortcut("ctrl+cmd+r") { [weak self] in
            self?.showRegionShare()
        }

        if success {
            AppLog.shortcuts.info("Region Share shortcut registered")
        } else {
            AppLog.shortcuts.error("Failed to register Region Share shortcut")
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }
}

extension RegionShareController: RegionSelectionDelegate {
    func regionSelectionDidComplete(displayID: CGDirectDisplayID, rect: CGRect) {
        guard let selection else { return }
        self.selection = nil
        closeSelectionOverlay()

        guard let displayBounds = manager.getDisplayBounds(for: displayID) else {
            AppLog.regionShare.error("Could not get display bounds for selection")
            abortSelectionWithoutNewRegion(selection)
            return
        }

        let boundedRect = rect.intersection(displayBounds)
        guard boundedRect.width >= 50 && boundedRect.height >= 50 else {
            abortSelectionWithoutNewRegion(selection)
            return
        }

        let normalizedRect = ShareRegion.normalizedRect(from: boundedRect, in: displayBounds)

        switch selection {
        case .newZone:
            handleZoneSelectionComplete(editingID: nil, displayID: displayID, normalizedRect: normalizedRect)
            return
        case .editZone(let id):
            handleZoneSelectionComplete(editingID: id, displayID: displayID, normalizedRect: normalizedRect)
            return
        case .region, .reselectRegion:
            break
        }

        let region = ShareRegion(displayID: displayID, normalizedRect: normalizedRect)

        regionBeforeReselection = nil
        shouldRestoreMirrorOnCancel = false
        manager.setRegion(region)
        if pendingWantsMirror {
            createAndShowMirrorWindow(for: region, mode: pendingPresentationMode)
        }
        if wantsVirtualCameraCapture {
            startVirtualCameraCapture(for: region)
        }
    }

    func regionSelectionDidCancel() {
        guard let selection else { return }
        self.selection = nil
        closeSelectionOverlay()
        abortSelectionWithoutNewRegion(selection)
        AppLog.regionShare.info("Region selection cancelled")
    }

    private func abortSelectionWithoutNewRegion(_ selection: Selection) {
        manager.setState(.idle)
        if case .editZone(let id) = selection, let zone = manager.zone(id: id), isZoneOpen(id) {
            if manager.isDisplayValid(zone.displayID), ScreenRecordingPermissions.hasPermissions() {
                presentZoneWindow(zone)
            } else {
                closeZoneWindow(id)
            }
            return
        }

        if selection == .reselectRegion, let previous = regionBeforeReselection {
            manager.setRegion(previous)
            if shouldRestoreMirrorOnCancel {
                createAndShowMirrorWindow(for: previous, mode: pendingPresentationMode)
            }
            if wantsVirtualCameraCapture {
                startVirtualCameraCapture(for: previous)
            }
        }

        regionBeforeReselection = nil
        shouldRestoreMirrorOnCancel = false
    }
}

extension RegionShareController: RegionMirrorWindowDelegate {
    func mirrorWindow(_ window: RegionMirrorWindow, didPersistFrame frame: CGRect) {
        guard let id = window.zoneID else { return }
        manager.updateZoneMirrorFrame(id: id, frame: frame)
    }

    func mirrorWindowDidRequestNewRegion(_ window: RegionMirrorWindow) {
        guard let id = window.zoneID else { return }
        reselectZoneArea(id)
    }

    func mirrorWindowWillClose(_ window: RegionMirrorWindow) {
        guard let id = window.zoneID else { return }
        // User closed the window directly (red button): forget it and remember it's closed.
        if zoneWindows[id] === window {
            zoneWindows[id] = nil
            manager.setZoneOpen(id: id, isOpen: false)
        }
    }
}
