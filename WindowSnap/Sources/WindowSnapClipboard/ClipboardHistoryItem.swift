import Foundation
import AppKit

package struct ClipboardHistoryItem: Codable {
    package let id: UUID
    package let content: String
    package let type: ClipboardItemType
    package let timestamp: Date
    package let preview: String
    package let thumbnail: String? // Base64 encoded thumbnail for images
    /// Pixel dimensions of the source image when captured (optional for legacy items).
    package let imageWidth: Int?
    package let imageHeight: Int?
    package let isPinned: Bool
    /// Bundle identifier of the app that was frontmost when the item was copied.
    package let sourceBundleIdentifier: String?
    /// Localized name of the source app, captured so it survives even if the app is uninstalled.
    package let sourceAppName: String?
    /// Page title fetched for `.url` items (resolved asynchronously after capture).
    package let urlTitle: String?
    /// Base64 encoded favicon for `.url` items (resolved asynchronously after capture).
    package let faviconData: String?

    package init(
        content: String,
        type: ClipboardItemType,
        thumbnail: String? = nil,
        imageWidth: Int? = nil,
        imageHeight: Int? = nil,
        isPinned: Bool = false,
        sourceBundleIdentifier: String? = nil,
        sourceAppName: String? = nil,
        urlTitle: String? = nil,
        faviconData: String? = nil
    ) {
        self.id = UUID()
        self.content = content
        self.type = type
        self.timestamp = Date()
        self.preview = Self.generatePreview(from: content, type: type)
        self.thumbnail = thumbnail
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.isPinned = isPinned
        self.sourceBundleIdentifier = sourceBundleIdentifier
        self.sourceAppName = sourceAppName
        self.urlTitle = urlTitle
        self.faviconData = faviconData
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        content = try container.decode(String.self, forKey: .content)
        type = try container.decode(ClipboardItemType.self, forKey: .type)
        timestamp = try container.decode(Date.self, forKey: .timestamp)
        preview = try container.decode(String.self, forKey: .preview)
        thumbnail = try container.decodeIfPresent(String.self, forKey: .thumbnail)
        imageWidth = try container.decodeIfPresent(Int.self, forKey: .imageWidth)
        imageHeight = try container.decodeIfPresent(Int.self, forKey: .imageHeight)
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        sourceBundleIdentifier = try container.decodeIfPresent(String.self, forKey: .sourceBundleIdentifier)
        sourceAppName = try container.decodeIfPresent(String.self, forKey: .sourceAppName)
        urlTitle = try container.decodeIfPresent(String.self, forKey: .urlTitle)
        faviconData = try container.decodeIfPresent(String.self, forKey: .faviconData)
    }

    private enum CodingKeys: String, CodingKey {
        case id, content, type, timestamp, preview, thumbnail, imageWidth, imageHeight, isPinned
        case sourceBundleIdentifier, sourceAppName, urlTitle, faviconData
    }

    package init(
        id: UUID,
        content: String,
        type: ClipboardItemType,
        timestamp: Date,
        preview: String,
        thumbnail: String? = nil,
        imageWidth: Int? = nil,
        imageHeight: Int? = nil,
        isPinned: Bool = false,
        sourceBundleIdentifier: String? = nil,
        sourceAppName: String? = nil,
        urlTitle: String? = nil,
        faviconData: String? = nil
    ) {
        self.id = id
        self.content = content
        self.type = type
        self.timestamp = timestamp
        self.preview = preview
        self.thumbnail = thumbnail
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.isPinned = isPinned
        self.sourceBundleIdentifier = sourceBundleIdentifier
        self.sourceAppName = sourceAppName
        self.urlTitle = urlTitle
        self.faviconData = faviconData
    }

    /// Returns a copy with an updated pin state, optionally refreshing the timestamp.
    package func withPinState(_ pinned: Bool, timestamp: Date? = nil) -> ClipboardHistoryItem {
        ClipboardHistoryItem(
            id: id,
            content: content,
            type: type,
            timestamp: timestamp ?? self.timestamp,
            preview: preview,
            thumbnail: thumbnail,
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            isPinned: pinned,
            sourceBundleIdentifier: sourceBundleIdentifier,
            sourceAppName: sourceAppName,
            urlTitle: urlTitle,
            faviconData: faviconData
        )
    }

    /// Returns a copy enriched with resolved URL metadata.
    package func withURLMetadata(title: String?, faviconData: String?) -> ClipboardHistoryItem {
        ClipboardHistoryItem(
            id: id,
            content: content,
            type: type,
            timestamp: timestamp,
            preview: preview,
            thumbnail: thumbnail,
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            isPinned: isPinned,
            sourceBundleIdentifier: sourceBundleIdentifier,
            sourceAppName: sourceAppName,
            urlTitle: title ?? urlTitle,
            faviconData: faviconData ?? self.faviconData
        )
    }

    package static func makePreview(from content: String, type: ClipboardItemType) -> String {
        generatePreview(from: content, type: type)
    }

    private static func generatePreview(from content: String, type: ClipboardItemType) -> String {
        switch type {
        case .text:
            // Limit preview to first 100 characters and replace newlines with spaces
            let cleaned = content.replacingOccurrences(of: "\n", with: " ")
                                .replacingOccurrences(of: "\t", with: " ")
                                .trimmingCharacters(in: .whitespacesAndNewlines)

            if cleaned.count > 100 {
                return String(cleaned.prefix(100)) + "..."
            }
            return cleaned

        case .url:
            return content

        case .richText:
            if let data = content.data(using: .utf8),
               let attributed = try? NSAttributedString(
                data: data,
                options: [.documentType: NSAttributedString.DocumentType.rtf],
                documentAttributes: nil
               ) {
                return generatePreview(from: attributed.string, type: .text)
            }
            return generatePreview(from: content, type: .text)

        case .image:
            return "[Image]"

        case .file:
            return "[File: \(URL(string: content)?.lastPathComponent ?? content)]"
        }
    }
}

