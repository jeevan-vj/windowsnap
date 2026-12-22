import AppKit
import Foundation
import WindowSnapCapture

/// Lets an owner (e.g. the Screen Zones controller) manage multiple mirror windows,
/// each persisting its own frame and reselection target. When unset, the window
/// falls back to the single-region `RegionShareManager`/`RegionShareController` behaviour.
@MainActor
protocol RegionMirrorWindowDelegate: AnyObject {
    func mirrorWindow(_ window: RegionMirrorWindow, didPersistFrame frame: CGRect)
    func mirrorWindowDidRequestNewRegion(_ window: RegionMirrorWindow)
    func mirrorWindowWillClose(_ window: RegionMirrorWindow)
}

@MainActor
final class RegionMirrorWindow: NSWindow {

    /// Non-nil when this window represents a saved Screen Zone.
    var zoneID: UUID?
    weak var mirrorDelegate: RegionMirrorWindowDelegate?

    private var captureEngine: RegionCaptureEngine?
    private var imageView: NSImageView?
    private var region: ShareRegion
    private var presentationMode: RegionSharePresentationMode
    private var customTitle: String?
    private var pendingStop: Task<Void, Never>?
    private var isPassiveStart = false

    private let minWindowSize = CGSize(width: 320, height: 180)
    private let defaultWindowSize = CGSize(width: 960, height: 540)

    init(region: ShareRegion, presentationMode: RegionSharePresentationMode = .floatingMirror, title: String? = nil) {
        self.region = region
        self.presentationMode = presentationMode
        self.customTitle = (title?.isEmpty == false) ? title : nil

        let initialFrame: CGRect
        if let savedFrame = region.lastMirrorWindowFrame {
            initialFrame = savedFrame
        } else {
            initialFrame = CGRect(origin: .zero, size: defaultWindowSize)
        }

        super.init(
            contentRect: initialFrame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )

        setupWindow()
        setupImageView()
    }

    private func setupWindow() {
        applyPresentationMode()
        minSize = minWindowSize
        isReleasedWhenClosed = false

        if region.lastMirrorWindowFrame == nil {
            center()
        }

        delegate = self

        setupToolbar()
    }

    func updateTitle(_ newTitle: String) {
        customTitle = newTitle.isEmpty ? nil : newTitle
        title = customTitle ?? presentationMode.windowTitle
    }

    private func applyPresentationMode() {
        title = customTitle ?? presentationMode.windowTitle

        switch presentationMode {
        case .floatingMirror:
            level = .normal
            collectionBehavior = [.fullScreenAuxiliary]
        case .virtualDisplayWindow:
            level = .normal
            collectionBehavior = [.fullScreenAuxiliary, .managed]
        }

        updateContentAspectRatio()
    }

    private func updateContentAspectRatio() {
        guard let displayBounds = RegionShareManager.shared.getDisplayBounds(for: region.displayID) else {
            return
        }
        let absoluteRect = region.absoluteRect(for: displayBounds)
        guard absoluteRect.width > 0, absoluteRect.height > 0 else { return }
        contentAspectRatio = NSSize(width: absoluteRect.width, height: absoluteRect.height)
    }

    private func setupToolbar() {
        let toolbar = NSToolbar(identifier: "RegionMirrorToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        self.toolbar = toolbar
    }

    @objc private func selectNewRegionClicked() {
        if let mirrorDelegate {
            mirrorDelegate.mirrorWindowDidRequestNewRegion(self)
        } else {
            RegionShareController.shared.selectNewRegion()
        }
    }

    private func setupImageView() {
        let view = NSImageView(frame: contentRect(forFrameRect: frame))
        view.imageScaling = .scaleProportionallyUpOrDown
        view.autoresizingMask = [.width, .height]
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor

        contentView = view
        imageView = view

        addPlaceholderContent()
    }

    private func addPlaceholderContent() {
        guard let contentView = contentView else { return }

        let label = NSTextField(labelWithString: "Starting capture...")
        label.font = NSFont.systemFont(ofSize: 16, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        label.tag = 999

        contentView.addSubview(label)

        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
        ])
    }

    private func removePlaceholder() {
        contentView?.subviews.first(where: { $0.tag == 999 })?.removeFromSuperview()
    }

