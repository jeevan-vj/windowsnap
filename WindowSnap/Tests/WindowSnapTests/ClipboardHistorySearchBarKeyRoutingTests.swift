import AppKit
import XCTest
@testable import WindowSnap

/// Guards the fix for the core bug: Return/arrows while the search field is
/// focused must drive the list (paste / move selection) instead of being
/// swallowed by the search field, which made "Enter to paste" do nothing.
final class ClipboardHistorySearchBarKeyRoutingTests: XCTestCase {

    @MainActor
    func testReturnConfirmsSelection() {
        let (bar, spy, editor) = makeBar()
        let handled = bar.control(bar.searchField, textView: editor,
                                  doCommandBy: #selector(NSResponder.insertNewline(_:)))
        XCTAssertTrue(handled, "Return must be consumed so the field does not just re-filter")
        XCTAssertEqual(spy.confirmCount, 1)
        XCTAssertEqual(spy.moves, [])
    }

    @MainActor
    func testDownArrowMovesSelectionForward() {
        let (bar, spy, editor) = makeBar()
        let handled = bar.control(bar.searchField, textView: editor,
                                  doCommandBy: #selector(NSResponder.moveDown(_:)))
        XCTAssertTrue(handled)
        XCTAssertEqual(spy.moves, [1])
        XCTAssertEqual(spy.confirmCount, 0)
    }

    @MainActor
    func testUpArrowMovesSelectionBackward() {
        let (bar, spy, editor) = makeBar()
        let handled = bar.control(bar.searchField, textView: editor,
                                  doCommandBy: #selector(NSResponder.moveUp(_:)))
        XCTAssertTrue(handled)
        XCTAssertEqual(spy.moves, [-1])
    }

    @MainActor
    func testUnrelatedCommandIsNotIntercepted() {
        let (bar, spy, editor) = makeBar()
        let handled = bar.control(bar.searchField, textView: editor,
                                  doCommandBy: #selector(NSResponder.insertTab(_:)))
        XCTAssertFalse(handled, "Tab and other commands must fall through to default handling")
        XCTAssertEqual(spy.confirmCount, 0)
        XCTAssertEqual(spy.moves, [])
    }

    // MARK: - Helpers

    @MainActor
    private func makeBar() -> (ClipboardHistorySearchBar, SpyDelegate, NSTextView) {
        let bar = ClipboardHistorySearchBar(frame: .zero)
        let spy = SpyDelegate()
        bar.delegate = spy
        return (bar, spy, NSTextView())
    }

    private final class SpyDelegate: ClipboardHistorySearchBarDelegate {
        var confirmCount = 0
        var moves: [Int] = []

        func searchBarTextDidChange(_ searchBar: ClipboardHistorySearchBar) {}
        func searchBarClearHistoryRequested(_ searchBar: ClipboardHistorySearchBar) {}
        func searchBarCloseRequested(_ searchBar: ClipboardHistorySearchBar) {}
        func searchBarFocusDidChange(_ searchBar: ClipboardHistorySearchBar, focused: Bool) {}
        func searchBarDidConfirmSelection(_ searchBar: ClipboardHistorySearchBar) { confirmCount += 1 }
        func searchBar(_ searchBar: ClipboardHistorySearchBar, didRequestMove direction: Int) {
            moves.append(direction)
        }
    }
}
