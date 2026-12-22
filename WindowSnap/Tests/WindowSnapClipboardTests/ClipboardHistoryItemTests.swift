import AppKit
import Foundation
@testable import WindowSnapClipboard
import XCTest

final class ClipboardHistoryItemTests: XCTestCase {
    func testTextPreviewTruncatesAt100Characters() {
        let longText = String(repeating: "a", count: 120)
        let preview = ClipboardHistoryItem.makePreview(from: longText, type: .text)
        XCTAssertTrue(preview.hasSuffix("..."))
        XCTAssertEqual(preview.count, 103)
    }

    func testTextPreviewNormalizesWhitespace() {
        let preview = ClipboardHistoryItem.makePreview(from: "line one\nline two", type: .text)
        XCTAssertEqual(preview, "line one line two")
    }

    func testURLPreviewReturnsFullContent() {
        let url = "https://example.com/path"
        let preview = ClipboardHistoryItem.makePreview(from: url, type: .url)
        XCTAssertEqual(preview, url)
    }

    func testRichTextPreviewStripsMarkup() throws {
        let attributed = NSAttributedString(string: "Hello world")
        let rtf = try attributed.data(
            from: NSRange(location: 0, length: attributed.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        let rtfString = try XCTUnwrap(String(data: rtf, encoding: .utf8))
        let preview = ClipboardHistoryItem.makePreview(from: rtfString, type: .richText)
        XCTAssertEqual(preview, "Hello world")
        XCTAssertFalse(preview.contains("\\rtf"))
    }

    func testImagePreviewPlaceholder() {
        let preview = ClipboardHistoryItem.makePreview(from: "base64data", type: .image)
        XCTAssertEqual(preview, "[Image]")
    }

    func testFilePreviewUsesLastPathComponent() {
        let preview = ClipboardHistoryItem.makePreview(
            from: "file:///Users/test/Documents/report.pdf",
            type: .file
        )
        XCTAssertEqual(preview, "[File: report.pdf]")
    }

    func testInitSetsPreviewFromContent() {
        let item = ClipboardHistoryItem(content: "short text", type: .text)
        XCTAssertEqual(item.preview, "short text")
        XCTAssertFalse(item.isPinned)
    }

    func testDomainStripsWWWForURLItems() {
        let item = ClipboardHistoryItem(content: "https://www.github.com/gitroomhq/postiz", type: .url)
        XCTAssertEqual(item.domain, "github.com")
    }

    func testDomainIsNilForNonURLItems() {
        let item = ClipboardHistoryItem(content: "https://example.com", type: .text)
        XCTAssertNil(item.domain)
    }

    func testMetadataTagReportsImageDimensions() {
        let item = ClipboardHistoryItem(content: "x", type: .image, imageWidth: 2048, imageHeight: 1152)
        XCTAssertEqual(item.metadataTag, "2048 \u{00D7} 1152")
    }

    func testMetadataTagReportsFileExtension() {
        let item = ClipboardHistoryItem(content: "file:///tmp/report.pdf", type: .file)
        XCTAssertEqual(item.metadataTag, "PDF")
    }

    func testMetadataTagCountsWordsForLongerText() {
        let item = ClipboardHistoryItem(content: "one two three four five six", type: .text)
        XCTAssertEqual(item.metadataTag, "6 words")
    }

    func testMetadataTagCountsCharactersForShortText() {
        let item = ClipboardHistoryItem(content: "hello", type: .text)
        XCTAssertEqual(item.metadataTag, "5 chars")
    }

    func testWithPinStatePreservesSourceAndURLMetadata() {
        let item = ClipboardHistoryItem(
            content: "https://example.com",
            type: .url,
            sourceBundleIdentifier: "com.apple.Safari",
            sourceAppName: "Safari",
            urlTitle: "Example",
            faviconData: "abc"
        )
        let pinned = item.withPinState(true)
        XCTAssertTrue(pinned.isPinned)
        XCTAssertEqual(pinned.sourceBundleIdentifier, "com.apple.Safari")
        XCTAssertEqual(pinned.sourceAppName, "Safari")
        XCTAssertEqual(pinned.urlTitle, "Example")
        XCTAssertEqual(pinned.faviconData, "abc")
        XCTAssertEqual(pinned.id, item.id)
    }

    func testWithURLMetadataAppliesProvidedValues() {
        let item = ClipboardHistoryItem(content: "https://example.com", type: .url, urlTitle: "Original")
        let updated = item.withURLMetadata(title: "New", faviconData: "icon")
        XCTAssertEqual(updated.urlTitle, "New")
        XCTAssertEqual(updated.faviconData, "icon")
    }

    func testWithURLMetadataKeepsExistingWhenNilPassed() {
        let item = ClipboardHistoryItem(
            content: "https://example.com", type: .url, urlTitle: "Original", faviconData: "icon"
        )
        let updated = item.withURLMetadata(title: nil, faviconData: nil)
        XCTAssertEqual(updated.urlTitle, "Original")
        XCTAssertEqual(updated.faviconData, "icon")
    }

    func testCodableRoundTripPreservesNewFields() throws {
        let item = ClipboardHistoryItem(
            content: "https://example.com",
            type: .url,
            sourceBundleIdentifier: "com.apple.Safari",
            sourceAppName: "Safari",
            urlTitle: "Example Domain",
            faviconData: "ZmF2aWNvbg=="
        )
        let data = try JSONEncoder().encode(item)
        let decoded = try JSONDecoder().decode(ClipboardHistoryItem.self, from: data)
        XCTAssertEqual(decoded.sourceBundleIdentifier, "com.apple.Safari")
        XCTAssertEqual(decoded.sourceAppName, "Safari")
        XCTAssertEqual(decoded.urlTitle, "Example Domain")
        XCTAssertEqual(decoded.faviconData, "ZmF2aWNvbg==")
    }
}
