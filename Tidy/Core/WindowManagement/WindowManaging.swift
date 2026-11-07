import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Live display snapshot with usable screen bounds in Accessibility (top-left origin) coordinates.
struct ConnectedDisplay: Equatable, Hashable, Identifiable, Sendable {
    var reference: DisplayReference
    /// Usable frame (excluding menu bar and Dock) in Accessibility global coordinates (origin at primary screen top-left).
    var usableFrame: CGRect
    /// Full display frame in Accessibility global coordinates.
    var fullFrame: CGRect
    /// Full display frame in AppKit bottom-left coordinates (used when positioning `NSPanel` shields).
    var appKitFrame: CGRect

    var id: String {
        reference.displayUUID ?? "\(reference.localizedName)-\(reference.pixelWidth)x\(reference.pixelHeight)"
    }
}

/// Snapshot of an eligible application window discovered on demand.
struct DiscoveredWindow: Equatable, Hashable, Identifiable, Sendable {
    var id: String
    var processIdentifier: pid_t
    var bundleIdentifier: String
    var appDisplayName: String
    /// Only used for user-visible disambiguation when an app has multiple candidate windows.
    var disambiguationLabel: String
    /// Frame in Accessibility global coordinates (top-left origin).
    var frame: CGRect
    var isFrontmostApp: Bool
}

/// Typed per-window outcomes (BUILD_PLAN architecture guidance).
enum WindowMoveOutcome: Equatable, Sendable {
    case moved(windowID: String, appName: String, targetFrame: CGRect)
    case permissionMissing
    case noEligibleFocusedWindow
    case appNotRunning(bundleIdentifier: String, appName: String)
    case noEligibleWindow(bundleIdentifier: String, appName: String)
    case ambiguousMatch(bundleIdentifier: String, appName: String, candidates: [DiscoveredWindow])
    case displayUnavailable(DisplayReference)
    case positionRejected(appName: String)
    case sizeRejected(appName: String)

    var isSuccess: Bool {
        if case .moved = self { return true }
        return false
    }

    var summaryText: String {
        switch self {
        case .moved(_, let appName, let rect):
            return "Moved \(appName) to (\(Int(rect.origin.x)), \(Int(rect.origin.y))) \(Int(rect.width))×\(Int(rect.height))"
        case .permissionMissing:
            return "Accessibility permission is required to move or resize windows."
        case .noEligibleFocusedWindow:
            return "No eligible focused window found to place."
        case .appNotRunning(_, let appName):
            return "\(appName) is not running."
        case .noEligibleWindow(_, let appName):
            return "\(appName) has no standard window open."
        case .ambiguousMatch(_, let appName, let candidates):
            return "\(appName) has \(candidates.count) open windows — choose one in preflight."
        case .displayUnavailable(let display):
            return "Display '\(display.localizedName)' is not connected."
        case .positionRejected(let appName):
            return "\(appName) refused the requested window position."
        case .sizeRejected(let appName):
            return "\(appName) refused the requested window size."
        }
    }
}

/// Central coordinate conversion and display resolution helpers.
enum DisplayGeometry {
    /// Converts a normalized zone rectangle (`0...1`) into a concrete screen rectangle inside `usableFrame`.
    static func screenRect(for normalized: NormalizedRect, in usableFrame: CGRect) -> CGRect {
        CGRect(
            x: round(usableFrame.minX + CGFloat(normalized.x) * usableFrame.width),
            y: round(usableFrame.minY + CGFloat(normalized.y) * usableFrame.height),
            width: round(CGFloat(normalized.width) * usableFrame.width),
            height: round(CGFloat(normalized.height) * usableFrame.height)
        )
    }

