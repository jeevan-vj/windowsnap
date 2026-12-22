import CoreGraphics
import WindowSnapCore
import XCTest

final class GridCalculatorTests: XCTestCase {
    func testPreviewsMatchSnapFramesAcrossScreenOrigins() throws {
        for origin in [CGPoint.zero, CGPoint(x: -1680, y: -100), CGPoint(x: 1920, y: 900)] {
            let screen = CGRect(origin: origin, size: CGSize(width: 1680, height: 1050))
            let axScreen = WorkspaceCoordinateMath.axFrame(fromAppKit: screen, primaryScreenHeight: 1080)
            for position in GridPosition.allCases {
                let preview = try XCTUnwrap(GridCalculator.previewFrame(for: position, in: screen))
                let target = GridCalculator.axFrame(for: position, in: axScreen)
                XCTAssertEqual(WorkspaceCoordinateMath.axFrame(fromAppKit: preview, primaryScreenHeight: 1080), target)
                XCTAssertTrue(screen.contains(preview))
            }
        }
    }

    func testInvertedVerticalOriginsAndInvalidScreens() {
        let screen = CGRect(x: -800, y: -600, width: 800, height: 600)
        XCTAssertEqual(GridCalculator.axFrame(for: .topHalf, in: screen)?.minY, -600)
        XCTAssertEqual(GridCalculator.previewFrame(for: .topHalf, in: screen)?.minY, -300)
        XCTAssertNil(GridCalculator.axFrame(for: .maximize, in: .zero))
    }
}
