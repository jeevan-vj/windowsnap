import AppKit

private final class AppearanceAwareControlBackgroundView: NSView {
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
    }
}

final class AccessibilityOnboardingWindowController: NSWindowController, NSWindowDelegate {
    var onDismiss: (() -> Void)?
    var onAccessGranted: (() -> Void)?
    private(set) var dragPanel: PermissionDragPanel?

    private let model: AccessibilityOnboardingModel
    private let appURL: URL
    private var dragTask: Task<Void, Never>?
    private let statusLabel = NSTextField(labelWithString: "")
    private let statusDetailLabel = NSTextField(wrappingLabelWithString: "")
    private let requestButton = NSButton(title: "Continue", target: nil, action: nil)
    private let settingsButton = NSButton(title: "Open Accessibility Settings", target: nil, action: nil)
    private let finishButton = NSButton(title: "Finish Setup", target: nil, action: nil)
    private let readinessLabel = NSTextField(wrappingLabelWithString: "")
    private var didNotifyDismiss = false
    private var hasRequestedPermission = false

    private var canDragApp: Bool {
        appURL.isFileURL && appURL.pathExtension.lowercased() == "app"
    }

    /// Floating, so onboarding sits above normal windows of the frontmost app.
    static let presentationLevel: NSWindow.Level = .floating

    /// Shows on the active Space, including over a fullscreen app.
    static let presentationCollectionBehavior: NSWindow.CollectionBehavior = [
        .moveToActiveSpace,
        .fullScreenAuxiliary
    ]

