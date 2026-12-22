import AppKit
import Foundation
import WindowSnapCore

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    var onShowAccessibilitySetup: (() -> Void)?
    var onAccessibilityRequired: (() -> Void)?
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var preferencesWindow: PreferencesWindow?
    private var textExpanderWindow: TextExpanderWindow?
    private var customPositionsWindow: CustomPositionsWindow?
    private var workspaceArrangementsWindow: WorkspaceArrangementsWindow?
    private var pauseClipboardMenuItem: NSMenuItem?
    private var clipboardPauseObserver: ClipboardPauseStateObserver?
    private weak var textExpanderEnabledMenuItem: NSMenuItem?
    private var textExpanderStateObserver: NSObjectProtocol?
    private var quickActionItems: [NSMenuItem] = []
    private weak var accessibilitySetupMenuItem: NSMenuItem?
    private weak var connectVirtualScreenMenuItem: NSMenuItem?
    private weak var disconnectVirtualScreenMenuItem: NSMenuItem?
    private weak var screenZonesMenu: NSMenu?

    var menuForTesting: NSMenu? { statusItem.menu }

    override init() {
        super.init()
        setupStatusBar()
        observeClipboardPauseState()
        observeTextExpanderState()
    }

    private func setupStatusBar() {
        guard let button = statusItem.button else { return }

        button.image = Self.makeMenuBarIcon()
        button.imageScaling = .scaleProportionallyDown
        button.setAccessibilityLabel("WindowSnap")

        // Create the menu
        statusItem.menu = createContextMenu()
    }

    static func makeMenuBarIcon() -> NSImage {
        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        let image = NSImage(
            systemSymbolName: "rectangle.3.group",
            accessibilityDescription: "WindowSnap"
        )?.withSymbolConfiguration(configuration)
            ?? makeFallbackMenuBarIcon()

        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }

    private static func makeFallbackMenuBarIcon() -> NSImage {
        NSImage(size: NSSize(width: 18, height: 18), flipped: false) { bounds in
            NSColor.black.setStroke()

            let frame = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 3), xRadius: 1.5, yRadius: 1.5)
            frame.lineWidth = 1.7
            frame.stroke()

            let divider = NSBezierPath()
            divider.move(to: NSPoint(x: bounds.midX, y: bounds.minY + 3))
            divider.line(to: NSPoint(x: bounds.midX, y: bounds.maxY - 3))
            divider.lineWidth = 1.7
            divider.stroke()
            return true
        }
    }

    private func createContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        quickActionItems.removeAll()

        addQuickAction(to: menu, title: "Left Half", position: .leftHalf, key: "\u{F702}", modifiers: [.command, .shift])
        addQuickAction(to: menu, title: "Right Half", position: .rightHalf, key: "\u{F703}", modifiers: [.command, .shift])
        addQuickAction(to: menu, title: "Maximize", position: .maximize, key: "m", modifiers: [.command, .shift])
        addQuickAction(to: menu, title: "Center", position: .center, key: "c", modifiers: [.command, .shift])

        let morePositionsMenu = NSMenu()
        addQuickAction(to: morePositionsMenu, title: "Top Half", position: .topHalf, key: "\u{F700}", modifiers: [.command, .shift])
        addQuickAction(to: morePositionsMenu, title: "Bottom Half", position: .bottomHalf, key: "\u{F701}", modifiers: [.command, .shift])
        morePositionsMenu.addItem(.separator())
        addQuickAction(to: morePositionsMenu, title: "Top Left", position: .topLeft, key: "1", modifiers: [.command, .option])
        addQuickAction(to: morePositionsMenu, title: "Top Right", position: .topRight, key: "2", modifiers: [.command, .option])
        addQuickAction(to: morePositionsMenu, title: "Bottom Left", position: .bottomLeft, key: "3", modifiers: [.command, .option])
        addQuickAction(to: morePositionsMenu, title: "Bottom Right", position: .bottomRight, key: "4", modifiers: [.command, .option])
        morePositionsMenu.addItem(.separator())
        addQuickAction(to: morePositionsMenu, title: "Left Third", position: .leftThird, key: "\u{F702}", modifiers: [.command, .option])
        addQuickAction(to: morePositionsMenu, title: "Right Third", position: .rightThird, key: "\u{F703}", modifiers: [.command, .option])
        addQuickAction(to: morePositionsMenu, title: "Left Two-Thirds", position: .leftTwoThirds, key: "\u{F700}", modifiers: [.command, .option])
        addQuickAction(to: morePositionsMenu, title: "Right Two-Thirds", position: .rightTwoThirds, key: "\u{F701}", modifiers: [.command, .option])
        let morePositionsItem = NSMenuItem(title: "More Positions", action: nil, keyEquivalent: "")
        morePositionsItem.submenu = morePositionsMenu
        menu.addItem(morePositionsItem)

        menu.addItem(NSMenuItem.separator())

        // RECTANGLE PRO FEATURE: Custom Positions
        let customPositionsItem = NSMenuItem(title: "Custom Positions…", action: #selector(showCustomPositions), keyEquivalent: "")
        customPositionsItem.target = self
        menu.addItem(customPositionsItem)

        // RECTANGLE PRO FEATURE: Workspace Arrangements
        let workspaceArrangementsItem = NSMenuItem(title: "Workspace Arrangements…", action: #selector(showWorkspaceArrangements), keyEquivalent: "")
        workspaceArrangementsItem.target = self
        menu.addItem(workspaceArrangementsItem)

        // TEXT EXPANDER FEATURE: Quick toggle and settings access
        let textExpanderMenu = NSMenu()

        let textExpanderEnabledItem = NSMenuItem(title: "Enable Text Expander", action: #selector(toggleTextExpander(_:)), keyEquivalent: "")
        textExpanderEnabledItem.target = self
        textExpanderEnabledItem.state = TextExpanderManager.shared.isEnabled ? .on : .off
        textExpanderMenu.addItem(textExpanderEnabledItem)
        self.textExpanderEnabledMenuItem = textExpanderEnabledItem

        textExpanderMenu.addItem(NSMenuItem.separator())

        let textExpanderSettingsItem = NSMenuItem(title: "Manage Snippets…", action: #selector(showTextExpanderSettings), keyEquivalent: "")
        textExpanderSettingsItem.target = self
        textExpanderMenu.addItem(textExpanderSettingsItem)

        let textExpanderItem = NSMenuItem(title: "Text Expander", action: nil, keyEquivalent: "")
        textExpanderItem.submenu = textExpanderMenu
        menu.addItem(textExpanderItem)

        let clipboardMenu = NSMenu()
        let showClipboardItem = NSMenuItem(
            title: "Show Clipboard History",
            action: #selector(showClipboardHistory),
            keyEquivalent: "v"
        )
        showClipboardItem.keyEquivalentModifierMask = [.command, .shift]
        showClipboardItem.target = self
        clipboardMenu.addItem(showClipboardItem)
        clipboardMenu.addItem(.separator())

        let pauseClipboardItem = NSMenuItem(
            title: "Pause History",
            action: #selector(toggleClipboardHistory(_:)),
            keyEquivalent: ""
        )
        pauseClipboardItem.target = self
        pauseClipboardItem.state = ClipboardManager.shared.isMonitoringPaused ? .on : .off
        pauseClipboardItem.setAccessibilityLabel("Pause clipboard history monitoring")
        clipboardMenu.addItem(pauseClipboardItem)
        self.pauseClipboardMenuItem = pauseClipboardItem

        let clipboardItem = NSMenuItem(title: "Clipboard History", action: nil, keyEquivalent: "")
        clipboardItem.submenu = clipboardMenu
        menu.addItem(clipboardItem)

        // REGION SHARE FEATURE: Screen region sharing for video calls
        let regionShareMenu = NSMenu()

        let showRegionItem = NSMenuItem(title: "Show Region Share", action: #selector(showRegionShare), keyEquivalent: "")
        showRegionItem.target = self
        regionShareMenu.addItem(showRegionItem)

        let showVirtualDisplayItem = NSMenuItem(title: "Show Virtual Display Window", action: #selector(showVirtualDisplayShare), keyEquivalent: "")
        showVirtualDisplayItem.target = self
        showVirtualDisplayItem.toolTip = "Open the selected region as a stable window for Zoom, Meet, Teams, and other screen sharing pickers"
        regionShareMenu.addItem(showVirtualDisplayItem)

        let connectVirtualScreenItem = NSMenuItem(title: "Connect Virtual Screen", action: #selector(connectVirtualScreen), keyEquivalent: "")
        connectVirtualScreenItem.target = self
        connectVirtualScreenItem.toolTip = "Create a real extra display named WindowSnap Display and open its preview"
        regionShareMenu.addItem(connectVirtualScreenItem)
        connectVirtualScreenMenuItem = connectVirtualScreenItem

        let disconnectVirtualScreenItem = NSMenuItem(title: "Disconnect Virtual Screen", action: #selector(disconnectVirtualScreen), keyEquivalent: "")
        disconnectVirtualScreenItem.target = self
        disconnectVirtualScreenItem.toolTip = "Unplug the WindowSnap virtual display"
        regionShareMenu.addItem(disconnectVirtualScreenItem)
        disconnectVirtualScreenMenuItem = disconnectVirtualScreenItem

        if VirtualCameraExtensionManager.shared.isAvailable {
            let enableVirtualCameraItem = NSMenuItem(title: "Enable WindowSnap Virtual Camera", action: #selector(enableVirtualCameraShare), keyEquivalent: "")
            enableVirtualCameraItem.target = self
            enableVirtualCameraItem.toolTip = "Install or activate the WindowSnap Virtual Camera and stream the selected region to it"
            regionShareMenu.addItem(enableVirtualCameraItem)
        }

        let newRegionItem = NSMenuItem(title: "Select New Region…", action: #selector(selectNewRegion), keyEquivalent: "")
        newRegionItem.target = self
        regionShareMenu.addItem(newRegionItem)

        regionShareMenu.addItem(NSMenuItem.separator())

        let helpItem = NSMenuItem(title: "How to Share…", action: #selector(showRegionShareHelp), keyEquivalent: "")
        helpItem.target = self
        regionShareMenu.addItem(helpItem)

        let regionShareItem = NSMenuItem(title: "Region Share", action: nil, keyEquivalent: "")
        regionShareItem.submenu = regionShareMenu
        menu.addItem(regionShareItem)

        // SCREEN ZONES: carve the screen into named zones, each a share-pickable window
        let screenZonesSubmenu = NSMenu()
        let screenZonesItem = NSMenuItem(title: "Screen Zones", action: nil, keyEquivalent: "")
        screenZonesItem.submenu = screenZonesSubmenu
        screenZonesItem.toolTip = "Divide the screen into named zones; share any zone's window in Zoom, Meet, or Teams"
        menu.addItem(screenZonesItem)
        screenZonesMenu = screenZonesSubmenu
        rebuildScreenZonesMenu()

        menu.addItem(NSMenuItem.separator())

        let accessibilityItem = NSMenuItem(title: "Set Up Accessibility…", action: #selector(showAccessibilitySetup), keyEquivalent: "")
        accessibilityItem.target = self
        menu.addItem(accessibilityItem)
        accessibilitySetupMenuItem = accessibilityItem

        let preferencesItem = NSMenuItem(title: "Settings…", action: #selector(showPreferences), keyEquivalent: ",")
        preferencesItem.target = self
        menu.addItem(preferencesItem)

        if UpdateManager.shared.isAvailable {
            let updates = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
            updates.target = self
            menu.addItem(updates)
        }

        let aboutItem = NSMenuItem(title: "About WindowSnap", action: #selector(showAbout), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "Quit WindowSnap", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        refreshPermissionState()
        refreshVirtualScreenMenuItems()
        updateTextExpanderMenuItem(for: TextExpanderRuntimeController.shared.state)
        return menu
    }

    private func addQuickAction(
        to menu: NSMenu,
        title: String,
        position: GridPosition,
        key: String,
        modifiers: NSEvent.ModifierFlags
    ) {
        let item = NSMenuItem(title: title, action: #selector(handleQuickAction(_:)), keyEquivalent: key)
        item.target = self
        item.keyEquivalentModifierMask = modifiers
        item.representedObject = position
        menu.addItem(item)
        quickActionItems.append(item)
    }

    @objc private func handleQuickAction(_ sender: NSMenuItem) {
        guard let position = sender.representedObject as? GridPosition else { return }

        let windowManager = WindowManager.shared

        guard AccessibilityPermissions.hasPermissions() else {
            onAccessibilityRequired?()
            return
        }

        guard let focusedWindow = windowManager.getFocusedWindow() else {
            NSSound.beep()
            return
        }

        windowManager.snapWindow(focusedWindow, to: position)
    }

    @objc func showPreferences() {
        if preferencesWindow == nil {
            preferencesWindow = PreferencesWindow()
        }
        preferencesWindow?.showWindow(nil)
        preferencesWindow?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func showAccessibilitySetup() {
        onShowAccessibilitySetup?()
    }

    @objc private func showCustomPositions() {
        let sourceWindow = WindowManager.shared.getFocusedWindow()
        if customPositionsWindow == nil { customPositionsWindow = CustomPositionsWindow() }
        customPositionsWindow?.sourceWindowForCapture = sourceWindow
        customPositionsWindow?.showWindow(nil)
        customPositionsWindow?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func showWorkspaceArrangements() {
        if workspaceArrangementsWindow == nil { workspaceArrangementsWindow = WorkspaceArrangementsWindow() }
        workspaceArrangementsWindow?.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func toggleTextExpander(_ sender: NSMenuItem) {
        let current = TextExpanderRuntimeController.shared.state
        if case .needsPermission = current {
            if !TextExpanderManager.shared.isEnabled {
                _ = TextExpanderRuntimeController.shared.setDesiredEnabled(true)
            }
            InputMonitoringPermissions.showSetupAlert()
            updateTextExpanderMenuItem(for: TextExpanderRuntimeController.shared.state)
            return
        }
        let newState = !TextExpanderManager.shared.isEnabled
        let state = TextExpanderRuntimeController.shared.setDesiredEnabled(newState)
        updateTextExpanderMenuItem(for: state)
        if case .needsPermission = state {
            InputMonitoringPermissions.showSetupAlert()
        }
    }

    @objc private func toggleClipboardHistory(_ sender: NSMenuItem) {
        if ClipboardManager.shared.isMonitoringPaused {
            ClipboardManager.shared.resumeMonitoring()
            sender.state = .off
        } else {
            ClipboardManager.shared.pauseMonitoring()
            sender.state = .on
        }
    }

    @objc private func showClipboardHistory() {
        ClipboardHistoryPresenter.shared.toggle()
    }

    private func observeClipboardPauseState() {
        clipboardPauseObserver = ClipboardPauseStateObserver { [weak self] isPaused in
            Task { @MainActor in
                self?.pauseClipboardMenuItem?.state = isPaused ? .on : .off
            }
        }
    }

    private func observeTextExpanderState() {
        textExpanderStateObserver = NotificationCenter.default.addObserver(
            forName: .textExpanderRuntimeStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.updateTextExpanderMenuItem(for: TextExpanderRuntimeController.shared.state)
            }
        }
    }

    private func updateTextExpanderMenuItem(for state: TextExpanderRuntimeState) {
        switch state {
        case .running:
            textExpanderEnabledMenuItem?.title = "Disable Text Expander"
            textExpanderEnabledMenuItem?.state = .on
        case .needsPermission:
            textExpanderEnabledMenuItem?.title = "Set Up Text Expander…"
            textExpanderEnabledMenuItem?.state = .off
        case .disabled:
            textExpanderEnabledMenuItem?.title = "Enable Text Expander"
            textExpanderEnabledMenuItem?.state = .off
        }
        textExpanderEnabledMenuItem?.toolTip = state.statusText
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshPermissionState()
        refreshVirtualScreenMenuItems()
        rebuildScreenZonesMenu()
        updateTextExpanderMenuItem(for: TextExpanderRuntimeController.shared.state)
    }

    private func rebuildScreenZonesMenu() {
        guard let menu = screenZonesMenu else { return }
        menu.removeAllItems()

        let addItem = NSMenuItem(title: "Add Zone…", action: #selector(addScreenZone), keyEquivalent: "")
        addItem.target = self
        menu.addItem(addItem)
        menu.addItem(NSMenuItem.separator())

        let zones = RegionShareManager.shared.zones
        if zones.isEmpty {
            let empty = NSMenuItem(title: "No zones yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
            return
        }

        for zone in zones {
            let title = zone.name.isEmpty ? "Untitled Zone" : zone.name
            let zoneItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let isOpen = RegionShareController.shared.isZoneOpen(zone.id)
            zoneItem.state = isOpen ? .on : .off

            let submenu = NSMenu()
            let toggle = NSMenuItem(
                title: isOpen ? "Hide Window" : "Show Window",
                action: #selector(toggleScreenZone(_:)),
                keyEquivalent: ""
            )
            toggle.target = self
            toggle.representedObject = zone.id
            submenu.addItem(toggle)

            let reselect = NSMenuItem(title: "Reselect Area…", action: #selector(reselectScreenZone(_:)), keyEquivalent: "")
            reselect.target = self
            reselect.representedObject = zone.id
            submenu.addItem(reselect)

            let rename = NSMenuItem(title: "Rename…", action: #selector(renameScreenZone(_:)), keyEquivalent: "")
            rename.target = self
            rename.representedObject = zone.id
            submenu.addItem(rename)

            submenu.addItem(NSMenuItem.separator())

            let delete = NSMenuItem(title: "Delete", action: #selector(deleteScreenZone(_:)), keyEquivalent: "")
            delete.target = self
            delete.representedObject = zone.id
            submenu.addItem(delete)

            zoneItem.submenu = submenu
            menu.addItem(zoneItem)
        }

        menu.addItem(NSMenuItem.separator())
        let showAll = NSMenuItem(title: "Show All Zones", action: #selector(showAllScreenZones), keyEquivalent: "")
        showAll.target = self
        menu.addItem(showAll)
        let hideAll = NSMenuItem(title: "Hide All Zones", action: #selector(hideAllScreenZones), keyEquivalent: "")
        hideAll.target = self
        menu.addItem(hideAll)
    }

    func refreshPermissionState() {
        let granted = AccessibilityPermissions.hasPermissions()
        quickActionItems.forEach { $0.isEnabled = granted }
        accessibilitySetupMenuItem?.isHidden = granted
    }

    @objc private func showTextExpanderSettings() {
        if textExpanderWindow == nil {
            textExpanderWindow = TextExpanderWindow()
        }
        textExpanderWindow?.showWindow(nil)
        textExpanderWindow?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func showRegionShare() {
        RegionShareController.shared.showRegionShare()
    }

    @objc private func showVirtualDisplayShare() {
        RegionShareController.shared.showVirtualDisplayShare()
    }

    @objc private func connectVirtualScreen() {
        VirtualDisplayController.shared.connect()
    }

    @objc private func disconnectVirtualScreen() {
        VirtualDisplayController.shared.disconnect()
    }

    private func refreshVirtualScreenMenuItems() {
        let controller = VirtualDisplayController.shared
        connectVirtualScreenMenuItem?.isEnabled = controller.state != .unavailable && controller.state != .connecting
        disconnectVirtualScreenMenuItem?.isEnabled = controller.wantsConnection
    }

    @objc private func enableVirtualCameraShare() {
        RegionShareController.shared.enableVirtualCameraShare()
    }

    @objc private func selectNewRegion() {
        RegionShareController.shared.selectNewRegion()
    }

    @objc private func addScreenZone() {
        RegionShareController.shared.addZone()
    }

    @objc private func showAllScreenZones() {
        RegionShareController.shared.showAllZones()
    }

    @objc private func hideAllScreenZones() {
        RegionShareController.shared.hideAllZones()
    }

    @objc private func toggleScreenZone(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        if RegionShareController.shared.isZoneOpen(id) {
            RegionShareController.shared.hideZone(id)
        } else {
            RegionShareController.shared.showZone(id)
        }
    }

    @objc private func reselectScreenZone(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        RegionShareController.shared.reselectZoneArea(id)
    }

    @objc private func renameScreenZone(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        let current = RegionShareManager.shared.zone(id: id)?.name ?? ""
        guard let newName = promptForZoneName(current: current) else { return }
        RegionShareController.shared.renameZone(id, to: newName)
    }

    @objc private func deleteScreenZone(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        RegionShareController.shared.removeZone(id)
    }

    private func promptForZoneName(current: String) -> String? {
        let alert = NSAlert()
        alert.messageText = "Rename Zone"
        alert.informativeText = "This name appears as the window title you pick when sharing."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = current
        field.placeholderString = "Zone name"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let trimmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    @objc private func showRegionShareHelp() {
        let alert = NSAlert()
        alert.messageText = "Share WindowSnap Virtual Display"
        alert.informativeText = """
        Virtual Screen: Choose Region Share > Connect Virtual Screen. In your video app, share the display named “WindowSnap Display”, or share the preview window with the same name.

        Region window: Choose Show Virtual Display Window, then pick “WindowSnap Virtual Display” to share a cropped region of an existing screen.

        Virtual Camera: Enable WindowSnap Virtual Camera and pick it as the camera.
        """
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    @objc private func checkForUpdates() {
        UpdateManager.shared.checkForUpdates()
    }

    @objc private func showAbout() {
        let alert = NSAlert()
        alert.messageText = "WindowSnap"
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"
        let year = Calendar.current.component(.year, from: Date())
        alert.informativeText = """
        Version \(version)

        A native macOS window management application that allows you to quickly arrange application windows using keyboard shortcuts.

        © \(year) WindowSnap. All rights reserved.
        """
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }

}
