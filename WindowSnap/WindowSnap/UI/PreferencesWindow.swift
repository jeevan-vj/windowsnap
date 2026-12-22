import AppKit
import Carbon
import WindowSnapClipboard
import WindowSnapCore

private final class SettingsDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// Click-to-record control inspired by Reelbird's settings shortcut recorder.
private final class ShortcutRecorderButton: NSButton {
    var onRecordingChanged: ((Bool) -> Void)?
    var onShortcut: ((KeyboardShortcut?) -> Void)?
    private var isRecording = false

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard !isRecording else { return }
        isRecording = true
        title = "Type shortcut…"
        window?.makeFirstResponder(self)
        onRecordingChanged?(true)
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else {
            super.keyDown(with: event)
            return
        }
        if event.keyCode == 0x35 {
            finish(with: nil, shouldChange: false)
            return
        }
        if event.keyCode == 0x33 {
            finish(with: nil, shouldChange: true)
            return
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var carbonFlags: UInt32 = 0
        if flags.contains(.command) { carbonFlags |= UInt32(cmdKey) }
        if flags.contains(.option) { carbonFlags |= UInt32(optionKey) }
        if flags.contains(.shift) { carbonFlags |= UInt32(shiftKey) }
        if flags.contains(.control) { carbonFlags |= UInt32(controlKey) }
        guard let shortcut = try? KeyboardShortcut(keyCode: UInt32(event.keyCode), modifierFlags: carbonFlags) else {
            NSSound.beep()
            return
        }
        finish(with: shortcut, shouldChange: true)
    }

    override func resignFirstResponder() -> Bool {
        if isRecording {
            isRecording = false
            onRecordingChanged?(false)
        }
        return super.resignFirstResponder()
    }

    private func finish(with shortcut: KeyboardShortcut?, shouldChange: Bool) {
        isRecording = false
        window?.makeFirstResponder(nil)
        if shouldChange { onShortcut?(shortcut) }
        onRecordingChanged?(false)
    }
}
import Foundation

final class PreferencesWindow: NSWindowController, NSToolbarDelegate {
    enum Section: String, CaseIterable {
        case general
        case shortcuts
        case clipboard
        case textExpander
        case regionShare

        var identifier: NSToolbarItem.Identifier { .init(rawValue) }

        var title: String {
            switch self {
            case .general: return "General"
            case .shortcuts: return "Shortcuts"
            case .clipboard: return "Clipboard"
            case .textExpander: return "Text Expander"
            case .regionShare: return "Region Share"
            }
        }

        var symbolName: String {
            switch self {
            case .general: return "gearshape"
            case .shortcuts: return "keyboard"
            case .clipboard: return "doc.on.clipboard"
            case .textExpander: return "text.cursor"
            case .regionShare: return "rectangle.dashed"
            }
        }
    }

    static let toolbarIdentifiers = Section.allCases.map(\.identifier)

    private let contentContainer = NSView()
    private var sectionViews: [Section: NSView] = [:]
    private var selectedSection: Section = .general
    private var textExpanderWindow: TextExpanderWindow?
    private var clipboardPauseObserver: ClipboardPauseStateObserver?