    func startCapture(restoring: Bool = false) {
        guard captureEngine == nil else { return }
        guard let displayBounds = RegionShareManager.shared.getDisplayBounds(for: region.displayID) else {
            AppLog.regionShare.error("Could not get display bounds")
            RegionShareManager.shared.setState(.idle)
            return
        }

        isPassiveStart = restoring
        let previousStop = pendingStop
        let absoluteRect = region.absoluteRect(for: displayBounds)
        let newEngine = RegionCaptureEngine(
            displayID: region.displayID,
            cropRect: absoluteRect,
            frameRate: 30
        )
        captureEngine = newEngine
        newEngine.delegate = self

        Task { [weak self] in
            await previousStop?.value
            guard self?.captureEngine === newEngine else { return }
            do {
                try await newEngine.startCapture()
                guard self?.captureEngine === newEngine else {
                    await newEngine.stopCapture()
                    return
                }
                RegionShareManager.shared.setState(.streaming)
            } catch {
                self?.captureEngine(newEngine, didFailWithError: error)
            }
        }
    }

    func stopCapture() {
        guard let engine = captureEngine else { return }
        captureEngine = nil
        engine.requestStop()
        let previousStop = pendingStop
        pendingStop = Task {
            await previousStop?.value
            await engine.stopCapture()
        }
        RegionShareManager.shared.setState(.idle)
    }

    func updateRegion(_ newRegion: ShareRegion) {
        if region.displayID != newRegion.displayID { stopCapture() }
        self.region = newRegion
        updateContentAspectRatio()

        guard let displayBounds = RegionShareManager.shared.getDisplayBounds(for: region.displayID) else {
            return
        }

        let absoluteRect = region.absoluteRect(for: displayBounds)
        captureEngine?.updateCropRect(absoluteRect)
    }

    func updatePresentationMode(_ mode: RegionSharePresentationMode) {
        presentationMode = mode
        applyPresentationMode()
    }

    private func showCaptureError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Capture Failed"
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.beginSheetModal(for: self)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

extension RegionMirrorWindow: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        stopCapture()
        if let mirrorDelegate {
            mirrorDelegate.mirrorWindow(self, didPersistFrame: frame)
            mirrorDelegate.mirrorWindowWillClose(self)
        } else {
            RegionShareManager.shared.updateMirrorWindowFrame(frame)
        }
    }

    func windowDidResize(_ notification: Notification) {
        persistFrame()
    }

    func windowDidMove(_ notification: Notification) {
        persistFrame()
    }

    private func persistFrame() {
        if let mirrorDelegate {
            mirrorDelegate.mirrorWindow(self, didPersistFrame: frame)
        } else {
            RegionShareManager.shared.updateMirrorWindowFrame(frame)
        }
    }
}

extension RegionMirrorWindow: RegionCaptureDelegate {
    func captureEngine(_ engine: RegionCaptureEngine, didOutputFrame image: CGImage) {
        guard engine === captureEngine, isVisible, imageView != nil else { return }
        removePlaceholder()

        let nsImage = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        imageView?.image = nsImage
    }

    func captureEngine(_ engine: RegionCaptureEngine, didFailWithError error: Error) {
        guard engine === captureEngine else { return }
        stopCapture()
        AppLog.regionShare.error("Capture failed: \(error.localizedDescription, privacy: .public)")
        imageView?.image = nil
        removePlaceholder()
        addPlaceholderContent()
        if let label = contentView?.subviews.first(where: { $0.tag == 999 }) as? NSTextField {
            label.stringValue = error.localizedDescription
        }
        if !isPassiveStart && isVisible { showCaptureError(error) }
    }
}

extension RegionMirrorWindow: NSToolbarDelegate {
    private static let selectNewRegionItemID = NSToolbarItem.Identifier("SelectNewRegion")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        return [.flexibleSpace, Self.selectNewRegionItemID]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        return [Self.selectNewRegionItemID, .flexibleSpace]
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        if itemIdentifier == Self.selectNewRegionItemID {
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "New Region"
            item.paletteLabel = "Select New Region"
            item.toolTip = "Select a new screen region to share"
            item.image = NSImage(
                systemSymbolName: "rectangle.dashed.badge.record",
                accessibilityDescription: "Select New Region"
            )
            item.target = self
            item.action = #selector(selectNewRegionClicked)
            return item
        }
        return nil
    }
}
