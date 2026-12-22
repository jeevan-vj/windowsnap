import Foundation
import CoreGraphics

package struct ShareRegion: Codable, Equatable {
    package let id: UUID
    package var displayID: CGDirectDisplayID
    package var normalizedRect: CGRect
    package var lastMirrorWindowFrame: CGRect?
    package let createdDate: Date
    /// User-facing label shown as the window title and in the Screen Zones menu.
    package var name: String
    /// Whether this zone's mirror window should be restored on launch.
    package var isOpen: Bool

    package init(
        displayID: CGDirectDisplayID,
        normalizedRect: CGRect,
        name: String = "",
        isOpen: Bool = false
    ) {
        self.id = UUID()
        self.displayID = displayID
        self.normalizedRect = normalizedRect
        self.lastMirrorWindowFrame = nil
        self.createdDate = Date()
        self.name = name
        self.isOpen = isOpen
    }

    private enum CodingKeys: String, CodingKey {
        case id, displayID, normalizedRect, lastMirrorWindowFrame, createdDate, name, isOpen
    }

    // Custom decoder so regions saved before `name`/`isOpen` existed still load.
    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        displayID = try container.decode(CGDirectDisplayID.self, forKey: .displayID)
        normalizedRect = try container.decode(CGRect.self, forKey: .normalizedRect)
        lastMirrorWindowFrame = try container.decodeIfPresent(CGRect.self, forKey: .lastMirrorWindowFrame)
        createdDate = try container.decode(Date.self, forKey: .createdDate)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        isOpen = try container.decodeIfPresent(Bool.self, forKey: .isOpen) ?? false
    }

    package func absoluteRect(for displayBounds: CGRect) -> CGRect {
        return CGRect(
            x: displayBounds.origin.x + normalizedRect.origin.x * displayBounds.width,
            y: displayBounds.origin.y + normalizedRect.origin.y * displayBounds.height,
            width: normalizedRect.width * displayBounds.width,
            height: normalizedRect.height * displayBounds.height
        )
    }

    package static func normalizedRect(from absoluteRect: CGRect, in displayBounds: CGRect) -> CGRect {
        guard displayBounds.width > 0, displayBounds.height > 0 else { return .zero }
        return CGRect(
            x: (absoluteRect.origin.x - displayBounds.origin.x) / displayBounds.width,
            y: (absoluteRect.origin.y - displayBounds.origin.y) / displayBounds.height,
            width: absoluteRect.width / displayBounds.width,
            height: absoluteRect.height / displayBounds.height
        )
    }

    /// Maps an overlay-view rect (AppKit, bottom-left, overlay points) into
    /// `CGDisplayBounds` space, scaling both axes when the two frames differ.
    package static func captureRect(
        fromViewRect viewRect: CGRect,
        overlayFrame: CGRect,
        displayBounds: CGRect
    ) -> CGRect {
        guard overlayFrame.width > 0, overlayFrame.height > 0 else { return .zero }
        let scaleX = displayBounds.width / overlayFrame.width
        let scaleY = displayBounds.height / overlayFrame.height
        return CGRect(
            x: displayBounds.origin.x + viewRect.origin.x * scaleX,
            y: displayBounds.origin.y + viewRect.origin.y * scaleY,
            width: viewRect.width * scaleX,
            height: viewRect.height * scaleY
        )
    }

    package func withUpdatedMirrorFrame(_ frame: CGRect) -> ShareRegion {
        var copy = self
        copy.lastMirrorWindowFrame = frame
        return copy
    }

    /// Keeps the same identity, name and open state while re-targeting the capture area.
    /// Used when a zone's area is reselected (possibly onto a different display).
    package func withUpdatedGeometry(displayID: CGDirectDisplayID, normalizedRect: CGRect) -> ShareRegion {
        var copy = self
        copy.displayID = displayID
        copy.normalizedRect = normalizedRect
        return copy
    }
}
