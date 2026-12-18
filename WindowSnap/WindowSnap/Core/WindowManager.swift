import Foundation
import AppKit
import ApplicationServices
import Carbon

class WindowManager {
    static let shared = WindowManager()

    private static let messagingTimeout: Float = 0.25
    private let accessibilityQueue = DispatchQueue(
        label: "com.windowsnap.accessibility-enumeration",
        qos: .userInitiated
    )
    private let systemWideElement: AXUIElement

    private init() {
        let element = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(element, Self.messagingTimeout)
        systemWideElement = element
    }
    
    func getAllWindows() -> [WindowInfo] {
        enumerateWindows()
    }

    /// AX enumeration can stall in another process, so workspace operations use this
    /// serial worker and receive their result on the main queue.
    func getAllWindowsAsync(completion: @escaping ([WindowInfo]) -> Void) {
        accessibilityQueue.async { [weak self] in
            let windows = self?.enumerateWindows() ?? []
            DispatchQueue.main.async {
                completion(windows)
            }
        }
    }

    private func enumerateWindows() -> [WindowInfo] {
        guard let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        var windows: [WindowInfo] = []
        for windowDict in windowList {
            guard let windowInfo = parseWindowInfo(from: windowDict) else { continue }
            windows.append(windowInfo)
        }

        return attachAXElements(to: excludeSystemWindows(windows))
    }

    func getFocusedWindow() -> WindowInfo? {
        guard let frontmostApp = NSWorkspace.shared.frontmostApplication else { return nil }
        return getFocusedWindow(of: frontmostApp)
    }