    /// Converts a standard `QuickPlacement` into a normalized rectangle (`0...1`).
    /// Centered uses ~60% of usable width and height, centered in the usable area (PRD FR-01).
    static func normalizedRect(for placement: QuickPlacement) -> NormalizedRect {
        switch placement {
        case .leftHalf:
            return NormalizedRect(x: 0, y: 0, width: 0.5, height: 1.0)
        case .rightHalf:
            return NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 1.0)
        case .topHalf:
            return NormalizedRect(x: 0, y: 0, width: 1.0, height: 0.5)
        case .bottomHalf:
            return NormalizedRect(x: 0, y: 0.5, width: 1.0, height: 0.5)
        case .topLeft:
            return NormalizedRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case .topRight:
            return NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case .bottomLeft:
            return NormalizedRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .bottomRight:
            return NormalizedRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        case .centered:
            return NormalizedRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6)
        }
    }

    /// Resolves a layout's target display for `profile` following PRD §8:
    /// 1) stable UUID when available,
    /// 2) else localizedName + resolution + scale,
    /// 3) else remembered fallback for that setup profile if connected.
    static func resolveDisplay(
        for layout: SavedLayout,
        profile: SetupProfile,
        connected: [ConnectedDisplay]
    ) -> ConnectedDisplay? {
        let desired = layout.resolvedTargetDisplay(for: profile)
        if let direct = matchDisplay(desired, in: connected) {
            return direct
        }
        if let fallback = layout.resolvedRememberedFallback(for: profile),
           let matchedFallback = matchDisplay(fallback, in: connected) {
            return matchedFallback
        }
        return nil
    }

    static func matchDisplay(_ reference: DisplayReference, in connected: [ConnectedDisplay]) -> ConnectedDisplay? {
        if let uuid = reference.displayUUID, !uuid.isEmpty,
           let byUUID = connected.first(where: { $0.reference.displayUUID == uuid }) {
            return byUUID
        }
        return connected.first { candidate in
            candidate.reference.localizedName.caseInsensitiveCompare(reference.localizedName) == .orderedSame &&
            candidate.reference.pixelWidth == reference.pixelWidth &&
            candidate.reference.pixelHeight == reference.pixelHeight &&
            abs(candidate.reference.scaleFactor - reference.scaleFactor) < 0.05
        }
    }

    /// Picks the connected display that contains the largest portion of `windowFrame`, or falls back to the first display.
    static func display(containing windowFrame: CGRect, in connected: [ConnectedDisplay]) -> ConnectedDisplay? {
        guard !connected.isEmpty else { return nil }
        let best = connected.max { a, b in
            let areaA = a.fullFrame.intersection(windowFrame).width * a.fullFrame.intersection(windowFrame).height
            let areaB = b.fullFrame.intersection(windowFrame).width * b.fullFrame.intersection(windowFrame).height
            return areaA < areaB
        }
        return best ?? connected.first
    }
}

/// Protocol isolating Accessibility and screen queries so view models and tests never depend on live AX calls.
@MainActor
protocol WindowManaging {
    func isAccessibilityTrusted() -> Bool
    func requestAccessibilityPermissionPrompt()
    func openAccessibilitySettings()
    func connectedDisplays() -> [ConnectedDisplay]
    func enumerateEligibleWindows() -> [DiscoveredWindow]
    func focusedEligibleWindow() -> DiscoveredWindow?
    func setWindowFrame(_ window: DiscoveredWindow, to targetFrame: CGRect) -> WindowMoveOutcome
    func bringApplicationToFront(processIdentifier: pid_t)
}

/// Live macOS Accessibility + `NSScreen` + `CGWindowList` implementation.
/// Performs discovery strictly on demand (never polls on a timer).
@MainActor
final class AccessibilityWindowAdapter: WindowManaging {
    /// Remembers the frontmost external app (not Tidy itself) so menu-bar quick placements act on the window the user was just using.
    private(set) var lastActiveExternalPID: pid_t?
    private var workspaceObserver: NSObjectProtocol?

