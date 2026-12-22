import Foundation

/// Represents the saved position and state of a specific window
package struct WindowLayout: Codable, Equatable {
    package let windowTitle: String
    /// Version 2 stores this frame normalized to the display's visible frame.
    package let frame: CGRect
    package let screenIndex: Int
    package let displayUUID: String?
    package let displayID: UInt32?
    package let isMinimized: Bool
    package let isMaximized: Bool

    package init(
        windowTitle: String,
        frame: CGRect,
        screenIndex: Int,
        displayUUID: String? = nil,
        displayID: UInt32? = nil,
        isMinimized: Bool = false,
        isMaximized: Bool = false
    ) {
        self.windowTitle = windowTitle
        self.frame = frame
        self.screenIndex = screenIndex
        self.displayUUID = displayUUID
        self.displayID = displayID
        self.isMinimized = isMinimized
        self.isMaximized = isMaximized
    }

    private enum CodingKeys: String, CodingKey {
        case windowTitle, frame, screenIndex, displayUUID, displayID, screenID
        case isMinimized, isMaximized
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        windowTitle = try container.decode(String.self, forKey: .windowTitle)
        frame = try container.decode(CGRect.self, forKey: .frame)
        screenIndex = try container.decodeIfPresent(Int.self, forKey: .screenIndex) ?? 0
        displayUUID = try container.decodeIfPresent(String.self, forKey: .displayUUID)
        displayID = try container.decodeIfPresent(UInt32.self, forKey: .displayID)
            ?? container.decodeIfPresent(UInt32.self, forKey: .screenID)
        isMinimized = try container.decodeIfPresent(Bool.self, forKey: .isMinimized) ?? false
        isMaximized = try container.decodeIfPresent(Bool.self, forKey: .isMaximized) ?? false
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(windowTitle, forKey: .windowTitle)
        try container.encode(frame, forKey: .frame)
        try container.encode(screenIndex, forKey: .screenIndex)
        try container.encodeIfPresent(displayUUID, forKey: .displayUUID)
        try container.encodeIfPresent(displayID, forKey: .displayID)
        try container.encode(isMinimized, forKey: .isMinimized)
        try container.encode(isMaximized, forKey: .isMaximized)
    }

    /// Get display description for UI
    package var displayDescription: String {
        return "\(windowTitle) - Manual Position"
    }
}

/// Represents the layout configuration for a specific application
package struct AppLayout: Codable, Equatable {
    package let bundleIdentifier: String
    package let applicationName: String
    package let windowLayouts: [WindowLayout]
    package let isRunning: Bool

    package init(bundleIdentifier: String, applicationName: String, windowLayouts: [WindowLayout], isRunning: Bool = true) {
        self.bundleIdentifier = bundleIdentifier
        self.applicationName = applicationName
        self.windowLayouts = windowLayouts
        self.isRunning = isRunning
    }

    /// Get display name for UI
    package var displayName: String {
        return "\(applicationName) (\(windowLayouts.count) windows)"
    }
}