    private weak var launchAtLoginCheckbox: NSButton?
    private weak var launchAtLoginStatusLabel: NSTextField?
    private weak var clipboardPauseCheckbox: NSButton?
    private weak var urlPreviewsCheckbox: NSButton?
    private weak var accessibilityStatusLabel: NSTextField?
    private weak var accessibilitySettingsButton: NSButton?
    private weak var textExpanderEnabledCheckbox: NSButton?
    private weak var textExpanderStatusLabel: NSTextField?
    private weak var textExpanderSetupButton: NSButton?
    private weak var textExpanderCaseSensitiveCheckbox: NSButton?
    private weak var textExpanderWordBoundaryCheckbox: NSButton?
    private weak var screenRecordingStatusLabel: NSTextField?
    private weak var screenRecordingSetupButton: NSButton?
    private weak var virtualCameraStatusLabel: NSTextField?
    private weak var selectedRegionLabel: NSTextField?
    private weak var selectRegionButton: NSButton?
    private weak var openShareWindowButton: NSButton?
    private weak var enableVirtualCameraButton: NSButton?
    private weak var virtualScreenStatusLabel: NSTextField?
    private weak var connectVirtualScreenButton: NSButton?
    private weak var disconnectVirtualScreenButton: NSButton?
    private var virtualDisplayStateObserver: NSObjectProtocol?
    private var shortcutButtons: [BuiltInShortcutAction: ShortcutRecorderButton] = [:]
    private var shortcutWarnings: [BuiltInShortcutAction: NSTextField] = [:]

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 520),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        self.init(window: window)
    }

    override init(window: NSWindow?) {
        super.init(window: window)
        configureWindow()
        observeClipboardPauseState()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureWindow()
        observeClipboardPauseState()
    }

    deinit {
        if let virtualDisplayStateObserver {
            NotificationCenter.default.removeObserver(virtualDisplayStateObserver)
        }
        NotificationCenter.default.removeObserver(self)
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        refreshAllStates()
    }

    private func configureWindow() {
        guard let window else { return }
        window.title = "WindowSnap Settings"
        window.minSize = NSSize(width: 640, height: 480)
        window.isRestorable = false
        window.center()
        window.toolbarStyle = .preference

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        window.contentView = contentContainer

        let toolbar = NSToolbar(identifier: "WindowSnapSettingsToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        toolbar.selectedItemIdentifier = Section.general.identifier
        window.toolbar = toolbar

        show(section: .general)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidBecomeActive),
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        Self.toolbarIdentifiers
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        Self.toolbarIdentifiers
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        Self.toolbarIdentifiers
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard let section = Section(rawValue: itemIdentifier.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = section.title
        item.paletteLabel = section.title
        item.image = NSImage(systemSymbolName: section.symbolName, accessibilityDescription: section.title)
        item.target = self
        item.action = #selector(selectSection(_:))
        item.toolTip = section.title
        return item
    }

    @objc private func selectSection(_ sender: NSToolbarItem) {
        guard let section = Section(rawValue: sender.itemIdentifier.rawValue) else { return }
        show(section: section)
    }

    private func show(section: Section) {
        selectedSection = section
        contentContainer.subviews.forEach { $0.removeFromSuperview() }
        let view = sectionViews[section] ?? makeSectionView(section)
        sectionViews[section] = view
        view.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            view.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            view.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor)
        ])
        window?.toolbar?.selectedItemIdentifier = section.identifier
        window?.title = "\(section.title) — WindowSnap Settings"
        refreshAllStates()
    }

    private func makeSectionView(_ section: Section) -> NSView {
        switch section {
        case .general: return makeGeneralView()
        case .shortcuts: return makeShortcutsView()
        case .clipboard: return makeClipboardView()
        case .textExpander: return makeTextExpanderView()
        case .regionShare: return makeRegionShareView()
        }
    }

    private func makeScrollableSection(title: String, detail: String? = nil) -> (NSScrollView, NSStackView) {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false

        let documentView = SettingsDocumentView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 28, left: 32, bottom: 32, right: 32)
        stack.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(stack)
        scrollView.documentView = documentView

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        stack.addArrangedSubview(titleLabel)
        if let detail {
            let detailLabel = NSTextField(wrappingLabelWithString: detail)
            detailLabel.textColor = .secondaryLabelColor
            detailLabel.maximumNumberOfLines = 0
            stack.addArrangedSubview(detailLabel)
            detailLabel.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -64).isActive = true
        }

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: documentView.topAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: documentView.bottomAnchor),
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            documentView.heightAnchor.constraint(greaterThanOrEqualTo: scrollView.contentView.heightAnchor)
        ])
        return (scrollView, stack)
    }

    private func makeGeneralView() -> NSView {
        let (view, stack) = makeScrollableSection(
            title: "General",
            detail: "Choose how WindowSnap starts and confirm the access needed to move and resize windows."
        )

        let launchCheckbox = NSButton(
            checkboxWithTitle: "Launch WindowSnap at login",
            target: self,
            action: #selector(toggleLaunchAtLogin(_:))
        )
        launchCheckbox.setAccessibilityLabel("Launch WindowSnap at login")
        stack.addArrangedSubview(launchCheckbox)
        launchAtLoginCheckbox = launchCheckbox

        let launchStatus = secondaryLabel()
        stack.addArrangedSubview(launchStatus)
        launchAtLoginStatusLabel = launchStatus

        stack.addArrangedSubview(separator())
        stack.addArrangedSubview(sectionHeading("Window management access"))

        let accessRow = horizontalStack()
        let accessStatus = NSTextField(labelWithString: "")
        accessRow.addArrangedSubview(accessStatus)
        let accessButton = NSButton(title: "Open Accessibility Settings…", target: self, action: #selector(openAccessibilitySettings))
        accessButton.setAccessibilityLabel("Open Accessibility settings")
        accessRow.addArrangedSubview(accessButton)
        stack.addArrangedSubview(accessRow)
        accessibilityStatusLabel = accessStatus
        accessibilitySettingsButton = accessButton

        let privacy = secondaryLabel("WindowSnap uses Accessibility only to move and resize windows. Window information stays on this Mac.")
        stack.addArrangedSubview(privacy)
        privacy.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -64).isActive = true
        return view
    }

    private func makeShortcutsView() -> NSView {
        let (view, stack) = makeScrollableSection(
            title: "Keyboard Shortcuts",
            detail: "Click a shortcut and press new keys. Escape cancels; Delete restores the Rectangle-style default."
        )
        for action in BuiltInShortcutAction.allCases {
            let group = NSStackView()
            group.orientation = .vertical
            group.alignment = .leading
            group.spacing = 3
            let row = horizontalStack()
            let actionLabel = NSTextField(labelWithString: action.title)
            actionLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let recorder = ShortcutRecorderButton(title: "", target: nil, action: nil)
            recorder.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
            recorder.setContentHuggingPriority(.required, for: .horizontal)
            recorder.setAccessibilityLabel("Shortcut for \(action.title)")
            recorder.onRecordingChanged = { [weak self] recording in
                if recording { ShortcutManager.active?.unregisterAllShortcuts() }
                else {
                    NotificationCenter.default.post(name: .builtInShortcutsDidChange, object: nil)
                    DispatchQueue.main.async { self?.refreshShortcutControls() }
                }
            }
            recorder.onShortcut = { [weak self] shortcut in
                if let shortcut {
                    PreferencesManager.shared.setShortcut(shortcut.displayString, for: action)
                } else {
                    PreferencesManager.shared.restoreDefaultShortcut(for: action)
                }
                self?.refreshShortcutControls()
            }
            row.addArrangedSubview(actionLabel)
            row.addArrangedSubview(recorder)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -64).isActive = true

            let warning = secondaryLabel()
            warning.textColor = .systemOrange
            group.addArrangedSubview(row)
            group.addArrangedSubview(warning)
            group.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -64).isActive = true
            stack.addArrangedSubview(group)
            shortcutButtons[action] = recorder
            shortcutWarnings[action] = warning
        }
        refreshShortcutControls()
        return view
    }

    private func refreshShortcutControls() {
        let strings = Dictionary(uniqueKeysWithValues: BuiltInShortcutAction.allCases.map {
            ($0, ShortcutManager.active?.shortcutString(for: $0)
                ?? PreferencesManager.shared.builtInShortcuts[$0.rawValue]
                ?? ShortcutDefaultsMigration.rectangleStyle[$0.rawValue]
                ?? ShortcutManager.nonGridDefaults[$0]!)
        })
        let parsed = Dictionary(uniqueKeysWithValues: strings.compactMap { action, value in
            (try? KeyboardShortcut.parse(value)).map { (action.rawValue, $0) }
        })
        let conflicts = KeyboardShortcut.conflicts(in: parsed)

        for action in BuiltInShortcutAction.allCases {
            guard let value = strings[action] else { continue }
            shortcutButtons[action]?.title = (try? KeyboardShortcut.parse(value))?.glyphString ?? value
            let shortcut = try? KeyboardShortcut.parse(value)
            if let shortcut, conflicts[shortcut] != nil {
                shortcutWarnings[action]?.stringValue = "Conflicts with another WindowSnap action"
            } else {
                shortcutWarnings[action]?.stringValue = ShortcutManager.active?
                    .registrationResult(for: value)?.failureMessage ?? ""
            }
            shortcutWarnings[action]?.isHidden = shortcutWarnings[action]?.stringValue.isEmpty != false
        }
    }

    private func makeClipboardView() -> NSView {
        let (view, stack) = makeScrollableSection(
            title: "Clipboard History",
            detail: "WindowSnap stores history on this Mac. It skips items marked as private and filters "
                + "common sensitive data patterns."
        )

        let retentionRow = horizontalStack()
        retentionRow.addArrangedSubview(NSTextField(labelWithString: "Keep unpinned history"))
        let retentionPopup = NSPopUpButton()
        for option in ClipboardHistoryRetention.allCases {
            retentionPopup.addItem(withTitle: option.displayName)
            retentionPopup.lastItem?.representedObject = option.rawValue
        }
        if let index = ClipboardHistoryRetention.allCases.firstIndex(of: ClipboardManager.shared.retention) {
            retentionPopup.selectItem(at: index)
        }
        retentionPopup.target = self
        retentionPopup.action = #selector(changeClipboardRetention(_:))
        retentionPopup.setAccessibilityLabel("Clipboard history retention")
        retentionRow.addArrangedSubview(retentionPopup)
        stack.addArrangedSubview(retentionRow)

        let pause = NSButton(
            checkboxWithTitle: "Pause clipboard history monitoring",
            target: self,
            action: #selector(toggleClipboardMonitoring(_:))
        )
        pause.setAccessibilityLabel("Pause clipboard history monitoring")
        stack.addArrangedSubview(pause)
        clipboardPauseCheckbox = pause

        let previews = NSButton(
            checkboxWithTitle: "Fetch titles and icons for copied web links",
            target: self,
            action: #selector(toggleURLPreviews(_:))
        )
        previews.state = ClipboardManager.shared.urlPreviewsEnabled ? .on : .off
        stack.addArrangedSubview(previews)
        urlPreviewsCheckbox = previews
        let previewNote = secondaryLabel(
            "Off by default. When on, WindowSnap contacts websites for new HTTP and HTTPS links in history. "
                + "Requests include the link path and any query parameters. Turning this off removes saved previews."
        )
        stack.addArrangedSubview(previewNote)
        previewNote.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -64).isActive = true

        let clear = NSButton(title: "Clear All History…", target: self, action: #selector(clearClipboardHistory(_:)))
        clear.setAccessibilityLabel("Clear all clipboard history")
        stack.addArrangedSubview(clear)
        let note = secondaryLabel("Pinned items do not expire automatically. Clear All removes pinned items too.")
        stack.addArrangedSubview(note)
        return view
    }

    private func makeTextExpanderView() -> NSView {
        let (view, stack) = makeScrollableSection(
            title: "Text Expander",
            detail: "Type a trigger phrase and press Tab to insert its replacement. Accessibility access is required only while this feature is enabled."
        )

        let enabled = NSButton(
            checkboxWithTitle: "Enable Text Expander",
            target: self,
            action: #selector(toggleTextExpander(_:))
        )
        enabled.setAccessibilityLabel("Enable Text Expander")
        stack.addArrangedSubview(enabled)
        textExpanderEnabledCheckbox = enabled

        let statusRow = horizontalStack()
        let status = NSTextField(labelWithString: "")
        statusRow.addArrangedSubview(status)
        let setup = NSButton(title: "Set Up Text Expander…", target: self, action: #selector(setUpTextExpander))
        statusRow.addArrangedSubview(setup)
        stack.addArrangedSubview(statusRow)
        textExpanderStatusLabel = status
        textExpanderSetupButton = setup

        let caseSensitive = NSButton(
            checkboxWithTitle: "Case-sensitive triggers",
            target: self,
            action: #selector(toggleTextExpanderCaseSensitive(_:))
        )
        caseSensitive.setAccessibilityLabel("Case-sensitive triggers")
        stack.addArrangedSubview(caseSensitive)
        textExpanderCaseSensitiveCheckbox = caseSensitive

        let wordBoundary = NSButton(
            checkboxWithTitle: "Require word boundary",
            target: self,
            action: #selector(toggleTextExpanderWordBoundary(_:))
        )
        wordBoundary.setAccessibilityLabel("Require word boundary")
        stack.addArrangedSubview(wordBoundary)
        textExpanderWordBoundaryCheckbox = wordBoundary

        let manage = NSButton(title: "Manage Snippets…", target: self, action: #selector(openTextExpanderWindow))
        stack.addArrangedSubview(manage)
        let stats = TextExpanderManager.shared.getUsageStats()
        stack.addArrangedSubview(secondaryLabel("\(stats.expansionCount) expansions • \(stats.charactersSaved) characters saved • \(stats.timeSavedEstimate())"))
        return view
    }

    private func makeRegionShareView() -> NSView {
        let (view, stack) = makeScrollableSection(
            title: "Region Share",
            detail: "Capture a selected area for video calls. Captured frames are processed locally and require Screen Recording access."
        )

        let screenRow = horizontalStack()
        screenRow.addArrangedSubview(sectionHeading("Screen Recording"))
        let screenStatus = NSTextField(labelWithString: "")
        screenRow.addArrangedSubview(screenStatus)
        let setup = NSButton(title: "Set Up…", target: self, action: #selector(setUpScreenRecording))
        screenRow.addArrangedSubview(setup)
        stack.addArrangedSubview(screenRow)
        screenRecordingStatusLabel = screenStatus
        screenRecordingSetupButton = setup

        let cameraRow = horizontalStack()
        cameraRow.addArrangedSubview(sectionHeading("Virtual Camera"))
        let cameraStatus = NSTextField(labelWithString: "")
        cameraRow.addArrangedSubview(cameraStatus)
        stack.addArrangedSubview(cameraRow)
        virtualCameraStatusLabel = cameraStatus

        let regionRow = horizontalStack()
        regionRow.addArrangedSubview(sectionHeading("Selected Region"))
        let region = secondaryLabel()
        regionRow.addArrangedSubview(region)
        stack.addArrangedSubview(regionRow)
        selectedRegionLabel = region

        let actions = horizontalStack()
        let selectRegion = NSButton(title: "Select Region…", target: self, action: #selector(selectRegionFromPreferences))
        selectRegion.setAccessibilityLabel("Select a region to share")
        let openShare = NSButton(title: "Open Share Window", target: self, action: #selector(openShareWindowFromPreferences))
        openShare.setAccessibilityLabel("Open the selected region in a share window")
        let enableCamera = NSButton(title: "Enable Virtual Camera", target: self, action: #selector(enableVirtualCameraFromPreferences))
        enableCamera.setAccessibilityLabel("Enable the virtual camera for the selected region")
        actions.addArrangedSubview(selectRegion)
        actions.addArrangedSubview(openShare)
        actions.addArrangedSubview(enableCamera)
        stack.addArrangedSubview(actions)
        selectRegionButton = selectRegion
        openShareWindowButton = openShare
        enableVirtualCameraButton = enableCamera

        let virtualScreenRow = horizontalStack()
        virtualScreenRow.addArrangedSubview(sectionHeading("Virtual Screen"))
        let virtualScreenStatus = NSTextField(labelWithString: "")
        virtualScreenRow.addArrangedSubview(virtualScreenStatus)
        stack.addArrangedSubview(virtualScreenRow)
        virtualScreenStatusLabel = virtualScreenStatus

        let virtualScreenActions = horizontalStack()
        let connectScreen = NSButton(title: "Connect Virtual Screen", target: self, action: #selector(connectVirtualScreenFromPreferences))
        connectScreen.setAccessibilityLabel("Connect a real WindowSnap virtual display")
        let disconnectScreen = NSButton(title: "Disconnect", target: self, action: #selector(disconnectVirtualScreenFromPreferences))
        disconnectScreen.setAccessibilityLabel("Disconnect the WindowSnap virtual display")
        virtualScreenActions.addArrangedSubview(connectScreen)
        virtualScreenActions.addArrangedSubview(disconnectScreen)
        stack.addArrangedSubview(virtualScreenActions)
        connectVirtualScreenButton = connectScreen
        disconnectVirtualScreenButton = disconnectScreen

        let note = secondaryLabel("Region Share crops an existing screen. Virtual Screen adds a real extra display named WindowSnap Display. Use the share window while the optional virtual camera extension is awaiting approval or a restart.")
        stack.addArrangedSubview(note)
        VirtualCameraExtensionManager.shared.onStatusChanged = { [weak self] _ in
            DispatchQueue.main.async { self?.refreshRegionShareControls() }
        }
        virtualDisplayStateObserver = NotificationCenter.default.addObserver(
            forName: VirtualDisplayController.didChangeStateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshVirtualScreenControls()
        }
        return view
    }

    private func horizontalStack() -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 12
        return stack
    }

    private func sectionHeading(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        return label
    }

    private func secondaryLabel(_ text: String = "") -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.textColor = .secondaryLabelColor
        label.font = .systemFont(ofSize: 12)
        return label
    }

    private func separator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.widthAnchor.constraint(equalToConstant: 560).isActive = true
        return box
    }

    @objc private func toggleLaunchAtLogin(_ sender: NSButton) {
        do {
            try LaunchAtLoginManager.shared.setEnabled(sender.state == .on)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn’t Update Launch at Login"
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Open Login Items Settings")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn { openLoginItemsSettings() }
        }
        refreshLaunchAtLoginControl()
    }

    @objc private func openAccessibilitySettings() {
        AccessibilityPermissions.openSecurityPreferences()
    }

    @objc private func changeClipboardRetention(_ sender: NSPopUpButton) {
        guard let rawValue = sender.selectedItem?.representedObject as? String,
              let retention = ClipboardHistoryRetention(rawValue: rawValue) else { return }
        ClipboardManager.shared.retention = retention
    }

    @objc private func toggleClipboardMonitoring(_ sender: NSButton) {
        sender.state == .on ? ClipboardManager.shared.pauseMonitoring() : ClipboardManager.shared.resumeMonitoring()
    }

    @objc private func toggleURLPreviews(_ sender: NSButton) {
        ClipboardManager.shared.urlPreviewsEnabled = sender.state == .on
    }

    @objc private func clearClipboardHistory(_ sender: NSButton) {
        let alert = NSAlert()
        alert.messageText = "Clear Clipboard History?"
        alert.informativeText = "This removes all clipboard history, including pinned items, from this Mac. This can’t be undone."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Clear All")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { ClipboardManager.shared.clearHistory() }
    }

    @objc private func toggleTextExpander(_ sender: NSButton) {
        let state = TextExpanderRuntimeController.shared.setDesiredEnabled(sender.state == .on)
        refreshTextExpanderControls()
        if case .needsPermission = state { InputMonitoringPermissions.showSetupAlert() }
    }

    @objc private func setUpTextExpander() {
        InputMonitoringPermissions.showSetupAlert()
    }

    @objc private func toggleTextExpanderCaseSensitive(_ sender: NSButton) {
        var settings = TextExpanderManager.shared.settings
        settings.caseSensitive = sender.state == .on
        TextExpanderManager.shared.updateSettings(settings)
    }

    @objc private func toggleTextExpanderWordBoundary(_ sender: NSButton) {
        var settings = TextExpanderManager.shared.settings
        settings.requireWordBoundary = sender.state == .on
        TextExpanderManager.shared.updateSettings(settings)
    }

    @objc private func openTextExpanderWindow() {
        if textExpanderWindow == nil { textExpanderWindow = TextExpanderWindow() }
        textExpanderWindow?.showWindow(nil)
        textExpanderWindow?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func setUpScreenRecording() {
        switch ScreenRecordingPermissions.state {
        case .notRequested:
            ScreenRecordingPermissions.requestPermissionForRegionShare { [weak self] _ in self?.refreshRegionShareControls() }
        case .needsRecovery, .restartRequired:
            ScreenRecordingPermissions.requestPermissionForRegionShare { [weak self] _ in self?.refreshRegionShareControls() }
        case .granted:
            break
        }
    }

    @objc private func enableVirtualCameraFromPreferences() {
        if VirtualCameraExtensionManager.shared.status == .needsApproval {
            VirtualCameraExtensionManager.shared.openSystemExtensionSettings()
            return
        }
        RegionShareController.shared.enableVirtualCameraShare()
        refreshRegionShareControls()
    }

    @objc private func selectRegionFromPreferences() {
        RegionShareController.shared.selectNewRegion()
    }

    @objc private func openShareWindowFromPreferences() {
        RegionShareController.shared.showVirtualDisplayShare()
    }

    @objc private func connectVirtualScreenFromPreferences() {
        VirtualDisplayController.shared.connect()
        refreshRegionShareControls()
    }

    @objc private func disconnectVirtualScreenFromPreferences() {
        VirtualDisplayController.shared.disconnect()
        refreshRegionShareControls()
    }

    @objc private func applicationDidBecomeActive() {
        guard window?.isVisible == true else { return }
        refreshAllStates()
    }

    private func observeClipboardPauseState() {
        clipboardPauseObserver = ClipboardPauseStateObserver { [weak self] paused in
            let update: () -> Void = { self?.clipboardPauseCheckbox?.state = paused ? .on : .off }
            if Thread.isMainThread {
                update()
            } else {
                DispatchQueue.main.async(execute: update)
            }
        }
    }

    private func refreshAllStates() {
        refreshShortcutControls()
        refreshLaunchAtLoginControl()
        refreshAccessibilityControl()
        refreshTextExpanderControls()
        refreshRegionShareControls()
        clipboardPauseCheckbox?.state = ClipboardManager.shared.isMonitoringPaused ? .on : .off
        urlPreviewsCheckbox?.state = ClipboardManager.shared.urlPreviewsEnabled ? .on : .off
    }

    private func refreshLaunchAtLoginControl() {
        let status = LaunchAtLoginManager.shared.refreshStatus()
        launchAtLoginCheckbox?.state = status.isEnabled ? .on : .off
        launchAtLoginCheckbox?.isEnabled = status != .notFound && status != .unknown
        switch status {
        case .enabled, .disabled:
            launchAtLoginStatusLabel?.stringValue = ""
        case .requiresApproval:
            launchAtLoginStatusLabel?.stringValue = "Approval is required in System Settings > General > Login Items."
        case .notFound:
            launchAtLoginStatusLabel?.stringValue = "Move WindowSnap to Applications, reopen it, and try again."
        case .unknown:
            launchAtLoginStatusLabel?.stringValue = "Login item status is unavailable."
        }
    }

    private func refreshAccessibilityControl() {
        let granted = AccessibilityPermissions.hasPermissions()
        accessibilityStatusLabel?.stringValue = granted ? "Granted" : "Setup needed"
        accessibilityStatusLabel?.textColor = granted ? .systemGreen : .secondaryLabelColor
        accessibilitySettingsButton?.isHidden = granted
    }

    private func refreshTextExpanderControls() {
        let state = TextExpanderRuntimeController.shared.state
        textExpanderEnabledCheckbox?.state = TextExpanderManager.shared.isEnabled ? .on : .off
        let settings = TextExpanderManager.shared.settings
        textExpanderCaseSensitiveCheckbox?.state = settings.caseSensitive ? .on : .off
        textExpanderWordBoundaryCheckbox?.state = settings.requireWordBoundary ? .on : .off
        switch state {
        case .running:
            textExpanderStatusLabel?.stringValue = "Enabled and running"
            textExpanderStatusLabel?.textColor = .systemGreen
            textExpanderSetupButton?.isHidden = true
        case .needsPermission(let missing):
            let names = missing.map(\.displayName).sorted().joined(separator: " and ")
            textExpanderStatusLabel?.stringValue = "Setup needed: \(names)"
            textExpanderStatusLabel?.textColor = .secondaryLabelColor
            textExpanderSetupButton?.isHidden = false
        case .disabled:
            textExpanderStatusLabel?.stringValue = "Ready to enable"
            textExpanderStatusLabel?.textColor = .secondaryLabelColor
            textExpanderSetupButton?.isHidden = true
        }
    }

    private func refreshRegionShareControls() {
        let hasRegion = RegionShareManager.shared.currentRegion != nil
        ScreenRecordingPermissions.refreshState { [weak self] state in
            let update = {
                guard let self else { return }
                let granted = state == .granted
                self.screenRecordingStatusLabel?.stringValue = state.statusText
                self.screenRecordingStatusLabel?.textColor = granted ? .systemGreen : .secondaryLabelColor
                self.screenRecordingSetupButton?.isHidden = granted
                self.selectRegionButton?.isEnabled = granted
                self.openShareWindowButton?.isEnabled = granted && hasRegion
                self.enableVirtualCameraButton?.isEnabled = granted && hasRegion
                switch state {
                case .notRequested: self.screenRecordingSetupButton?.title = "Set Up…"
                case .needsRecovery: self.screenRecordingSetupButton?.title = "Fix Screen Recording…"
                case .restartRequired: self.screenRecordingSetupButton?.title = "Restart WindowSnap…"
                case .granted: break
                }
            }
            if Thread.isMainThread { update() } else { DispatchQueue.main.async(execute: update) }
        }

        let cameraStatus = VirtualCameraExtensionManager.shared.status
        virtualCameraStatusLabel?.stringValue = cameraStatus.displayText
        enableVirtualCameraButton?.isHidden = !VirtualCameraExtensionManager.shared.isAvailable
        enableVirtualCameraButton?.title = cameraStatus == .needsApproval
            ? "Open System Settings…"
            : "Enable Virtual Camera"
        switch cameraStatus {
        case .enabled: virtualCameraStatusLabel?.textColor = .systemGreen
        case .failed: virtualCameraStatusLabel?.textColor = .systemRed
        default: virtualCameraStatusLabel?.textColor = .secondaryLabelColor
        }

        if let region = RegionShareManager.shared.currentRegion,
           let bounds = RegionShareManager.shared.getDisplayBounds(for: region.displayID) {
            let rect = region.absoluteRect(for: bounds)
            selectedRegionLabel?.stringValue = "\(Int(rect.width)) × \(Int(rect.height))"
        } else {
            selectedRegionLabel?.stringValue = "No region selected"
        }

        refreshVirtualScreenControls()
    }

    private func refreshVirtualScreenControls() {
        let controller = VirtualDisplayController.shared
        connectVirtualScreenButton?.isEnabled = controller.state != .unavailable && controller.state != .connecting
        disconnectVirtualScreenButton?.isEnabled = controller.wantsConnection

        switch controller.state {
        case .unavailable:
            virtualScreenStatusLabel?.stringValue = "Unavailable on this macOS"
            virtualScreenStatusLabel?.textColor = .secondaryLabelColor
            connectVirtualScreenButton?.isEnabled = false
        case .disconnected:
            if controller.wantsConnection {
                virtualScreenStatusLabel?.stringValue = "Reconnect needed"
            } else {
                virtualScreenStatusLabel?.stringValue = "Disconnected"
            }
            virtualScreenStatusLabel?.textColor = .secondaryLabelColor
        case .connecting:
            virtualScreenStatusLabel?.stringValue = "Connecting…"
            virtualScreenStatusLabel?.textColor = .secondaryLabelColor
        case .connected(let displayID):
            if let bounds = RegionShareManager.shared.getDisplayBounds(for: displayID) {
                virtualScreenStatusLabel?.stringValue = "Connected · \(Int(bounds.width)) × \(Int(bounds.height))"
            } else {
                virtualScreenStatusLabel?.stringValue = "Connected"
            }
            virtualScreenStatusLabel?.textColor = .systemGreen
        }
    }

    private func openLoginItemsSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
    }
}
