import Foundation
import XCTest
@testable import WindowSnap

final class UpdateManagerTests: XCTestCase {
    private let feed = "https://github.com/jeevan-vj/windowsnap/releases/latest/download/appcast.xml"
    private let key = Data(repeating: 42, count: 32).base64EncodedString()

    func testAcceptsOnlyConfiguredProductionFeed() {
        XCTAssertTrue(UpdateManager.hasValidConfiguration(["SUFeedURL": feed, "SUPublicEDKey": key]))
        XCTAssertFalse(UpdateManager.hasValidConfiguration(nil))
        XCTAssertFalse(UpdateManager.hasValidConfiguration(["SUPublicEDKey": key]))
        for url in ["", "http://example.org", feed + "?preview=1", feed + "/other"] {
            XCTAssertFalse(UpdateManager.hasValidConfiguration(["SUFeedURL": url, "SUPublicEDKey": key]))
        }
    }

    func testRejectsMissingMalformedAndWrongLengthKeys() {
        XCTAssertFalse(UpdateManager.hasValidConfiguration(["SUFeedURL": feed]))
        let invalid: [Any] = [false, "", "invalid", key + "\n", Data(repeating: 42, count: 31).base64EncodedString()]
        for value in invalid {
            XCTAssertFalse(UpdateManager.hasValidConfiguration(["SUFeedURL": feed, "SUPublicEDKey": value]))
        }
    }
}