    init(model: AccessibilityOnboardingModel, appURL: URL = Bundle.main.bundleURL) {
        self.model = model
        self.appURL = appURL
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 350),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        configureWindow()
        buildContent()
        render()
    }

    required init?(coder: NSCoder) {
        nil
    }

    deinit {
        dragTask?.cancel()
    }

    @discardableResult
    func presentIfNeeded() -> Bool {
        refreshPermissionStatus()
        guard model.shouldPresentOnLaunch else { return false }
        present()
        return true
    }

    func present() {
        if dragPanel != nil {
            openSettings()
            return
        }
        didNotifyDismiss = false
        model.refreshPermissionStatus()
        render()
        guard let window else { return }
        window.center()
        // Activate before ordering. `showWindow` / `makeKeyAndOrderFront` on an
        // inactive accessory app does not raise the window, and a later
        // `activate` does not reorder it.
        Self.bringToFront(window)
    }

    /// Activates WindowSnap, then orders `window` front.
    ///
    /// `activate(ignoringOtherApps:)` returns before an accessory app is
    /// actually active, so `makeKeyAndOrderFront` alone can still lose to
    /// the frontmost app. `orderFrontRegardless` raises the window while
    /// that request is in flight and does not clear the key-window request.
    static func bringToFront(
        _ window: NSWindow,
        activate: () -> Void = { NSApp.activate(ignoringOtherApps: true) }
    ) {
        activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    func refreshPermissionStatus() {
        let previous = model.status
        model.refreshPermissionStatus()
        guard previous != model.status else { return }
        render()
        guard let panel = dragPanel else { return }
        if model.canFinish {
            confirmGrant(in: panel)
        } else if previous == .granted {
            // The confirmation no longer supports dragging. Resume with a fresh guide.
            showDragPanel()
        }
    }

    func windowWillClose(_ notification: Notification) {
        notifyDismissed()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard window?.isVisible == true else { return }
        model.markPresented()
    }

    private func configureWindow() {
        guard let window else { return }
        window.title = "Welcome to WindowSnap"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.level = Self.presentationLevel
        window.collectionBehavior = Self.presentationCollectionBehavior
    }

    private func buildContent() {
        guard let contentView = window?.contentView else { return }

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 14
        root.edgeInsets = NSEdgeInsets(top: 24, left: 28, bottom: 22, right: 28)
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(root)

        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            root.topAnchor.constraint(equalTo: contentView.topAnchor),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])

        let title = NSTextField(labelWithString: "Set up window snapping")
        title.font = .systemFont(ofSize: 22, weight: .semibold)
        root.addArrangedSubview(title)

        let introduction = NSTextField(wrappingLabelWithString: "WindowSnap needs Accessibility access so it can move and resize application windows when you use a menu command or keyboard shortcut.")
        introduction.font = .systemFont(ofSize: 14)
        root.addArrangedSubview(introduction)
        introduction.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -56).isActive = true

        let privacyBox = makeBox()
        let privacyText = NSTextField(wrappingLabelWithString: "Private by design\nWindowSnap works locally on this Mac. No account is required, and this setup does not request Screen Recording or Input Monitoring access.")
        privacyText.font = .systemFont(ofSize: 13)
        privacyBox.addSubview(privacyText)
        privacyText.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            privacyText.leadingAnchor.constraint(equalTo: privacyBox.leadingAnchor, constant: 14),
            privacyText.trailingAnchor.constraint(equalTo: privacyBox.trailingAnchor, constant: -14),
            privacyText.topAnchor.constraint(equalTo: privacyBox.topAnchor, constant: 12),
            privacyText.bottomAnchor.constraint(equalTo: privacyBox.bottomAnchor, constant: -12)
        ])
        root.addArrangedSubview(privacyBox)
        privacyBox.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -56).isActive = true

        let statusTitle = NSTextField(labelWithString: "Accessibility status")
        statusTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        root.addArrangedSubview(statusTitle)

        statusLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        root.addArrangedSubview(statusLabel)
        root.addArrangedSubview(statusDetailLabel)
        statusDetailLabel.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -56).isActive = true

        requestButton.target = self
        requestButton.action = #selector(requestPermission)
        requestButton.bezelStyle = .rounded
        requestButton.keyEquivalent = "\r"
        settingsButton.target = self
        settingsButton.action = #selector(openSettings)
        settingsButton.bezelStyle = .rounded
        settingsButton.keyEquivalent = "\r"

        readinessLabel.stringValue = "Choose a snapping command from the WindowSnap menu to try it."
        readinessLabel.font = .systemFont(ofSize: 13)
        readinessLabel.textColor = .secondaryLabelColor
        root.addArrangedSubview(readinessLabel)
        readinessLabel.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -56).isActive = true

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .vertical)
        root.addArrangedSubview(spacer)

        let laterButton = NSButton(title: "Not Now", target: self, action: #selector(dismissWithoutFinishing))
        laterButton.bezelStyle = .rounded
        finishButton.target = self
        finishButton.action = #selector(finishSetup)
        finishButton.bezelStyle = .rounded
        finishButton.keyEquivalent = "\r"

        let horizontalSpacer = NSView()
        horizontalSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let footer = NSStackView(views: [laterButton, horizontalSpacer, settingsButton, requestButton, finishButton])
        footer.orientation = .horizontal
        footer.spacing = 10
        footer.alignment = .centerY
        root.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -56).isActive = true
    }

    private func makeBox() -> NSView {
        let view = AppearanceAwareControlBackgroundView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        view.layer?.cornerRadius = 8
        return view
    }

    private func render() {
        switch model.status {
        case .notGranted:
            statusLabel.stringValue = "Setup needed"
            statusLabel.textColor = .secondaryLabelColor
            statusDetailLabel.stringValue = canDragApp
                ? "Open Settings, then drag the WindowSnap icon into the Accessibility list or turn it on if it’s already there."
                : "Allow WindowSnap in System Settings under Privacy & Security > Accessibility."
        case .granted:
            statusLabel.stringValue = "Granted"
            statusLabel.textColor = .systemGreen
            statusDetailLabel.stringValue = "WindowSnap is ready to move and resize windows."
        case .unavailable(let message):
            statusLabel.stringValue = "Status unavailable"
            statusLabel.textColor = .systemRed
            statusDetailLabel.stringValue = "\(message) Open System Settings to verify WindowSnap is enabled, then return here."
        }

        let granted = model.canFinish
        let needsSystemPrompt = !canDragApp && !hasRequestedPermission
        requestButton.isHidden = granted || !needsSystemPrompt
        settingsButton.isHidden = granted || needsSystemPrompt
        finishButton.isEnabled = granted
        finishButton.isHidden = !granted
        readinessLabel.isHidden = !granted
    }

    @objc private func requestPermission() {
        hasRequestedPermission = true
        model.requestPermission()
        render()
    }

    /// Only offer a file drag for an app bundle. SwiftPM executables use the native prompt.
    @objc func openSettings() {
        refreshPermissionStatus()
        guard !model.canFinish else { return }
        model.openSystemSettings()
        guard canDragApp else { return }
        if let dragPanel {
            dragPanel.orderFrontRegardless()
            return
        }
        showDragPanel()
    }

    private func showDragPanel() {
        dragTask?.cancel()
        let fallbackScreen = dragPanel?.screen ?? window?.screen ?? NSScreen.main
        dragPanel?.orderOut(nil)
        didNotifyDismiss = false
        let panel = PermissionDragPanel(appURL: appURL) { [weak self] in
            self?.cancelDragSetup()
        }
        dragPanel = panel
        window?.orderOut(nil)
        if let fallbackScreen {
            panel.position(near: nil, in: fallbackScreen.visibleFrame)
        }
        panel.orderFrontRegardless()
        dragTask = Task { [weak self, weak panel] in
            // Stop positioning once Settings appears so the guide stays where someone moves it.
            var positioningAttempts = 8
            while !Task.isCancelled, let panel, self?.dragPanel === panel {
                guard panel.isVisible else {
                    self?.cancelDragSetup()
                    return
                }
                if positioningAttempts > 0 {
                    positioningAttempts = Self.positionBesideSettings(panel) ? 0 : positioningAttempts - 1
                }
                do {
                    try await Task.sleep(for: .milliseconds(500))
                } catch { return }
                guard !Task.isCancelled, self?.dragPanel === panel else { return }
                self?.refreshPermissionStatus()
            }
        }
    }

    private static func positionBesideSettings(_ panel: PermissionDragPanel) -> Bool {
        guard let frame = settingsFrame() else { return false }
        let center = NSPoint(x: frame.midX, y: frame.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) else { return false }
        panel.position(near: frame, in: screen.visibleFrame)
        return true
    }

    /// Read only window bounds. Accessibility access is not available during setup.
    private static func settingsFrame() -> NSRect? {
        let settings = NSRunningApplication.runningApplications(
            withBundleIdentifier: "com.apple.systempreferences"
        )
        guard let pid = settings.first?.processIdentifier else { return nil }
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        for info in windows {
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
                  info[kCGWindowLayer as String] as? Int == 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  !rect.isEmpty else { continue }
            return CoordinateConverter.appKitRect(
                fromAXRect: rect,
                primaryScreenHeight: CoordinateConverter.primaryScreenHeight
            )
        }
        return nil
    }

    /// A completed drag is not proof of authorization. Only the permission provider can confirm it.
    private func confirmGrant(in panel: PermissionDragPanel) {
        dragTask?.cancel()
        panel.showGranted()
        dragTask = Task { [weak self, weak panel] in
            do {
                try await Task.sleep(for: .milliseconds(900))
            } catch { return }
            guard let panel, self?.grantIsCurrent(in: panel) == true else { return }
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                await NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.2
                    panel.animator().alphaValue = 0
                }
                guard self?.grantIsCurrent(in: panel) == true else { return }
            }
            self?.cancelDragSetup()
        }
        onAccessGranted?()
    }

    private func grantIsCurrent(in panel: PermissionDragPanel) -> Bool {
        guard !Task.isCancelled, dragPanel === panel else { return false }
        refreshPermissionStatus()
        return model.canFinish && dragPanel === panel
    }

    func cancelDragSetup() {
        guard let panel = dragPanel else { return }
        dragTask?.cancel()
        dragTask = nil
        panel.orderOut(nil)
        dragPanel = nil
        notifyDismissed()
    }

    @objc private func finishSetup() {
        guard model.finish() else {
            refreshPermissionStatus()
            return
        }
        window?.close()
    }

    @objc private func dismissWithoutFinishing() {
        window?.orderOut(nil)
        notifyDismissed()
    }

    private func notifyDismissed() {
        guard !didNotifyDismiss else { return }
        didNotifyDismiss = true
        onDismiss?()
    }
}
