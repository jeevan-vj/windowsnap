import CoreGraphics

/// Computes snap frames in Accessibility coordinates and mirrors them for AppKit previews.
package enum GridCalculator {
    package static func axFrame(
        for position: GridPosition,
        in screen: CGRect,
        currentSize: CGSize? = nil
    ) -> CGRect? {
        guard screen.width > 0, screen.height > 0 else { return nil }
        let halfWidth = screen.width / 2
        let halfHeight = screen.height / 2
        let third = screen.width / 3
        let x = screen.minX
        let y = screen.minY

        switch position {
        case .leftHalf:
            return CGRect(x: x, y: y, width: halfWidth, height: screen.height)
        case .rightHalf:
            return CGRect(x: screen.midX, y: y, width: halfWidth, height: screen.height)
        case .topHalf:
            return CGRect(x: x, y: y, width: screen.width, height: halfHeight)
        case .bottomHalf:
            return CGRect(x: x, y: screen.midY, width: screen.width, height: halfHeight)
        case .topLeft:
            return CGRect(x: x, y: y, width: halfWidth, height: halfHeight)
        case .topRight:
            return CGRect(x: screen.midX, y: y, width: halfWidth, height: halfHeight)
        case .bottomLeft:
            return CGRect(x: x, y: screen.midY, width: halfWidth, height: halfHeight)
        case .bottomRight:
            return CGRect(x: screen.midX, y: screen.midY, width: halfWidth, height: halfHeight)
        case .leftThird:
            return CGRect(x: x, y: y, width: third, height: screen.height)
        case .centerThird:
            return CGRect(x: x + third, y: y, width: third, height: screen.height)
        case .rightThird:
            return CGRect(x: x + 2 * third, y: y, width: third, height: screen.height)
        case .leftTwoThirds:
            return CGRect(x: x, y: y, width: 2 * third, height: screen.height)
        case .rightTwoThirds:
            return CGRect(x: x + third, y: y, width: 2 * third, height: screen.height)
        case .maximize:
            return screen
        case .center:
            let size = currentSize ?? CGSize(width: min(800, screen.width * 0.8), height: min(600, screen.height * 0.8))
            let width = min(max(size.width, 100), screen.width)
            let height = min(max(size.height, 100), screen.height)
            return CGRect(x: screen.midX - width / 2, y: screen.midY - height / 2, width: width, height: height)
        }
    }

    package static func previewFrame(for position: GridPosition, in screen: CGRect) -> CGRect? {
        guard var frame = axFrame(for: position, in: screen, currentSize: CGSize(width: 800, height: 600)) else {
            return nil
        }
        frame.origin.y = screen.minY + (screen.maxY - frame.maxY)
        return frame
    }
}