extension ClipboardHistoryItem {
    /// Plain-text representation used for counting words and characters.
    private var plainText: String {
        if type == .richText,
           let data = content.data(using: .utf8),
           let attributed = try? NSAttributedString(
            data: data,
            options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: nil
           ) {
            return attributed.string
        }
        return content
    }

    /// Host component of a `.url` item's address, e.g. `github.com`.
    package var domain: String? {
        guard type == .url, let host = URL(string: content)?.host else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Short right-aligned metadata tag shown on the row (dimensions, size, word count…).
    package var metadataTag: String? {
        switch type {
        case .image:
            if let width = imageWidth, let height = imageHeight {
                return "\(width) \u{00D7} \(height)"
            }
            return nil
        case .file:
            let ext = URL(string: content)?.pathExtension ?? ""
            return ext.isEmpty ? nil : ext.uppercased()
        case .text, .url, .richText:
            let text = plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let words = text.split { $0.isWhitespace || $0.isNewline }.count
            if words >= 5 {
                return "\(words) words"
            }
            let count = text.count
            return "\(count) char\(count == 1 ? "" : "s")"
        }
    }
}

package enum ClipboardItemType: String, CaseIterable, Codable {
    case text = "text"
    case url = "url"
    case richText = "richText"
    case image = "image"
    case file = "file"

    package var displayName: String {
        switch self {
        case .text:
            return "Text"
        case .url:
            return "URL"
        case .richText:
            return "Rich Text"
        case .image:
            return "Image"
        case .file:
            return "File"
        }
    }

    package var icon: String {
        switch self {
        case .text:
            return "doc.text"
        case .url:
            return "link"
        case .richText:
            return "doc.richtext"
        case .image:
            return "photo"
        case .file:
            return "doc"
        }
    }
}
