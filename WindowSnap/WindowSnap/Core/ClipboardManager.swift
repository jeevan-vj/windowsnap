import Foundation
import AppKit
import WindowSnapClipboard

// MARK: - Error Types

enum ClipboardError: Error, LocalizedError {
    case persistenceFailed(underlying: Error)
    case corruptedData(description: String)
    case sizeLimitExceeded(size: Int, limit: Int)
    case imageProcessingFailed
    case invalidData(description: String)

    var errorDescription: String? {
        switch self {
        case .persistenceFailed(let error):
            return "Failed to save clipboard history: \(error.localizedDescription)"
        case .corruptedData(let description):
            return "Corrupted clipboard data: \(description)"
        case .sizeLimitExceeded(let size, let limit):
            return "Content size (\(size) bytes) exceeds limit (\(limit) bytes)"
        case .imageProcessingFailed:
            return "Failed to process image"
        case .invalidData(let description):
            return "Invalid data: \(description)"
        }
    }
}

class ClipboardManager: NSObject {
    static let shared = ClipboardManager()

    static let retentionDefaultsKey = "ClipboardHistoryRetention"
    static let pausedDefaultsKey = "ClipboardHistoryPaused"
    static let urlPreviewsDefaultsKey = "ClipboardURLPreviewsEnabled"
    static let explicitRetentionChoiceDefaultsKey = "ClipboardHistoryHasExplicitRetentionChoice"
    static let migratedHistoryProtectionDefaultsKey = "ClipboardHistoryProtectMigratedItems"
    
    private let pasteboard: NSPasteboard
    private var history: [ClipboardHistoryItem] = []
    /// Last pasteboard change count we have seen. Confined to the main thread,
    /// since `NSPasteboard` is only safe to touch from the main thread.
    private var lastObservedChangeCount: Int = 0
    private var monitoringTimer: DispatchSourceTimer?
    private let store: ClipboardHistoryStore
    private let userDefaults: UserDefaults
    private let notificationCenter: NotificationCenter

    // History, preview tasks and the current preview cache belong to this serial queue.
    private let processingQueue = DispatchQueue(label: "com.windowsnap.clipboard", qos: .userInitiated)
    private let makeMetadataService: () -> any URLMetadataProviding
    private var metadataService: (any URLMetadataProviding)?
    private var previewTasks: [UUID: Task<Void, Never>] = [:]

    // Debouncing for persistence
    private var pendingSaveWorkItem: DispatchWorkItem?
    private let saveDebounceInterval: TimeInterval = 2.0 // Wait 2 seconds before saving
    
    // Configuration
    private let maxHistoryItems = 50
    private let monitoringInterval: TimeInterval = 0.5

    // Size limits (in bytes)
    private let maxTextSize = 1_000_000 // 1MB for text
    private let maxImageSize = 5_000_000 // 5MB for images (after compression)
    private let maxImageDimension: CGFloat = 1920 // Max width/height for images

    override convenience init() {
        self.init(store: ClipboardHistoryStore(), userDefaults: .standard, notificationCenter: .default)
    }

    init(
        store: ClipboardHistoryStore,
        userDefaults: UserDefaults,
        notificationCenter: NotificationCenter = .default,
        pasteboard: NSPasteboard = .general,
        makeMetadataService: @escaping () -> any URLMetadataProviding = { URLMetadataService() }
    ) {
        self.pasteboard = pasteboard
        self.makeMetadataService = makeMetadataService
        self.store = store
        self.userDefaults = userDefaults
        self.notificationCenter = notificationCenter
        super.init()
        lastObservedChangeCount = pasteboard.changeCount
        loadHistoryFromDisk()
    }

    deinit {
        stopMonitoring()
        cancelURLPreviews()
        AppLog.clipboard.debug("ClipboardManager deallocated")
    }

    // MARK: - Public Interface
    
