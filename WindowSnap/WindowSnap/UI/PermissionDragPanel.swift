import AppKit
import QuartzCore

/// Offers the running app bundle for dragging into the Accessibility list.
@MainActor
final class PermissionDragPanel: NSPanel {
    private let onCancel: () -> Void
    private let icon: PermissionDragIcon
    private let arrow = NSImageView()
    private let heading = NSTextField(wrappingLabelWithString: "Drag WindowSnap into\nthe Accessibility list")
    private let detail = NSTextField(wrappingLabelWithString:
        "If WindowSnap is listed, turn it on.\nIf you can’t drop it, click + to add it."
    )
    private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    private lazy var arrowOffset = arrow.centerXAnchor.constraint(equalTo: icon.centerXAnchor)
    private var targetX: CGFloat = 0

    /// Creates a nonactivating guide so System Settings can keep focus.
    init(appURL: URL, onCancel: @escaping () -> Void) {
        self.onCancel = onCancel
        icon = PermissionDragIcon(appURL: appURL)
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 272, height: 216),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        title = "WindowSnap Accessibility access"
        isFloatingPanel = true
        level = .floating
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        isRestorable = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        buildContent()
        icon.onPressChange = { [weak self] in self?.updateMotion() }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(updateMotion),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateArrow), name: NSWindow.didMoveNotification, object: self
        )
    }

    /// Places the guide beside Settings in AppKit screen coordinates.
    func position(near settingsFrame: NSRect?, in visibleFrame: NSRect) {
        let gap: CGFloat = 16
        var x = visibleFrame.minX + gap
        if let settingsFrame {
            let left = settingsFrame.minX - visibleFrame.minX
            let right = visibleFrame.maxX - settingsFrame.maxX
            // If neither side fits, overlap the sidebar and keep the switches visible.
            let preferLeft = left >= frame.width || right < frame.width
            x = preferLeft ? settingsFrame.minX - frame.width - gap : settingsFrame.maxX + gap
        }
        let y = (settingsFrame ?? visibleFrame).midY - frame.height / 2
        targetX = (settingsFrame ?? visibleFrame).midX
        setFrameOrigin(NSPoint(
            x: max(visibleFrame.minX, min(x, visibleFrame.maxX - frame.width)),
            y: max(visibleFrame.minY, min(y, visibleFrame.maxY - frame.height))
        ))
        updateArrow()
    }

    /// Replaces the drag instructions with confirmation until the owner dismisses the panel.
    func showGranted() {
        icon.showGranted()
        arrow.isHidden = true
        updateMotion()
        cancelButton.isHidden = true
        heading.stringValue = "Accessibility enabled"
        detail.stringValue = "WindowSnap can now move\nand resize windows."
    }

    /// Publishes the app’s file URL, using the icon only as the drag preview.
    static func dragItem(for appURL: URL, image: NSImage, frame: NSRect) -> NSDraggingItem {
        let item = NSDraggingItem(pasteboardWriter: appURL as NSURL)
        item.setDraggingFrame(frame, contents: image)
        return item
    }

    private func buildContent() {
        let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 18
        background.layer?.cornerCurve = .continuous
        background.layer?.masksToBounds = true
        contentView = background

        heading.font = .systemFont(ofSize: 16, weight: .semibold)
        heading.alignment = .center
        detail.font = .systemFont(ofSize: 13)
        detail.textColor = .secondaryLabelColor
        detail.alignment = .center
        let stack = NSStackView(views: [icon, heading, detail])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.distribution = .fill
        stack.clipsToBounds = false
        stack.spacing = 10

        arrow.wantsLayer = true
        arrow.symbolConfiguration = .init(pointSize: 26, weight: .semibold)
        arrow.contentTintColor = .controlAccentColor
        arrow.setAccessibilityElement(false)
        cancelButton.target = self
        cancelButton.action = #selector(cancelSetup)
        cancelButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Cancel")
        cancelButton.imagePosition = .imageOnly
        cancelButton.isBordered = false
        cancelButton.contentTintColor = .secondaryLabelColor
        cancelButton.toolTip = "Cancel"
        cancelButton.setAccessibilityLabel("Cancel")

        for view in [stack, arrow, cancelButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            background.addSubview(view)
        }
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: background.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: background.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 80),
            icon.heightAnchor.constraint(equalToConstant: 80),
            heading.widthAnchor.constraint(equalTo: background.widthAnchor, constant: -32),
            detail.widthAnchor.constraint(equalTo: heading.widthAnchor),
            arrow.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            arrowOffset,
            cancelButton.topAnchor.constraint(equalTo: background.topAnchor, constant: 6),
            cancelButton.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -6),
            cancelButton.widthAnchor.constraint(equalToConstant: 28),
            cancelButton.heightAnchor.constraint(equalToConstant: 28)
        ])
    }

    @objc private func updateArrow(_ notification: Notification? = nil) {
        let pointsRight = frame.midX <= targetX
        let offset: CGFloat = pointsRight ? 74 : -74
        guard arrowOffset.constant != offset else { return }
        arrowOffset.constant = offset
        arrow.image = NSImage(systemSymbolName: pointsRight ? "arrow.right" : "arrow.left", accessibilityDescription: nil)
        updateMotion()
    }

    @objc private func updateMotion(_ notification: Notification? = nil) {
        icon.layer?.removeAnimation(forKey: "bounce")
        arrow.layer?.removeAnimation(forKey: "bounce")
        guard !arrow.isHidden, !icon.isPressed, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }

        let nudge = arrowOffset.constant > 0 ? 5.0 : -5.0
        for (layer, axis, distance) in [(icon.layer, "y", 6.0), (arrow.layer, "x", nudge)] {
            let bounce = CAKeyframeAnimation(keyPath: "transform.translation.\(axis)")
            bounce.values = [0, distance, 0, distance / 3, 0, 0]
            bounce.keyTimes = [0, 0.12, 0.24, 0.32, 0.4, 1]
            bounce.calculationMode = .cubic
            bounce.duration = 2
            bounce.repeatCount = .infinity
            layer?.add(bounce, forKey: "bounce")
        }
    }

    @objc private func cancelSetup() {
        onCancel()
    }
}

@MainActor
private final class PermissionDragIcon: NSImageView, NSDraggingSource {
    private var appURL: URL?
    var onPressChange: (() -> Void)?
    private(set) var isPressed = false {
        didSet {
            if isPressed != oldValue { onPressChange?() }
        }
    }

    init(appURL: URL) {
        self.appURL = appURL
        super.init(frame: .zero)
        image = NSWorkspace.shared.icon(forFile: appURL.path)
        imageScaling = .scaleProportionallyUpOrDown
        setAccessibilityLabel("WindowSnap")
        setAccessibilityHelp("Drag this icon into the Accessibility list in System Settings.")
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        if appURL != nil {
            addCursorRect(bounds, cursor: .openHand)
        }
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
    }

    override func mouseUp(with event: NSEvent) {
        isPressed = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard isPressed, let appURL, let image else { return }
        let item = PermissionDragPanel.dragItem(for: appURL, image: image, frame: bounds)
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication && appURL != nil ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isPressed = false
    }

    func showGranted() {
        appURL = nil
        window?.invalidateCursorRects(for: self)
        imageScaling = .scaleProportionallyDown
        symbolConfiguration = .init(pointSize: 52, weight: .medium)
        image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
        contentTintColor = .systemGreen
        setAccessibilityHelp(nil)
        setAccessibilityElement(false)
    }
}