    /// Focused window of a specific app. Used when WindowSnap is already frontmost.
    func getFocusedWindow(of application: NSRunningApplication) -> WindowInfo? {
        let appElement = makeApplicationElement(processID: application.processIdentifier)
        var focusedWindow: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindow)
        guard result == .success, let windowElement = focusedWindow else { return nil }
        guard CFGetTypeID(windowElement) == AXUIElementGetTypeID() else { return nil }
        let axElement = unsafeBitCast(windowElement, to: AXUIElement.self)
        return getWindowInfoFromAccessibility(axElement: axElement, processID: application.processIdentifier)
    }

    func screenContainingAXRect(_ axRect: CGRect) -> NSScreen? {
        getScreenContainingAXRect(axRect)
    }

    func screenIndexContainingAXRect(_ axRect: CGRect) -> Int {
        guard let screen = getScreenContainingAXRect(axRect) else { return 0 }
        return NSScreen.screens.firstIndex(of: screen) ?? 0
    }

    func appKitFrame(fromAX axRect: CGRect) -> CGRect {
        CoordinateConverter.appKitRect(
            fromAXRect: axRect,
            primaryScreenHeight: CoordinateConverter.primaryScreenHeight
        )
    }

    func currentAXFrame(of window: WindowInfo) -> CGRect? {
        guard let axElement = window.axElement else { return nil }
        return axFrame(of: axElement)
    }
    
    // NEW: Get window info directly from AX API (like Spectacle does)
    private func getWindowInfoFromAccessibility(axElement: AXUIElement, processID: pid_t) -> WindowInfo? {
        var position: CFTypeRef?
        var size: CFTypeRef?
        var title: CFTypeRef?
        
        // Get window attributes using AX API
        AXUIElementCopyAttributeValue(axElement, kAXPositionAttribute as CFString, &position)
        AXUIElementCopyAttributeValue(axElement, kAXSizeAttribute as CFString, &size)
        AXUIElementCopyAttributeValue(axElement, kAXTitleAttribute as CFString, &title)
        
        var axPoint = CGPoint.zero
        var axSize = CGSize.zero
        
        if let pos = position, CFGetTypeID(pos) == AXValueGetTypeID() {
            AXValueGetValue(unsafeBitCast(pos, to: AXValue.self), AXValueType.cgPoint, &axPoint)
        }

        if let sz = size, CFGetTypeID(sz) == AXValueGetTypeID() {
            AXValueGetValue(unsafeBitCast(sz, to: AXValue.self), AXValueType.cgSize, &axSize)
        }
        
        // This frame is already in AX coordinate system (top-left origin)
        let axFrame = CGRect(origin: axPoint, size: axSize)
        
        let windowTitle = title as? String ?? ""
        let app = NSRunningApplication(processIdentifier: processID)
        let applicationName = app?.localizedName ?? "Unknown"
        
        AppLog.windowManagement.debug("AX window position=\(String(describing: axPoint), privacy: .public), size=\(String(describing: axSize), privacy: .public), frame=\(String(describing: axFrame), privacy: .public)")
        
        return WindowInfo(
            windowID: 0, // Not needed since we use AX element directly
            processID: processID,
            applicationName: applicationName,
            windowTitle: windowTitle,
            frame: axFrame, // Store in AX coordinate system
            axElement: axElement
        )
    }
    
    func snapWindow(_ window: WindowInfo, to position: GridPosition) {
        AppLog.windowManagement.info("Snapping \(window.windowTitle, privacy: .private) from \(String(describing: window.frame), privacy: .public) to \(position.displayName, privacy: .public)")
        
        // 💾 SPECTACLE PRODUCTIVITY: Save current state for undo
        WindowActionHistory.shared.saveState(before: position.displayName, window: window)
        
        // 🔄 SPECTACLE PRODUCTIVITY: Implement cycling behavior for repeated shortcuts
        let actualPosition = WindowActionHistory.shared.getNextCyclePosition(for: position, window: window)
        
        if actualPosition != position {
            AppLog.windowManagement.debug("Cycling from \(position.displayName, privacy: .public) to \(actualPosition.displayName, privacy: .public)")
        }
        
        // Find screen containing this window (using AX coordinates)
        guard let containingScreen = getScreenContainingAXRect(window.frame) else {
            AppLog.windowManagement.error("Could not determine screen for AX frame \(String(describing: window.frame), privacy: .public)")
            return
        }
        
        AppLog.windowManagement.debug("Detected screen \(self.getScreenDisplayName(containingScreen), privacy: .private), visible frame \(String(describing: containingScreen.visibleFrame), privacy: .public)")
        
        // Convert screen visible frame to AX coordinates (like Spectacle does)
        let axScreenFrame = convertNSScreenToAXCoordinates(containingScreen.visibleFrame)
        
        // Calculate target frame directly in AX coordinate system using actual position
        guard let targetAXFrame = calculateAXFrame(
            for: actualPosition,
            in: axScreenFrame,
            currentSize: window.frame.size
        ) else {
            AppLog.windowManagement.error("Could not calculate AX target frame for \(actualPosition.displayName, privacy: .public)")
            return
        }
        
        AppLog.windowManagement.debug("Target AX frame \(String(describing: targetAXFrame), privacy: .public), final position \(actualPosition.displayName, privacy: .public)")
        
        // Move window directly (already in correct AX coordinate system)
        moveWindowToAXFrame(window, frame: targetAXFrame)
        
    }
    
    // SPECTACLE PRODUCTIVITY: Undo/Redo functionality
    func undoLastAction() -> Bool {
        guard let lastState = WindowActionHistory.shared.undo() else {
            AppLog.windowManagement.debug("No actions to undo")
            return false
        }
        
        // Restore window to its previous state
        moveWindowToAXFrame(lastState.windowInfo, frame: lastState.frame)
        AppLog.windowManagement.info("Undo restored the previous window state")
        return true
    }
    
    func redoLastAction() -> Bool {
        guard let nextState = WindowActionHistory.shared.redo() else {
            AppLog.windowManagement.debug("No actions to redo")
            return false
        }
        
        // Apply the redone state
        moveWindowToAXFrame(nextState.windowInfo, frame: nextState.frame)
        AppLog.windowManagement.info("Redo applied the next window state")
        return true
    }
    
    func canUndo() -> Bool {
        return WindowActionHistory.shared.canUndo()
    }
    
    func canRedo() -> Bool {
        return WindowActionHistory.shared.canRedo()
    }
    
    // SPECTACLE PRODUCTIVITY: Display switching functionality
    func moveToNextDisplay(_ window: WindowInfo) -> Bool {
        let screens = NSScreen.screens
        guard screens.count > 1 else {
            AppLog.windowManagement.notice("Cannot switch displays because only one is available")
            return false
        }
        
        guard let currentScreen = getScreenContainingAXRect(window.frame) else {
            AppLog.windowManagement.error("Could not determine current screen")
            return false
        }
        
        guard let currentIndex = screens.firstIndex(of: currentScreen) else {
            AppLog.windowManagement.error("Could not find current screen index")
            return false
        }
        
        let nextIndex = (currentIndex + 1) % screens.count
        let nextScreen = screens[nextIndex]
        
        AppLog.windowManagement.info("Moving from display \(currentIndex + 1) to \(nextIndex + 1)")
        
        return moveWindowToDisplay(window, targetScreen: nextScreen, sourceScreen: currentScreen)
    }
    
    func moveToPreviousDisplay(_ window: WindowInfo) -> Bool {
        let screens = NSScreen.screens
        guard screens.count > 1 else {
            AppLog.windowManagement.notice("Cannot switch displays because only one is available")
            return false
        }
        
        guard let currentScreen = getScreenContainingAXRect(window.frame) else {
            AppLog.windowManagement.error("Could not determine current screen")
            return false
        }
        
        guard let currentIndex = screens.firstIndex(of: currentScreen) else {
            AppLog.windowManagement.error("Could not find current screen index")
            return false
        }
        
        let prevIndex = currentIndex == 0 ? screens.count - 1 : currentIndex - 1
        let prevScreen = screens[prevIndex]
        
        AppLog.windowManagement.info("Moving from display \(currentIndex + 1) to \(prevIndex + 1)")
        
        return moveWindowToDisplay(window, targetScreen: prevScreen, sourceScreen: currentScreen)
    }
    
    private func moveWindowToDisplay(_ window: WindowInfo, targetScreen: NSScreen, sourceScreen: NSScreen) -> Bool {
        // Save state for undo
        WindowActionHistory.shared.saveState(before: "Move to \(getScreenDisplayName(targetScreen))", window: window)
        
        // Calculate relative position on source screen
        let sourceAXFrame = convertNSScreenToAXCoordinates(sourceScreen.visibleFrame)
        let relativeX = (window.frame.minX - sourceAXFrame.minX) / sourceAXFrame.width
        let relativeY = (window.frame.minY - sourceAXFrame.minY) / sourceAXFrame.height
        let relativeWidth = window.frame.width / sourceAXFrame.width
        let relativeHeight = window.frame.height / sourceAXFrame.height
        
        AppLog.windowManagement.debug("Relative position x=\(relativeX), y=\(relativeY), width=\(relativeWidth), height=\(relativeHeight)")
        
        // Calculate new position on target screen maintaining relative position
        let targetAXFrame = convertNSScreenToAXCoordinates(targetScreen.visibleFrame)
        let newFrame = CGRect(
            x: targetAXFrame.minX + (relativeX * targetAXFrame.width),
            y: targetAXFrame.minY + (relativeY * targetAXFrame.height),
            width: min(relativeWidth * targetAXFrame.width, targetAXFrame.width),
            height: min(relativeHeight * targetAXFrame.height, targetAXFrame.height)
        )
        
        AppLog.windowManagement.debug("Display-switch frame \(String(describing: newFrame), privacy: .public)")
        
        // Move window to target screen
        moveWindowToAXFrame(window, frame: newFrame)
        
        AppLog.windowManagement.info("Moved window to \(self.getScreenDisplayName(targetScreen), privacy: .private)")
        return true
    }
    
    // SPECTACLE PRODUCTIVITY: Incremental resizing functionality
    func makeWindowLarger(_ window: WindowInfo) -> Bool {
        guard let containingScreen = getScreenContainingAXRect(window.frame) else {
            AppLog.windowManagement.error("Could not determine screen for incremental resize")
            return false
        }
        
        // Save state for undo
        WindowActionHistory.shared.saveState(before: "Make Larger", window: window)
        
        let screenAXFrame = convertNSScreenToAXCoordinates(containingScreen.visibleFrame)
        let increment: CGFloat = 50 // pixels
        
        let currentFrame = window.frame
        let newSize = CGSize(
            width: min(currentFrame.width + increment, screenAXFrame.width),
            height: min(currentFrame.height + increment, screenAXFrame.height)
        )
        
        // Center the resized window within the screen bounds
        let newOrigin = CGPoint(
            x: max(screenAXFrame.minX, min(currentFrame.midX - newSize.width / 2, screenAXFrame.maxX - newSize.width)),
            y: max(screenAXFrame.minY, min(currentFrame.midY - newSize.height / 2, screenAXFrame.maxY - newSize.height))
        )
        
        let newFrame = CGRect(origin: newOrigin, size: newSize)
        
        AppLog.windowManagement.debug("Resize larger from \(String(describing: currentFrame.size), privacy: .public) to \(String(describing: newSize), privacy: .public)")
        moveWindowToAXFrame(window, frame: newFrame)
        return true
    }
    
    func makeWindowSmaller(_ window: WindowInfo) -> Bool {
        // Save state for undo
        WindowActionHistory.shared.saveState(before: "Make Smaller", window: window)
        
        let increment: CGFloat = 50 // pixels
        let minSize: CGFloat = 200 // minimum window size
        
        let currentFrame = window.frame
        let newSize = CGSize(
            width: max(currentFrame.width - increment, minSize),
            height: max(currentFrame.height - increment, minSize)
        )
        
        // Center the resized window
        let newOrigin = CGPoint(
            x: currentFrame.midX - newSize.width / 2,
            y: currentFrame.midY - newSize.height / 2
        )
        
        let newFrame = CGRect(origin: newOrigin, size: newSize)
        
        AppLog.windowManagement.debug("Resize smaller from \(String(describing: currentFrame.size), privacy: .public) to \(String(describing: newSize), privacy: .public)")
        moveWindowToAXFrame(window, frame: newFrame)
        return true
    }
    
    // Convert NSScreen visible frame to AX coordinate system
    private func convertNSScreenToAXCoordinates(_ nsFrame: CGRect) -> CGRect {
        CoordinateConverter.axRect(
            fromAppKitRect: nsFrame,
            primaryScreenHeight: CoordinateConverter.primaryScreenHeight
        )
    }

    // Find screen containing AX coordinate rectangle
    private func getScreenContainingAXRect(_ axRect: CGRect) -> NSScreen? {
        let nsCenter = CoordinateConverter.appKitPoint(
            fromAXPoint: CGPoint(x: axRect.midX, y: axRect.midY),
            primaryScreenHeight: CoordinateConverter.primaryScreenHeight
        )

        for screen in NSScreen.screens {
            if screen.frame.contains(nsCenter) {
                return screen
            }
        }

        return NSScreen.main
    }

    // Calculate frame in AX coordinate system
    func calculateAXFrame(
        for position: GridPosition,
        in axScreenFrame: CGRect,
        currentSize: CGSize? = nil
    ) -> CGRect? {
        switch position {
        // Halves
        case .leftHalf:
            return CGRect(x: axScreenFrame.minX, y: axScreenFrame.minY, 
                         width: axScreenFrame.width / 2, height: axScreenFrame.height)
        case .rightHalf:
            return CGRect(x: axScreenFrame.minX + axScreenFrame.width / 2, y: axScreenFrame.minY,
                         width: axScreenFrame.width / 2, height: axScreenFrame.height)
        case .topHalf:
            return CGRect(x: axScreenFrame.minX, y: axScreenFrame.minY,
                         width: axScreenFrame.width, height: axScreenFrame.height / 2)
        case .bottomHalf:
            return CGRect(x: axScreenFrame.minX, y: axScreenFrame.minY + axScreenFrame.height / 2,
                         width: axScreenFrame.width, height: axScreenFrame.height / 2)
        
        // Quarters
        case .topLeft:
            return CGRect(x: axScreenFrame.minX, y: axScreenFrame.minY,
                         width: axScreenFrame.width / 2, height: axScreenFrame.height / 2)
        case .topRight:
            return CGRect(x: axScreenFrame.minX + axScreenFrame.width / 2, y: axScreenFrame.minY,
                         width: axScreenFrame.width / 2, height: axScreenFrame.height / 2)
        case .bottomLeft:
            return CGRect(x: axScreenFrame.minX, y: axScreenFrame.minY + axScreenFrame.height / 2,
                         width: axScreenFrame.width / 2, height: axScreenFrame.height / 2)
        case .bottomRight:
            return CGRect(x: axScreenFrame.minX + axScreenFrame.width / 2, y: axScreenFrame.minY + axScreenFrame.height / 2,
                         width: axScreenFrame.width / 2, height: axScreenFrame.height / 2)
        
        // Thirds
        case .leftThird:
            return CGRect(x: axScreenFrame.minX, y: axScreenFrame.minY,
                         width: axScreenFrame.width / 3, height: axScreenFrame.height)
        case .centerThird:
            return CGRect(x: axScreenFrame.minX + axScreenFrame.width / 3, y: axScreenFrame.minY,
                         width: axScreenFrame.width / 3, height: axScreenFrame.height)
        case .rightThird:
            return CGRect(x: axScreenFrame.minX + (axScreenFrame.width * 2 / 3), y: axScreenFrame.minY,
                         width: axScreenFrame.width / 3, height: axScreenFrame.height)
        
        // Two-Thirds
        case .leftTwoThirds:
            return CGRect(x: axScreenFrame.minX, y: axScreenFrame.minY,
                         width: axScreenFrame.width * 2 / 3, height: axScreenFrame.height)
        case .rightTwoThirds:
            return CGRect(x: axScreenFrame.minX + axScreenFrame.width / 3, y: axScreenFrame.minY,
                         width: axScreenFrame.width * 2 / 3, height: axScreenFrame.height)
        
        // Special
        case .maximize:
            return axScreenFrame
        case .center:
            let fallback = CGSize(
                width: min(800, axScreenFrame.width * 0.8),
                height: min(600, axScreenFrame.height * 0.8)
            )
            let size = CGSize(
                width: min(max(currentSize?.width ?? fallback.width, 100), axScreenFrame.width),
                height: min(max(currentSize?.height ?? fallback.height, 100), axScreenFrame.height)
            )
            let centerOrigin = CGPoint(
                x: axScreenFrame.minX + (axScreenFrame.width - size.width) / 2,
                y: axScreenFrame.minY + (axScreenFrame.height - size.height) / 2
            )
            return CGRect(origin: centerOrigin, size: size)
        }
    }
    
    // Move window to AX frame (like Spectacle does)
    private func moveWindowToAXFrame(_ window: WindowInfo, frame: CGRect) {
        guard let axElement = window.axElement else {
            AppLog.accessibility.error("No AX element for window")
            return
        }

        let succeeded = setFrame(frame, of: axElement, processID: window.processID)
        if succeeded {
            AppLog.windowManagement.debug("Moved window to AX frame \(String(describing: frame), privacy: .public)")
        } else {
            AppLog.accessibility.error("Failed to set AX window frame")
        }
    }
    
    func moveWindow(_ window: WindowInfo, to position: CGPoint) {
        guard let axElement = window.axElement else {
            AppLog.accessibility.error("No AX element for \(window.windowTitle, privacy: .private)")
            return
        }
        
        // Find which screen the window should be on based on the target position
        guard let targetScreen = ScreenUtils.getScreenContaining(point: position) else {
            AppLog.windowManagement.error("Could not determine target screen for \(String(describing: position), privacy: .public)")
            return
        }
        
        AppLog.windowManagement.debug("Moving to AppKit position \(String(describing: position), privacy: .public) on frame \(String(describing: targetScreen.frame), privacy: .public)")
        
        // CRITICAL FIX: Convert from NSScreen coordinates to Accessibility API coordinates
        let accessibilityPosition = CoordinateConverter.convertToAccessibilityCoordinates(position, on: targetScreen)
        
        AppLog.windowManagement.debug("Converted to AX position \(String(describing: accessibilityPosition), privacy: .public)")
        
        var mutablePosition = accessibilityPosition
        guard let positionValue = AXValueCreate(AXValueType.cgPoint, &mutablePosition) else {
            AppLog.accessibility.error("Failed to create AX position value for \(window.windowTitle, privacy: .private)")
            return
        }
        let result = AXUIElementSetAttributeValue(axElement, kAXPositionAttribute as CFString, positionValue)
        
        if result != .success {
            AppLog.accessibility.error("Failed to move \(window.windowTitle, privacy: .private) to \(String(describing: accessibilityPosition), privacy: .public), AX result \(result.rawValue)")
        } else {
            AppLog.windowManagement.debug("Set AX position to \(String(describing: accessibilityPosition), privacy: .public)")
            
            // Verify the actual position after moving
            var newPosition: CFTypeRef?
            AXUIElementCopyAttributeValue(axElement, kAXPositionAttribute as CFString, &newPosition)
            if let pos = newPosition, CFGetTypeID(pos) == AXValueGetTypeID() {
                var actualPoint = CGPoint.zero
                AXValueGetValue(unsafeBitCast(pos, to: AXValue.self), AXValueType.cgPoint, &actualPoint)
                
                // Convert back to NSScreen coordinates for comparison
                let actualNSScreenPosition = CoordinateConverter.convertFromAccessibilityCoordinates(actualPoint, on: targetScreen)
                AppLog.windowManagement.debug("Actual AX position \(String(describing: actualPoint), privacy: .public), AppKit position \(String(describing: actualNSScreenPosition), privacy: .public)")
                
                if abs(actualNSScreenPosition.x - position.x) > 10 || abs(actualNSScreenPosition.y - position.y) > 10 {
                    AppLog.windowManagement.warning("Position mismatch: requested \(String(describing: position), privacy: .public), actual \(String(describing: actualNSScreenPosition), privacy: .public)")
                }
            }
        }
    }
    
    func resizeWindow(_ window: WindowInfo, to size: CGSize) {
        guard let axElement = window.axElement else {
            AppLog.accessibility.error("No AX element for \(window.windowTitle, privacy: .private)")
            return
        }
        
        let result: AXError = withEnhancedUserInterfaceDisabled(processID: window.processID) {
            var mutableSize = size
            guard let sizeValue = AXValueCreate(.cgSize, &mutableSize) else { return .failure }
            return AXUIElementSetAttributeValue(axElement, kAXSizeAttribute as CFString, sizeValue)
        }
        
        if result != .success {
            AppLog.accessibility.error("Failed to resize \(window.windowTitle, privacy: .private) to \(String(describing: size), privacy: .public)")
        } else {
            AppLog.windowManagement.debug("Resized \(window.windowTitle, privacy: .private) to \(String(describing: size), privacy: .public)")
        }
    }

    private func makeApplicationElement(processID: pid_t) -> AXUIElement {
        let element = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(element, Self.messagingTimeout)
        return element
    }

    private func withEnhancedUserInterfaceDisabled<T>(
        processID: pid_t,
        operation: () -> T
    ) -> T {
        let enhancedUserInterfaceAttribute = "AXEnhancedUserInterface" as CFString
        let appElement = makeApplicationElement(processID: processID)
        var rawValue: CFTypeRef?
        let readResult = AXUIElementCopyAttributeValue(
            appElement,
            enhancedUserInterfaceAttribute,
            &rawValue
        )
        let wasEnhanced = readResult == .success
            && rawValue.map { CFGetTypeID($0) == CFBooleanGetTypeID() && CFBooleanGetValue(unsafeBitCast($0, to: CFBoolean.self)) } == true

        if wasEnhanced {
            AXUIElementSetAttributeValue(
                appElement,
                enhancedUserInterfaceAttribute,
                kCFBooleanFalse
            )
        }
        defer {
            if wasEnhanced {
                AXUIElementSetAttributeValue(
                    appElement,
                    enhancedUserInterfaceAttribute,
                    kCFBooleanTrue
                )
            }
        }
        return operation()
    }

    /// Some applications constrain position based on their current size. Rectangle's
    /// size-position-size sequence avoids those intermediate constraints.
    private func setFrame(_ frame: CGRect, of element: AXUIElement, processID: pid_t) -> Bool {
        withEnhancedUserInterfaceDisabled(processID: processID) {
            var size = frame.size
            var position = frame.origin
            guard let sizeValue = AXValueCreate(.cgSize, &size),
                  let positionValue = AXValueCreate(.cgPoint, &position) else {
                return false
            }
            let firstSize = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeValue)
            let positionResult = AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, positionValue)
            let finalSize = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeValue)
            return firstSize == .success && positionResult == .success && finalSize == .success
        }
    }
    
    func getScreenBounds() -> [CGRect] {
        return NSScreen.screens.map { $0.frame }
    }
    
    private func attachAXElements(to windows: [WindowInfo]) -> [WindowInfo] {
        let grouped = Dictionary(grouping: windows, by: \.processID)
        var attached: [WindowInfo] = []

        for (processID, pidWindows) in grouped {
            let appElement = makeApplicationElement(processID: processID)
            var windowsRef: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(
                appElement,
                kAXWindowsAttribute as CFString,
                &windowsRef
            )

            guard status == .success, let axWindows = windowsRef as? [AXUIElement] else {
                attached.append(contentsOf: pidWindows)
                continue
            }

            var remaining = axWindows
            for window in pidWindows {
                if let match = takeMatchingAXWindow(
                    title: window.windowTitle,
                    cgFrame: window.frame,
                    from: &remaining
                ), let axFrame = axFrame(of: match) {
                    attached.append(WindowInfo(
                        windowID: window.windowID,
                        processID: window.processID,
                        applicationName: window.applicationName,
                        windowTitle: window.windowTitle,
                        frame: axFrame,
                        isMinimized: window.isMinimized,
                        isOnScreen: window.isOnScreen,
                        axElement: match
                    ))
                } else {
                    attached.append(window)
                }
            }
        }

        return attached
    }

    private func takeMatchingAXWindow(
        title: String,
        cgFrame: CGRect,
        from remaining: inout [AXUIElement]
    ) -> AXUIElement? {
        if !title.isEmpty {
            for (index, element) in remaining.enumerated() {
                if axTitle(of: element) == title {
                    return remaining.remove(at: index)
                }
            }
        }

        for (index, element) in remaining.enumerated() {
            guard let frame = axFrame(of: element) else { continue }
            let closeX = abs(frame.midX - cgFrame.midX) < 24
            let closeY = abs(frame.midY - cgFrame.midY) < 24
            let closeSize = abs(frame.width - cgFrame.width) < 24 && abs(frame.height - cgFrame.height) < 24
            if closeX && closeY && closeSize {
                return remaining.remove(at: index)
            }
        }

        return nil
    }

    private func axTitle(of element: AXUIElement) -> String {
        var title: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &title)
        return title as? String ?? ""
    }

    private func axFrame(of element: AXUIElement) -> CGRect? {
        var position: CFTypeRef?
        var size: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position)
        AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size)

        var axPoint = CGPoint.zero
        var axSize = CGSize.zero
        var hasPosition = false
        var hasSize = false

        if let pos = position, CFGetTypeID(pos) == AXValueGetTypeID() {
            hasPosition = AXValueGetValue(unsafeBitCast(pos, to: AXValue.self), .cgPoint, &axPoint)
        }
        if let sz = size, CFGetTypeID(sz) == AXValueGetTypeID() {
            hasSize = AXValueGetValue(unsafeBitCast(sz, to: AXValue.self), .cgSize, &axSize)
        }

        guard hasPosition, hasSize else { return nil }
        return CGRect(origin: axPoint, size: axSize)
    }

    private func parseWindowInfo(from dict: [String: Any]) -> WindowInfo? {
        guard let windowID = dict[kCGWindowNumber as String] as? CGWindowID,
              let processID = dict[kCGWindowOwnerPID as String] as? pid_t,
              let boundsDict = dict[kCGWindowBounds as String] as? [String: CGFloat],
              let x = boundsDict["X"],
              let y = boundsDict["Y"],
              let width = boundsDict["Width"],
              let height = boundsDict["Height"] else {
            return nil
        }
        
        let applicationName = dict[kCGWindowOwnerName as String] as? String ?? "Unknown"
        let windowTitle = dict[kCGWindowName as String] as? String ?? ""
        let frame = CGRect(x: x, y: y, width: width, height: height)
        let isOnScreen = dict[kCGWindowIsOnscreen as String] as? Bool ?? true
        
        return WindowInfo(
            windowID: windowID,
            processID: processID,
            applicationName: applicationName,
            windowTitle: windowTitle,
            frame: frame,
            isOnScreen: isOnScreen
        )
    }
    
    private func getWindowInfo(from axElement: AXUIElement, processID: pid_t, axElement axRef: AXUIElement? = nil) -> WindowInfo? {
        var position: CFTypeRef?
        var size: CFTypeRef?
        var title: CFTypeRef?
        
        AXUIElementCopyAttributeValue(axElement, kAXPositionAttribute as CFString, &position)
        AXUIElementCopyAttributeValue(axElement, kAXSizeAttribute as CFString, &size)
        AXUIElementCopyAttributeValue(axElement, kAXTitleAttribute as CFString, &title)
        
        var point = CGPoint.zero
        var cgSize = CGSize.zero
        
        if let pos = position, CFGetTypeID(pos) == AXValueGetTypeID() {
            AXValueGetValue(unsafeBitCast(pos, to: AXValue.self), AXValueType.cgPoint, &point)
        }

        if let sz = size, CFGetTypeID(sz) == AXValueGetTypeID() {
            AXValueGetValue(unsafeBitCast(sz, to: AXValue.self), AXValueType.cgSize, &cgSize)
        }
        
        let windowTitle = title as? String ?? ""
        let frame = CGRect(origin: point, size: cgSize)
        
        let app = NSRunningApplication(processIdentifier: processID)
        let applicationName = app?.localizedName ?? "Unknown"
        
        // WindowID is not needed for AX-based windows since we use direct element reference
        let windowID: CGWindowID = 0
        
        return WindowInfo(
            windowID: windowID,
            processID: processID,
            applicationName: applicationName,
            windowTitle: windowTitle,
            frame: frame,
            axElement: axRef ?? axElement
        )
    }
    
    private func excludeSystemWindows(_ windows: [WindowInfo]) -> [WindowInfo] {
        let systemApps = ["Dock", "SystemUIServer", "Window Server", "Spotlight"]
        
        return windows.filter { window in
            !systemApps.contains(window.applicationName) &&
            !window.windowTitle.isEmpty &&
            window.frame.width > 100 &&
            window.frame.height > 100
        }
    }
    
    private func getScreenDisplayName(_ screen: NSScreen) -> String {
        let screenIndex = ScreenUtils.getScreenIndex(for: screen) ?? -1
        let isPrimary = screen == NSScreen.main
        let displayName = screen.localizedName
        
        if isPrimary {
            return "Primary (\(displayName))"
        } else {
            return "Display \(screenIndex + 1) (\(displayName))"
        }
    }
    
    // MARK: - Custom Position Support
    
    /// Move and resize a window to a specific frame (for custom positions)
    @discardableResult
    func moveAndResizeWindow(_ window: WindowInfo, to targetFrame: CGRect) -> Bool {
        guard let axElement = window.axElement else {
            AppLog.accessibility.error("No AX element for \(window.windowTitle, privacy: .private)")
            return false
        }
        
        AppLog.windowManagement.info("Moving \(window.windowTitle, privacy: .private) to custom frame \(String(describing: targetFrame), privacy: .public)")
        
        // Find which screen the target frame should be on
        guard getScreenContainingFrame(targetFrame) != nil else {
            AppLog.windowManagement.error("Could not determine target screen for frame \(String(describing: targetFrame), privacy: .public)")
            return false
        }
        
        // Convert target frame to AX coordinates
        let axTargetFrame = convertNSScreenFrameToAXFrame(targetFrame)
        
        AppLog.windowManagement.debug("AX target frame \(String(describing: axTargetFrame), privacy: .public)")
        
        if setFrame(axTargetFrame, of: axElement, processID: window.processID) {
            AppLog.windowManagement.info("Applied custom window position")
            return true
        } else {
            AppLog.accessibility.error("Failed to apply custom window position")
            return false
        }
    }
    
    /// Get the screen that contains or should contain the given frame
    private func getScreenContainingFrame(_ frame: CGRect) -> NSScreen? {
        let frameCenter = CGPoint(x: frame.midX, y: frame.midY)
        
        // First try to find a screen that contains the center point
        for screen in NSScreen.screens {
            if screen.frame.contains(frameCenter) {
                return screen
            }
        }
        
        // If no screen contains the center, find the closest screen
        var closestScreen: NSScreen?
        var smallestDistance: CGFloat = CGFloat.greatestFiniteMagnitude
        
        for screen in NSScreen.screens {
            let screenCenter = CGPoint(x: screen.frame.midX, y: screen.frame.midY)
            let distance = sqrt(pow(frameCenter.x - screenCenter.x, 2) + pow(frameCenter.y - screenCenter.y, 2))
            
            if distance < smallestDistance {
                smallestDistance = distance
                closestScreen = screen
            }
        }
        
        return closestScreen ?? NSScreen.main
    }
    
    /// Convert NSScreen frame coordinates to AX frame coordinates
    private func convertNSScreenFrameToAXFrame(_ frame: CGRect) -> CGRect {
        WorkspaceCoordinateMath.axFrame(
            fromAppKit: frame,
            primaryScreenHeight: CoordinateConverter.primaryScreenHeight
        )
    }

    // MARK: - Wake/Sleep Handling
    func resetAfterWake() {
        AppLog.windowManagement.info("Resetting after wake")
        // Nothing specific to reset in current implementation
        // This method is here for future enhancements
    }
    
    func isHealthy() -> Bool {
        // Test if we can get the focused window - this tests accessibility
        return getFocusedWindow() != nil || NSWorkspace.shared.frontmostApplication != nil
    }
    
    func testAccessibility() -> Bool {
        guard AccessibilityPermissions.hasPermissions() else { return false }

        // A frontmost app can legitimately have no focused window (menu-bar apps,
        // the desktop, and transient panels). Test the system-wide AX connection
        // instead so normal UI states do not trigger a full shortcut re-registration.
        var focusedApplication: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(
            systemWideElement,
            kAXFocusedApplicationAttribute as CFString,
            &focusedApplication
        )
        return result == .success && focusedApplication != nil
    }
}