    func startMonitoring() {
        guard monitoringTimer == nil, !isMonitoringPaused else { return }

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: monitoringInterval)
        timer.setEventHandler { [weak self] in
            self?.captureClipboardIfChanged()
        }
        monitoringTimer = timer
        timer.resume()
        AppLog.clipboard.debug("Clipboard monitoring started")
    }

    func stopMonitoring() {
        monitoringTimer?.cancel()
        monitoringTimer = nil
        AppLog.clipboard.debug("Clipboard monitoring stopped")
    }
    
    /// Drains queued history mutations and finishes any pending write before termination.
    func shutdown() {
        stopMonitoring()
        processingQueue.sync {
            cancelURLPreviews()
            guard let pendingSaveWorkItem else { return }
            pendingSaveWorkItem.cancel()
            saveHistoryToDisk()
        }
    }

    func getHistory() -> [ClipboardHistoryItem] {
        processingQueue.sync {
            let retained = applyingRetentionIfAllowed(to: history)
            if retained.count != history.count {
                history = retained
                // Schedule the write instead of blocking the caller (often the main thread).
                debouncedSaveHistoryToDisk()
            }
            return Self.sortHistory(history)
        }
    }

    var retention: ClipboardHistoryRetention {
        get {
            guard let rawValue = userDefaults.string(forKey: Self.retentionDefaultsKey),
                  let value = ClipboardHistoryRetention(rawValue: rawValue) else {
                return .sevenDays
            }
            return value
        }
        set {
            userDefaults.set(newValue.rawValue, forKey: Self.retentionDefaultsKey)
            userDefaults.set(true, forKey: Self.explicitRetentionChoiceDefaultsKey)
            userDefaults.set(false, forKey: Self.migratedHistoryProtectionDefaultsKey)
            processingQueue.async { [weak self] in
                guard let self else { return }
                self.history = ClipboardHistoryPrivacyPolicy.retainedItems(
                    self.history,
                    retention: newValue
                )
                self.saveHistoryToDisk()
                self.postNotification(name: .clipboardHistoryDidChange)
            }
        }
    }

    var isMonitoringPaused: Bool {
        userDefaults.bool(forKey: Self.pausedDefaultsKey)
    }

    func pauseMonitoring() {
        userDefaults.set(true, forKey: Self.pausedDefaultsKey)
        stopMonitoring()
        postNotification(name: .clipboardPauseStateDidChange, userInfo: ["isPaused": true])
    }

    func resumeMonitoring() {
        if isMonitoringPaused {
            // Changes made during the pause must never enter history, even on the first tick.
            lastObservedChangeCount = pasteboard.changeCount
        }
        userDefaults.set(false, forKey: Self.pausedDefaultsKey)
        startMonitoring()
        postNotification(name: .clipboardPauseStateDidChange, userInfo: ["isPaused": false])
    }

    static func sortHistory(_ items: [ClipboardHistoryItem]) -> [ClipboardHistoryItem] {
        ClipboardHistoryFilterModel.sortPinnedFirst(items)
    }
    
    func clearHistory() {
        lastObservedChangeCount = pasteboard.changeCount
        processingQueue.sync {
            cancelURLPreviews()
            pendingSaveWorkItem?.cancel()
            pendingSaveWorkItem = nil
            history.removeAll()
            do {
                try store.clear()
            } catch {
                AppLog.clipboard.error("Clipboard history could not be cleared: \(error.localizedDescription, privacy: .public)")
            }
        }
        postNotification(name: .clipboardHistoryDidClear)
        postNotification(name: .clipboardHistoryDidChange)
    }
    
    func deleteItem(id: UUID) {
        processingQueue.async { [weak self] in
            guard let self = self else { return }
            self.previewTasks.removeValue(forKey: id)?.cancel()
            self.history.removeAll { $0.id == id }
            self.debouncedSaveHistoryToDisk()
            AppLog.clipboard.debug("Deleted item from clipboard history")
            self.postNotification(name: .clipboardHistoryDidChange, userInfo: ["itemID": id])
        }
    }
    
    func copyToClipboard(_ item: ClipboardHistoryItem) {
        pasteboard.clearContents()
        
        switch item.type {
        case .text, .url:
            pasteboard.setString(item.content, forType: .string)
            
        case .richText:
            if let rtfData = item.content.data(using: .utf8) {
                pasteboard.setData(rtfData, forType: .rtf)
                if let attributed = try? NSAttributedString(
                    data: rtfData,
                    options: [.documentType: NSAttributedString.DocumentType.rtf],
                    documentAttributes: nil
                ) {
                    pasteboard.setString(attributed.string, forType: .string)
                }
            }
            
        case .image:
            // For images stored as base64 or file paths
            if let imageData = Data(base64Encoded: item.content),
               let image = NSImage(data: imageData) {
                pasteboard.writeObjects([image])
            } else if let image = NSImage(contentsOfFile: item.content) {
                pasteboard.writeObjects([image])
            }
            
        case .file:
            // For file paths
            if let url = URL(string: item.content) {
                pasteboard.writeObjects([url as NSURL])
            }
        }
        
        // Record our own write synchronously so the monitor does not re-capture it.
        // copyToClipboard is always invoked from the main thread (UI driven).
        lastObservedChangeCount = pasteboard.changeCount

        AppLog.clipboard.debug("Copied \(ClipboardLogMetadata.summary(for: item), privacy: .public)")
    }
    
    // MARK: - Pin Management
    
    func pinItem(id: UUID) -> Bool {
        let didPin = processingQueue.sync {
            guard let index = history.firstIndex(where: { $0.id == id }) else {
                return false
            }
            history[index] = history[index].withPinState(true)
            debouncedSaveHistoryToDisk()
            AppLog.clipboard.debug("Pinned clipboard item")
            return true
        }
        if didPin { postNotification(name: .clipboardHistoryDidChange, userInfo: ["itemID": id]) }
        return didPin
    }
    
    func unpinItem(id: UUID) -> Bool {
        let didUnpin = processingQueue.sync {
            guard let index = history.firstIndex(where: { $0.id == id }) else {
                return false
            }
            history[index] = history[index].withPinState(false)
            debouncedSaveHistoryToDisk()
            AppLog.clipboard.debug("Unpinned clipboard item")
            return true
        }
        if didUnpin { postNotification(name: .clipboardHistoryDidChange, userInfo: ["itemID": id]) }
        return didUnpin
    }
    
    func togglePinState(id: UUID) -> Bool {
        let result: (found: Bool, state: Bool) = processingQueue.sync {
            guard let index = history.firstIndex(where: { $0.id == id }) else {
                return (false, false)
            }
            let newPinState = !history[index].isPinned
            history[index] = history[index].withPinState(newPinState)
            debouncedSaveHistoryToDisk()
            AppLog.clipboard.debug("\(newPinState ? "Pinned" : "Unpinned", privacy: .public) clipboard item")
            return (true, newPinState)
        }
        if result.found { postNotification(name: .clipboardHistoryDidChange, userInfo: ["itemID": id]) }
        return result.state
    }

    // MARK: - URL Metadata

    /// Only newly captured links qualify for previews after opt-in.
    var urlPreviewsEnabled: Bool {
        get { userDefaults.bool(forKey: Self.urlPreviewsDefaultsKey) }
        set {
            processingQueue.sync {
                userDefaults.set(newValue, forKey: Self.urlPreviewsDefaultsKey)
                guard !newValue else { return }
                cancelURLPreviews()
                if removeStoredURLPreviews() { saveHistoryToDisk() }
            }
            if !newValue {
                postNotification(name: .clipboardURLPreviewsDidDisable)
                postNotification(name: .clipboardHistoryDidChange)
            }
        }
    }

    private func cancelURLPreviews() {
        for task in previewTasks.values { task.cancel() }
        previewTasks.removeAll()
        // A new service gets fresh caches. Late completions cannot reach the new session.
        metadataService = nil
    }

    private func removeStoredURLPreviews() -> Bool {
        var changed = false
        for index in history.indices {
            let item = history[index]
            guard item.urlTitle != nil || item.faviconData != nil else { continue }
            history[index] = ClipboardHistoryItem(
                id: item.id, content: item.content, type: item.type, timestamp: item.timestamp,
                preview: item.preview, thumbnail: item.thumbnail, imageWidth: item.imageWidth,
                imageHeight: item.imageHeight, isPinned: item.isPinned,
                sourceBundleIdentifier: item.sourceBundleIdentifier, sourceAppName: item.sourceAppName
            )
            changed = true
        }
        return changed
    }
    
    // MARK: - Private Methods
    
    /// Reads the pasteboard on the main thread, builds a history item, then hands
    /// the history mutation to the serial processing queue.
    func captureClipboardIfChanged() {
        guard monitoringTimer != nil else { return }
        let currentChangeCount = pasteboard.changeCount
        guard currentChangeCount != lastObservedChangeCount else { return }
        lastObservedChangeCount = currentChangeCount

        guard !isMonitoringPaused,
              ClipboardHistoryPrivacyPolicy.shouldCapture(types: pasteboard.types ?? []) else {
            return
        }

        guard let item = buildItemFromPasteboard() else { return }
        processingQueue.async { [weak self] in
            self?.addToHistory(item)
        }
    }

    /// Extracts the highest-priority representation currently on the pasteboard.
    /// Must run on the main thread (reads `NSPasteboard` / `NSImage`).
    private func buildItemFromPasteboard() -> ClipboardHistoryItem? {
        // Capture the frontmost app now: WindowSnap runs as an accessory, so the
        // app the content was copied from is still frontmost at capture time.
        let source = currentSourceApp()

        // 1. Files / URLs first
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [NSURL],
           let url = urls.first {
            let urlString = url.absoluteString ?? ""
            return url.isFileURL
                ? ClipboardHistoryItem(content: urlString, type: .file,
                                       sourceBundleIdentifier: source.bundleID, sourceAppName: source.name)
                : ClipboardHistoryItem(content: urlString, type: .url,
                                       sourceBundleIdentifier: source.bundleID, sourceAppName: source.name)
        }

        // 2. Images
        if let images = pasteboard.readObjects(forClasses: [NSImage.self]) as? [NSImage],
           let image = images.first,
           let compressedData = compressAndResizeImage(image) {
            let base64String = compressedData.base64EncodedString()

            // base64 is ~1.37x larger than the raw bytes
            if base64String.utf8.count > maxImageSize * 2 {
                AppLog.clipboard.info("Image too large after base64 encoding, skipping")
                return nil
            }

            let thumbnail = generateThumbnail(from: image)
            let dims = pixelDimensions(of: image)
            return ClipboardHistoryItem(
                content: base64String,
                type: .image,
                thumbnail: thumbnail,
                imageWidth: dims?.width,
                imageHeight: dims?.height,
                sourceBundleIdentifier: source.bundleID,
                sourceAppName: source.name
            )
        }

        // 3. Rich text
        if let rtfData = pasteboard.data(forType: .rtf),
           let rtfString = String(data: rtfData, encoding: .utf8) {
            if rtfString.utf8.count > maxTextSize {
                AppLog.clipboard.info("Rich text content too large (\(rtfString.utf8.count) bytes), skipping")
                return nil
            }
            return ClipboardHistoryItem(content: rtfString, type: .richText,
                                        sourceBundleIdentifier: source.bundleID, sourceAppName: source.name)
        }

        // 4. Plain text (most common)
        if let string = pasteboard.string(forType: .string), !string.isEmpty {
            if string.utf8.count > maxTextSize {
                AppLog.clipboard.info("Text content too large (\(string.utf8.count) bytes), skipping")
                return nil
            }
            let type: ClipboardItemType = isValidURL(string) ? .url : .text
            return ClipboardHistoryItem(content: string, type: type,
                                        sourceBundleIdentifier: source.bundleID, sourceAppName: source.name)
        }

        return nil
    }

    /// Bundle id and localized name of the app that is currently frontmost.
    private func currentSourceApp() -> (bundleID: String?, name: String?) {
        guard let app = NSWorkspace.shared.frontmostApplication else { return (nil, nil) }
        // Never attribute a copy to WindowSnap itself.
        if app.bundleIdentifier == Bundle.main.bundleIdentifier { return (nil, nil) }
        return (app.bundleIdentifier, app.localizedName)
    }
    
    private func addToHistory(_ newItem: ClipboardHistoryItem) {
        // Don't add duplicate consecutive items
        if let lastItem = history.first, lastItem.content == newItem.content {
            return
        }

        // Don't add empty items
        if newItem.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return
        }

        // Filter sensitive data (only check text-based content)
        if newItem.type == .text || newItem.type == .url || newItem.type == .richText {
            if ClipboardHistoryPrivacyPolicy.containsSensitiveData(newItem.content) {
                return
            }
        }

        // Check if there's an existing item with the same content
        // If found, preserve its pin state
        let existingItem = history.first(where: { $0.content == newItem.content })
        let shouldPreservePinState = existingItem?.isPinned ?? false
        
        // Remove any existing identical items to avoid duplicates
        history.removeAll { $0.content == newItem.content }
        
        // Create new item with preserved pin state if it was pinned
        // Use the persistence initializer from the extension
        let itemToAdd: ClipboardHistoryItem
        if shouldPreservePinState {
            // Preserve pin state but update timestamp to now (so it appears at top of pinned items)
            itemToAdd = newItem.withPinState(true, timestamp: Date())
        } else {
            itemToAdd = newItem
        }
        
        // Add to the beginning of the history
        history.insert(itemToAdd, at: 0)
        
        // Limit history size
        history = ClipboardHistoryPrivacyPolicy.enforcingCapacity(
            history,
            maximumCount: maxHistoryItems
        )

        // Use debounced save to avoid excessive disk writes
        debouncedSaveHistoryToDisk()

        AppLog.clipboard.debug("Added \(ClipboardLogMetadata.summary(for: itemToAdd), privacy: .public) to clipboard history")
        postNotification(name: .clipboardHistoryDidChange, userInfo: ["itemID": itemToAdd.id])

        if itemToAdd.type == .url, urlPreviewsEnabled {
            enrichURLMetadata(for: itemToAdd)
        }
    }

    /// Fetches page title and favicon for a `.url` item and stores the result.
    private func enrichURLMetadata(for item: ClipboardHistoryItem) {
        guard let url = URL(string: item.content) else { return }
        let service = metadataService ?? makeMetadataService()
        metadataService = service
        let id = item.id
        previewTasks[id] = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let metadata = await service.metadata(for: url)
            guard !Task.isCancelled else { return }
            self?.applyURLMetadata(metadata, to: id, from: service)
        }
    }

    private func applyURLMetadata(
        _ metadata: URLMetadataService.Metadata?,
        to id: UUID,
        from service: any URLMetadataProviding
    ) {
        let didUpdate = processingQueue.sync {
            guard metadataService === service,
                  let task = previewTasks.removeValue(forKey: id), !task.isCancelled,
                  urlPreviewsEnabled, let metadata, metadata.title != nil || metadata.faviconBase64 != nil,
                  let index = history.firstIndex(where: { $0.id == id }) else { return false }
            history[index] = history[index].withURLMetadata(
                title: metadata.title, faviconData: metadata.faviconBase64
            )
            debouncedSaveHistoryToDisk()
            return true
        }
        if didUpdate {
            postNotification(name: .clipboardHistoryDidChange, userInfo: ["itemID": id])
        }
    }
    
    private func isValidURL(_ string: String) -> Bool {
        // Reject multi-word text and scheme-only strings like "http://".
        guard !string.contains(where: { $0.isWhitespace || $0.isNewline }),
              let url = URL(string: string),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" || scheme == "ftp",
              let host = url.host,
              !host.isEmpty else {
            return false
        }
        return true
    }

    // MARK: - Image Processing

    private func pixelDimensions(of image: NSImage) -> (width: Int, height: Int)? {
        for rep in image.representations {
            if let bitmap = rep as? NSBitmapImageRep {
                let w = bitmap.pixelsWide
                let h = bitmap.pixelsHigh
                if w > 0, h > 0 {
                    return (w, h)
                }
            }
        }
        let scale = NSScreen.main?.backingScaleFactor ?? 2.0
        let w = max(1, Int(image.size.width * scale))
        let h = max(1, Int(image.size.height * scale))
        return (w, h)
    }

    private func generateThumbnail(from image: NSImage, maxSize: CGFloat = 100) -> String? {
        let originalSize = image.size
        let ratio = min(maxSize / originalSize.width, maxSize / originalSize.height)
        let thumbnailSize = NSSize(width: originalSize.width * ratio, height: originalSize.height * ratio)

        // Create thumbnail
        let thumbnail = NSImage(size: thumbnailSize)
        thumbnail.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: thumbnailSize),
                  from: NSRect(origin: .zero, size: originalSize),
                  operation: .copy,
                  fraction: 1.0)
        thumbnail.unlockFocus()

        // Convert to JPEG with high compression for small size
        guard let tiffData = thumbnail.tiffRepresentation,
              let bitmapRep = NSBitmapImageRep(data: tiffData),
              let jpegData = bitmapRep.representation(using: .jpeg, properties: [.compressionFactor: 0.6]) else {
            return nil
        }

        return jpegData.base64EncodedString()
    }

    private func compressAndResizeImage(_ image: NSImage) -> Data? {
        // Get the image size
        let originalSize = image.size

        // Calculate new size if needed
        var newSize = originalSize
        if originalSize.width > maxImageDimension || originalSize.height > maxImageDimension {
            let ratio = min(maxImageDimension / originalSize.width, maxImageDimension / originalSize.height)
            newSize = NSSize(width: originalSize.width * ratio, height: originalSize.height * ratio)
        }

        // Create resized image if needed
        let imageToCompress: NSImage
        if newSize != originalSize {
            let resizedImage = NSImage(size: newSize)
            resizedImage.lockFocus()
            image.draw(in: NSRect(origin: .zero, size: newSize),
                      from: NSRect(origin: .zero, size: originalSize),
                      operation: .copy,
                      fraction: 1.0)
            resizedImage.unlockFocus()
            imageToCompress = resizedImage
        } else {
            imageToCompress = image
        }

        // Convert to JPEG with compression for better size control
        guard let tiffData = imageToCompress.tiffRepresentation,
              let bitmapRep = NSBitmapImageRep(data: tiffData) else {
            return nil
        }

        // Try JPEG compression first (better compression)
        if let jpegData = bitmapRep.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) {
            if jpegData.count <= maxImageSize {
                return jpegData
            }
            // Try with more compression
            if let jpegData = bitmapRep.representation(using: .jpeg, properties: [.compressionFactor: 0.5]) {
                if jpegData.count <= maxImageSize {
                    return jpegData
                }
            }
        }

        // Fall back to PNG if JPEG doesn't work
        if let pngData = bitmapRep.representation(using: .png, properties: [:]) {
            if pngData.count <= maxImageSize {
                return pngData
            }
        }

        AppLog.clipboard.info("Image too large even after compression, skipping")
        return nil
    }

    // MARK: - Persistence

    private func debouncedSaveHistoryToDisk() {
        // Cancel any pending save operation
        pendingSaveWorkItem?.cancel()

        // Create a new work item to save after the debounce interval
        let workItem = DispatchWorkItem { [weak self] in
            self?.saveHistoryToDisk()
        }

        pendingSaveWorkItem = workItem

        // Schedule the save operation
        processingQueue.asyncAfter(deadline: .now() + saveDebounceInterval, execute: workItem)
    }

    private func saveHistoryToDisk() {
        do {
            history = applyingRetentionIfAllowed(to: history)
            if retention.persistsToDisk {
                try store.save(history)
            } else {
                try store.clear()
            }
            pendingSaveWorkItem?.cancel()
            pendingSaveWorkItem = nil
        } catch {
            let clipboardError = ClipboardError.persistenceFailed(underlying: error)
            AppLog.clipboard.error("\(clipboardError.localizedDescription, privacy: .public)")
        }
    }
    
    private func loadHistoryFromDisk() {
        guard retention.persistsToDisk else {
            try? store.clear()
            return
        }

        let result = store.loadResult()
        if result.source == .legacy,
           !userDefaults.bool(forKey: Self.explicitRetentionChoiceDefaultsKey) {
            userDefaults.set(true, forKey: Self.migratedHistoryProtectionDefaultsKey)
        }
        let loaded = result.items
        history = applyingRetentionIfAllowed(to: loaded)
        let removedPreviews = !urlPreviewsEnabled && removeStoredURLPreviews()
        if removedPreviews || history.count != loaded.count {
            saveHistoryToDisk()
        }
    }

    private func applyingRetentionIfAllowed(
        to items: [ClipboardHistoryItem]
    ) -> [ClipboardHistoryItem] {
        guard !userDefaults.bool(forKey: Self.migratedHistoryProtectionDefaultsKey) else {
            return items
        }
        return ClipboardHistoryPrivacyPolicy.retainedItems(items, retention: retention)
    }

    private func postNotification(
        name: Notification.Name,
        userInfo: [AnyHashable: Any]? = nil
    ) {
        let post = { [notificationCenter] in
            notificationCenter.post(name: name, object: nil, userInfo: userInfo)
        }
        if Thread.isMainThread {
            post()
        } else {
            DispatchQueue.main.async(execute: post)
        }
    }
}

extension Notification.Name {
    static let clipboardURLPreviewsDidDisable = Notification.Name("ClipboardURLPreviewsDidDisable")
}