/// Represents a saved workspace arrangement with all app positions
package struct WorkspaceArrangement: Codable, Identifiable, Equatable {
    package static let currentFormatVersion = 2

    package let id: UUID
    package let name: String
    package let appLayouts: [AppLayout]
    package let createdDate: Date
    package let lastUsed: Date?
    package let shortcut: String?
    package let description: String
    package let formatVersion: Int

    package init(name: String, appLayouts: [AppLayout], shortcut: String? = nil) {
        self.id = UUID()
        self.name = name
        self.appLayouts = appLayouts
        self.createdDate = Date()
        self.lastUsed = nil
        self.shortcut = shortcut
        self.description = "\(appLayouts.count) apps"
        self.formatVersion = Self.currentFormatVersion
    }

    /// Create a new workspace with updated properties
    private init(id: UUID, name: String, appLayouts: [AppLayout],
                 createdDate: Date, lastUsed: Date?, shortcut: String?, description: String,
                 formatVersion: Int = Self.currentFormatVersion) {
        self.id = id
        self.name = name
        self.appLayouts = appLayouts
        self.createdDate = createdDate
        self.lastUsed = lastUsed
        self.shortcut = shortcut
        self.description = description
        self.formatVersion = formatVersion
    }

    /// Update last used timestamp
    package mutating func markAsUsed() {
        self = WorkspaceArrangement(
            id: self.id,
            name: self.name,
            appLayouts: self.appLayouts,
            createdDate: self.createdDate,
            lastUsed: Date(),
            shortcut: self.shortcut,
            description: self.description,
            formatVersion: self.formatVersion
        )
    }

    /// Get display description for UI
    package var displayDescription: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        return "\(appLayouts.count) apps, created \(formatter.string(from: createdDate))"
    }

    /// Check if this arrangement has a valid shortcut
    package var hasShortcut: Bool {
        return shortcut?.isEmpty == false
    }

    package func updatingMetadata(name: String, shortcut: String?) -> WorkspaceArrangement {
        WorkspaceArrangement(
            id: id,
            name: name,
            appLayouts: appLayouts,
            createdDate: createdDate,
            lastUsed: lastUsed,
            shortcut: shortcut,
            description: description,
            formatVersion: formatVersion
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, appLayouts, createdDate, lastUsed, shortcut, description, formatVersion
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        appLayouts = try container.decode([AppLayout].self, forKey: .appLayouts)
        createdDate = try container.decode(Date.self, forKey: .createdDate)
        lastUsed = try container.decodeIfPresent(Date.self, forKey: .lastUsed)
        shortcut = try container.decodeIfPresent(String.self, forKey: .shortcut)
        description = try container.decodeIfPresent(String.self, forKey: .description)
            ?? "\(appLayouts.count) apps"
        formatVersion = try container.decodeIfPresent(Int.self, forKey: .formatVersion) ?? 1
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(appLayouts, forKey: .appLayouts)
        try container.encode(createdDate, forKey: .createdDate)
        try container.encodeIfPresent(lastUsed, forKey: .lastUsed)
        try container.encodeIfPresent(shortcut, forKey: .shortcut)
        try container.encode(description, forKey: .description)
        try container.encode(formatVersion, forKey: .formatVersion)
    }

    package func migrated(to screens: [WorkspaceScreenGeometry]) -> WorkspaceArrangement {
        guard formatVersion < Self.currentFormatVersion else { return self }
        var hasUnmatchedWindow = false
        let migratedApps = appLayouts.map { app in
            let windows = app.windowLayouts.map { window -> WindowLayout in
                guard let migrated = WorkspaceCoordinateMath.migrateLegacyFrame(
                    window.frame,
                    displayUUID: window.displayUUID,
                    legacyDisplayID: window.displayID,
                    legacyIndex: window.screenIndex,
                    screens: screens
                ) else {
                    hasUnmatchedWindow = true
                    return window
                }
                return WindowLayout(
                    windowTitle: window.windowTitle,
                    frame: migrated.frame,
                    screenIndex: migrated.screen.index,
                    displayUUID: migrated.screen.displayUUID,
                    displayID: migrated.screen.displayID,
                    isMinimized: window.isMinimized,
                    isMaximized: window.isMaximized
                )
            }
            return AppLayout(
                bundleIdentifier: app.bundleIdentifier,
                applicationName: app.applicationName,
                windowLayouts: windows,
                isRunning: app.isRunning
            )
        }
        guard !hasUnmatchedWindow else { return self }
        return WorkspaceArrangement(
            id: id,
            name: name,
            appLayouts: migratedApps,
            createdDate: createdDate,
            lastUsed: lastUsed,
            shortcut: shortcut,
            description: description
        )
    }

    /// Get all unique app bundle identifiers in this workspace
    package var appBundleIdentifiers: [String] {
        return Array(Set(appLayouts.map { $0.bundleIdentifier }))
    }
}