    init() {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != Bundle.main.bundleIdentifier {
            lastActiveExternalPID = front.processIdentifier
        } else {
            lastActiveExternalPID = Self.topmostOnScreenApplicationPID()
        }

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier != Bundle.main.bundleIdentifier else {
                return
            }
            Task { @MainActor in
                self?.lastActiveExternalPID = app.processIdentifier
            }
        }
    }

    deinit {
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
        }
    }

    func isAccessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    func requestAccessibilityPermissionPrompt() {
        let promptKey = "AXTrustedCheckOptionPrompt" as CFString
        let options = [promptKey: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func connectedDisplays() -> [ConnectedDisplay] {
        let screens = NSScreen.screens
        guard let primaryHeight = screens.first?.frame.height else {
            return [
                ConnectedDisplay(
                    reference: .builtInPreview,
                    usableFrame: CGRect(x: 0, y: 25, width: 1512, height: 957),
                    fullFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                    appKitFrame: CGRect(x: 0, y: 0, width: 1512, height: 982)
                ),
            ]
        }

        return screens.map { screen in
            let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            let uuidString: String? = {
                guard number != 0,
                      let cfUUID = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else {
                    return nil
                }
                return CFUUIDCreateString(nil, cfUUID) as String?
            }()

            let scale = Double(screen.backingScaleFactor)
            let full = screen.frame
            let visible = screen.visibleFrame

            let axFull = CGRect(
                x: full.origin.x,
                y: primaryHeight - full.origin.y - full.height,
                width: full.width,
                height: full.height
            )
            let axUsable = CGRect(
                x: visible.origin.x,
                y: primaryHeight - visible.origin.y - visible.height,
                width: visible.width,
                height: visible.height
            )

            let ref = DisplayReference(
                displayUUID: uuidString,
                localizedName: screen.localizedName,
                pixelWidth: Int(round(full.width * screen.backingScaleFactor)),
                pixelHeight: Int(round(full.height * screen.backingScaleFactor)),
                scaleFactor: scale
            )

            return ConnectedDisplay(
                reference: ref,
                usableFrame: axUsable,
                fullFrame: axFull,
                appKitFrame: full
            )
        }
    }

    func enumerateEligibleWindows() -> [DiscoveredWindow] {
        guard isAccessibilityTrusted() else { return [] }

        var results: [DiscoveredWindow] = []
        let runningApps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular &&
            !$0.isHidden &&
            $0.bundleIdentifier != Bundle.main.bundleIdentifier
        }

        for app in runningApps {
            guard let bundleID = app.bundleIdentifier else { continue }
            let appName = app.localizedName ?? bundleID
            let appElement = AXUIElementCreateApplication(app.processIdentifier)

            var windowsValue: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsValue)
            var axWindows = (status == .success ? (windowsValue as? [AXUIElement]) : nil) ?? []

            // Also include focused/main window if the app didn't return it in `kAXWindowsAttribute`.
            for attr in [kAXFocusedWindowAttribute as CFString, kAXMainWindowAttribute as CFString] {
                var ref: CFTypeRef?
                if AXUIElementCopyAttributeValue(appElement, attr, &ref) == .success,
                   let ref,
                   CFGetTypeID(ref) == AXUIElementGetTypeID() {
                    let elem = ref as! AXUIElement
                    if !axWindows.contains(where: { CFEqual($0, elem) }) {
                        axWindows.insert(elem, at: 0)
                    }
                }
            }

            for (index, axWindow) in axWindows.enumerated() {
                guard let discovered = makeDiscoveredWindow(
                    from: axWindow,
                    index: index,
                    app: app,
                    bundleID: bundleID,
                    appName: appName
                ) else {
                    continue
                }
                results.append(discovered)
            }
        }
        return results
    }

    func focusedEligibleWindow() -> DiscoveredWindow? {
        guard isAccessibilityTrusted() else { return nil }

        var candidatePIDs: [pid_t] = []
        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != Bundle.main.bundleIdentifier {
            candidatePIDs.append(front.processIdentifier)
        }
        if let tracked = lastActiveExternalPID, !candidatePIDs.contains(tracked) {
            candidatePIDs.append(tracked)
        }
        if let zOrderTop = Self.topmostOnScreenApplicationPID(), !candidatePIDs.contains(zOrderTop) {
            candidatePIDs.append(zOrderTop)
        }

        for pid in candidatePIDs {
            guard let app = NSRunningApplication(processIdentifier: pid),
                  let bundleID = app.bundleIdentifier else { continue }
            let appName = app.localizedName ?? bundleID
            let appElement = AXUIElementCreateApplication(pid)

            for attr in [kAXFocusedWindowAttribute as CFString, kAXMainWindowAttribute as CFString] {
                var focusedRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(appElement, attr, &focusedRef) == .success,
                   let focusedRef,
                   CFGetTypeID(focusedRef) == AXUIElementGetTypeID() {
                    let axWindow = focusedRef as! AXUIElement
                    if let discovered = makeDiscoveredWindow(
                        from: axWindow,
                        index: 0,
                        app: app,
                        bundleID: bundleID,
                        appName: appName
                    ) {
                        return discovered
                    }
                }
            }

            var windowsValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsValue) == .success,
               let axWindows = windowsValue as? [AXUIElement] {
                for (idx, axWin) in axWindows.enumerated() {
                    if let discovered = makeDiscoveredWindow(
                        from: axWin,
                        index: idx,
                        app: app,
                        bundleID: bundleID,
                        appName: appName
                    ) {
                        return discovered
                    }
                }
            }
        }

        return enumerateEligibleWindows().first(where: \.isFrontmostApp) ?? enumerateEligibleWindows().first
    }

    func setWindowFrame(_ window: DiscoveredWindow, to targetFrame: CGRect) -> WindowMoveOutcome {
        guard isAccessibilityTrusted() else {
            return .permissionMissing
        }

        let appElement = AXUIElementCreateApplication(window.processIdentifier)

        // Enable `AXEnhancedUserInterface` briefly if needed for Electron/Chromium apps.
        var candidateElements: [AXUIElement] = []
        var windowsValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsValue) == .success,
           let axWindows = windowsValue as? [AXUIElement] {
            candidateElements.append(contentsOf: axWindows)
        }
        for attr in [kAXFocusedWindowAttribute as CFString, kAXMainWindowAttribute as CFString] {
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElement, attr, &ref) == .success,
               let ref,
               CFGetTypeID(ref) == AXUIElementGetTypeID() {
                let elem = ref as! AXUIElement
                if !candidateElements.contains(where: { CFEqual($0, elem) }) {
                    candidateElements.insert(elem, at: 0)
                }
            }
        }

        guard !candidateElements.isEmpty else {
            return .noEligibleWindow(bundleIdentifier: window.bundleIdentifier, appName: window.appDisplayName)
        }

        let matchedAXWindow: AXUIElement = candidateElements.enumerated().first { index, element in
            guard let candidate = makeDiscoveredWindow(
                from: element,
                index: index,
                processIdentifier: window.processIdentifier,
                bundleID: window.bundleIdentifier,
                appName: window.appDisplayName,
                isFrontmost: window.isFrontmostApp
            ) else {
                return false
            }
            return candidate.id == window.id
        }?.element ?? candidateElements[0]

        // Exit native full-screen if the window is currently full-screen so position/size changes take effect.
        var fullScreenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(matchedAXWindow, "AXFullScreen" as CFString, &fullScreenRef) == .success,
           let isFull = fullScreenRef as? Bool,
           isFull {
            _ = AXUIElementSetAttributeValue(matchedAXWindow, "AXFullScreen" as CFString, kCFBooleanFalse)
        }

        var origin = CGPoint(x: targetFrame.origin.x, y: targetFrame.origin.y)
        var size = CGSize(width: targetFrame.width, height: targetFrame.height)

        guard let positionValue = AXValueCreate(.cgPoint, &origin),
              let sizeValue = AXValueCreate(.cgSize, &size) else {
            return .positionRejected(appName: window.appDisplayName)
        }

        // Check whether size is settable (e.g. iOS Simulator has fixed-size device windows that can move but not arbitrarily resize).
        var isSizeSettable: DarwinBoolean = true
        _ = AXUIElementIsAttributeSettable(matchedAXWindow, kAXSizeAttribute as CFString, &isSizeSettable)

        // Setting position → size → position handles cross-display scale transitions cleanly on macOS.
        let posErr1 = AXUIElementSetAttributeValue(matchedAXWindow, kAXPositionAttribute as CFString, positionValue)
        let sizeErr = AXUIElementSetAttributeValue(matchedAXWindow, kAXSizeAttribute as CFString, sizeValue)
        let posErr2 = AXUIElementSetAttributeValue(matchedAXWindow, kAXPositionAttribute as CFString, positionValue)

        let positionMoved = (posErr1 == .success || posErr2 == .success)

        // If the window moved into the zone, treat fixed-aspect-ratio/non-resizable windows (like Simulator) as a successful placement centered/anchored in the zone.
        if !positionMoved {
            return .positionRejected(appName: window.appDisplayName)
        }
        if sizeErr != .success && isSizeSettable.boolValue {
            // Even when `isSizeSettable` reports true, some windows clamp to min/max size while still moving; check actual frame.
            var newPosRef: CFTypeRef?
            var newSizeRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(matchedAXWindow, kAXPositionAttribute as CFString, &newPosRef) == .success,
               AXUIElementCopyAttributeValue(matchedAXWindow, kAXSizeAttribute as CFString, &newSizeRef) == .success,
               let newPosRef, let newSizeRef {
                var actualPt = CGPoint.zero
                var actualSz = CGSize.zero
                AXValueGetValue(newPosRef as! AXValue, .cgPoint, &actualPt)
                AXValueGetValue(newSizeRef as! AXValue, .cgSize, &actualSz)
                return .moved(
                    windowID: window.id,
                    appName: window.appDisplayName,
                    targetFrame: CGRect(origin: actualPt, size: actualSz)
                )
            }
            return .sizeRejected(appName: window.appDisplayName)
        }

        return .moved(windowID: window.id, appName: window.appDisplayName, targetFrame: targetFrame)
    }

    func bringApplicationToFront(processIdentifier: pid_t) {
        if let app = NSRunningApplication(processIdentifier: processIdentifier) {
            app.activate(options: [.activateAllWindows])
        }
    }

    // MARK: - Private AX & CGWindow helpers

    /// Finds the topmost visible normal window's owner PID on screen (excluding Tidy itself).
    private static func topmostOnScreenApplicationPID() -> pid_t? {
        let myPID = ProcessInfo.processInfo.processIdentifier
        guard let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for entry in infoList {
            guard let layer = entry[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                  pid != myPID,
                  let app = NSRunningApplication(processIdentifier: pid),
                  app.activationPolicy == .regular else {
                continue
            }
            return pid
        }
        return nil
    }

    private func makeDiscoveredWindow(
        from axWindow: AXUIElement,
        index: Int,
        app: NSRunningApplication,
        bundleID: String,
        appName: String
    ) -> DiscoveredWindow? {
        let isFront = (app.processIdentifier == lastActiveExternalPID) || app.isActive
        return makeDiscoveredWindow(
            from: axWindow,
            index: index,
            processIdentifier: app.processIdentifier,
            bundleID: bundleID,
            appName: appName,
            isFrontmost: isFront
        )
    }

    private func makeDiscoveredWindow(
        from axWindow: AXUIElement,
        index: Int,
        processIdentifier: pid_t,
        bundleID: String,
        appName: String,
        isFrontmost: Bool
    ) -> DiscoveredWindow? {
        var minimizedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axWindow, kAXMinimizedAttribute as CFString, &minimizedRef) == .success,
           let minimized = minimizedRef as? Bool,
           minimized {
            return nil
        }

        // Accept standard windows as well as app windows that omit or customize subrole (e.g. Simulator / Electron / custom toolbars),
        // rejecting only floating palettes, system dialogs, or tiny helper popovers.
        var roleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axWindow, kAXRoleAttribute as CFString, &roleRef) == .success,
           let role = roleRef as? String,
           role != (kAXWindowRole as String) {
            return nil
        }

        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axWindow, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(axWindow, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef,
              let sizeRef,
              CFGetTypeID(posRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID() else {
            return nil
        }

        var point = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(posRef as! AXValue, .cgPoint, &point)
        AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)

        guard size.width >= 120, size.height >= 90 else {
            return nil
        }

        var titleRef: CFTypeRef?
        let titleString: String? = {
            guard AXUIElementCopyAttributeValue(axWindow, kAXTitleAttribute as CFString, &titleRef) == .success,
                  let raw = titleRef as? String else {
                return nil
            }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }()

        let frame = CGRect(origin: point, size: size)
        let id = "\(processIdentifier)-\(index)"
        let sizeSummary = "\(Int(size.width))×\(Int(size.height))"
        let label = titleString.map { "\($0) (\(sizeSummary))" } ?? "Window \(index + 1) (\(sizeSummary))"

        return DiscoveredWindow(
            id: id,
            processIdentifier: processIdentifier,
            bundleIdentifier: bundleID,
            appDisplayName: appName,
            disambiguationLabel: label,
            frame: frame,
            isFrontmostApp: isFrontmost
        )
    }
}
