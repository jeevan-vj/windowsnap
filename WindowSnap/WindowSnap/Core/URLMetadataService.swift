import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Resolves a page title and favicon for clipboard URLs.
///
/// Results are cached in memory for the lifetime of the process. Only `http`/`https`
/// URLs are fetched, bodies are size-capped, and requests time out quickly so a slow
/// site never stalls enrichment.
actor URLMetadataService {
    static let shared = URLMetadataService()

    struct Metadata: Sendable {
        let title: String?
        let faviconBase64: String?
    }

    private let session: URLSession
    private var titleCache: [String: Metadata] = [:]
    private var faviconCache: [String: String] = [:]
    private var inFlightHosts: Set<String> = []

    private let maxBodyBytes = 512 * 1024
    private let faviconPixelSize = 36

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 6
        configuration.timeoutIntervalForResource = 10
        configuration.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 WindowSnap",
            "Accept": "text/html,application/xhtml+xml"
        ]
        session = URLSession(configuration: configuration)
    }

    /// Returns a title and favicon for `url`, fetching them once and caching thereafter.
    func metadata(for url: URL) async -> Metadata? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return nil
        }

        let key = url.absoluteString
        if let cached = titleCache[key] { return cached }

        let title = await fetchTitle(from: url)
        let favicon = await favicon(for: url)
        let metadata = Metadata(title: title, faviconBase64: favicon)
        titleCache[key] = metadata
        return metadata
    }

    // MARK: - Title

    private func fetchTitle(from url: URL) async -> String? {
        guard let (data, response) = try? await session.data(from: url),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return nil
        }

        let capped = data.prefix(maxBodyBytes)
        let encoding = Self.textEncoding(from: http) ?? .utf8
        let html = String(data: capped, encoding: encoding)
            ?? String(data: capped, encoding: .utf8)
            ?? String(decoding: capped, as: UTF8.self)
        return Self.parseTitle(from: html)
    }

    private static func textEncoding(from response: HTTPURLResponse) -> String.Encoding? {
        guard let name = response.textEncodingName as CFString? else { return nil }
        let cfEncoding = CFStringConvertIANACharSetNameToEncoding(name)
        guard cfEncoding != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
    }

    private static func parseTitle(from html: String) -> String? {
        guard let openRange = html.range(of: "<title", options: [.caseInsensitive]),
              let gtRange = html.range(of: ">", range: openRange.upperBound..<html.endIndex),
              let closeRange = html.range(of: "</title>", options: [.caseInsensitive],
                                          range: gtRange.upperBound..<html.endIndex) else {
            return nil
        }
        let raw = String(html[gtRange.upperBound..<closeRange.lowerBound])
        let decoded = raw
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
        let collapsed = decoded
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let trimmed = collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.count > 120 ? String(trimmed.prefix(120)) + "\u{2026}" : trimmed
    }

    // MARK: - Favicon

    private func favicon(for url: URL) async -> String? {
        guard let host = url.host else { return nil }
        if let cached = faviconCache[host] { return cached }
        guard !inFlightHosts.contains(host) else { return nil }
        inFlightHosts.insert(host)
        defer { inFlightHosts.remove(host) }

        for candidate in faviconCandidates(for: url) {
            guard let (data, response) = try? await session.data(from: candidate),
                  let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let encoded = Self.downscaledPNGBase64(from: data, maxPixel: faviconPixelSize) else {
                continue
            }
            faviconCache[host] = encoded
            return encoded
        }
        return nil
    }

    private func faviconCandidates(for url: URL) -> [URL] {
        var components = URLComponents()
        components.scheme = url.scheme
        components.host = url.host
        components.port = url.port
        var candidates: [URL] = []
        for path in ["/favicon.ico", "/favicon.png", "/apple-touch-icon.png"] {
            components.path = path
            if let candidate = components.url { candidates.append(candidate) }
        }
        return candidates
    }

    /// Decodes favicon bytes and re-encodes a square thumbnail as base64 PNG using ImageIO (thread-safe).
    private static func downscaledPNGBase64(from data: Data, maxPixel: Int) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let outputData = NSMutableData()
        let type = UTType.png.identifier as CFString
        guard let destination = CGImageDestinationCreateWithData(outputData, type, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, thumbnail, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return (outputData as Data).base64EncodedString()
    }
}
