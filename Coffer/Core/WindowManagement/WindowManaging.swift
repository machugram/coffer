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
    /// Accessibility window title. Empty when the window has none.
    var windowTitle: String = ""
    /// Frame in Accessibility global coordinates (top-left origin).
    var frame: CGRect
    var isFrontmostApp: Bool
    var isMinimized: Bool = false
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
    /// When `gapPoints > 0`, applies uniform outer screen margins (`gapPoints`) and inner inter-zone gutters (`gapPoints` total between adjacent windows).
    static func screenRect(
        for normalized: NormalizedRect,
        in usableFrame: CGRect,
        gapPoints: Double = 0.0
    ) -> CGRect {
        let rawX = usableFrame.minX + CGFloat(normalized.x) * usableFrame.width
        let rawY = usableFrame.minY + CGFloat(normalized.y) * usableFrame.height
        let rawW = CGFloat(normalized.width) * usableFrame.width
        let rawH = CGFloat(normalized.height) * usableFrame.height

        let gap = CGFloat(max(0.0, min(24.0, gapPoints)))
        guard gap > 0.1 else {
            return CGRect(
                x: round(rawX),
                y: round(rawY),
                width: round(rawW),
                height: round(rawH)
            )
        }

        let leftInset: CGFloat = normalized.minX <= 1e-3 ? gap : (gap * 0.5)
        let rightInset: CGFloat = normalized.maxX >= 1.0 - 1e-3 ? gap : (gap * 0.5)
        let topInset: CGFloat = normalized.minY <= 1e-3 ? gap : (gap * 0.5)
        let bottomInset: CGFloat = normalized.maxY >= 1.0 - 1e-3 ? gap : (gap * 0.5)

        return CGRect(
            x: round(rawX + leftInset),
            y: round(rawY + topInset),
            width: max(120, round(rawW - leftInset - rightInset)),
            height: max(90, round(rawH - topInset - bottomInset))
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

    /// A window taller or wider than the target zone is shrunk before it is moved.
    /// macOS clamps a position that would leave the current size hanging off a shorter display, which is what a Sidecar iPad does to a window that already fits the Mac.
    static func shouldShrinkBeforeMove(current: CGRect?, target: CGRect) -> Bool {
        guard let current else { return false }
        return target.width < current.width - 2 || target.height < current.height - 2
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
        // Tier 1: Exact hardware UUID match.
        if let uuid = reference.displayUUID, !uuid.isEmpty,
           let byUUID = connected.first(where: { $0.reference.displayUUID == uuid }) {
            return byUUID
        }
        // Tier 2a: Exact localizedName + resolution + scaleFactor match.
        if let exact = connected.first(where: { candidate in
            candidate.reference.localizedName.caseInsensitiveCompare(reference.localizedName) == .orderedSame &&
            candidate.reference.pixelWidth == reference.pixelWidth &&
            candidate.reference.pixelHeight == reference.pixelHeight &&
            abs(candidate.reference.scaleFactor - reference.scaleFactor) < 0.05
        }) {
            return exact
        }
        // Tier 2b: AirPlay / Sidecar / Wireless Display stream-resolution & ephemeral-UUID tolerance.
        // Virtual AirPlay displays can rotate their CGDisplay UUID across Wi-Fi sessions and renegotiate
        // stream dimensions (e.g. 1080p vs 720p or "Optimize for Apple TV" vs "Optimize for Mac").
        if let byWirelessName = connected.first(where: { candidate in
            (reference.isAirPlayOrWireless || candidate.reference.isAirPlayOrWireless) &&
            candidate.reference.localizedName.caseInsensitiveCompare(reference.localizedName) == .orderedSame
        }) {
            return byWirelessName
        }
        if reference.isAirPlayOrWireless {
            let wirelessCandidates = connected.filter(\.reference.isAirPlayOrWireless)
            if wirelessCandidates.count == 1 {
                return wirelessCandidates[0]
            }
        }
        return nil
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
    func enumerateEligibleWindows(bundleIdentifiers: Set<String>?) -> [DiscoveredWindow]
    func focusedEligibleWindow() -> DiscoveredWindow?
    func setWindowFrame(_ window: DiscoveredWindow, to targetFrame: CGRect) -> WindowMoveOutcome
    /// Raises one matched window. Does not order the app's other windows.
    func raiseWindowToFront(_ window: DiscoveredWindow)
    func bringApplicationToFront(processIdentifier: pid_t)
    @discardableResult
    func launchApplicationIfNeeded(bundleIdentifier: String, launchTarget: String?) -> Bool
}

extension WindowManaging {
    func enumerateEligibleWindows() -> [DiscoveredWindow] {
        enumerateEligibleWindows(bundleIdentifiers: nil)
    }

    func raiseWindowToFront(_ window: DiscoveredWindow) {
        bringApplicationToFront(processIdentifier: window.processIdentifier)
    }

    @discardableResult
    func launchApplicationIfNeeded(bundleIdentifier: String, launchTarget: String?) -> Bool {
        false
    }
}

/// Live macOS Accessibility + `NSScreen` + `CGWindowList` implementation.
/// Performs discovery strictly on demand (never polls on a timer).
@MainActor
final class AccessibilityWindowAdapter: WindowManaging {
    /// Minimum size for a controllable application window (filters out 30–90px full-screen menu/toolbar companion bars).
    private static let minimumControllableWindowWidth: CGFloat = 160
    private static let minimumControllableWindowHeight: CGFloat = 140
    /// Short per-element Mach IPC timeout (200ms vs macOS default 6.0s) so an unresponsive app never stalls Coffer.
    private static let axMessagingTimeoutSeconds: Float = 0.20

    /// Remembers the frontmost external app (not Coffer itself) so menu-bar quick placements act on the window the user was just using.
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

    func enumerateEligibleWindows(bundleIdentifiers: Set<String>? = nil) -> [DiscoveredWindow] {
        guard isAccessibilityTrusted() else { return [] }

        let normalizedFilter: Set<String>? = bundleIdentifiers.map { Set($0.map { $0.lowercased() }) }
        let onScreenRectsByPID = Self.onScreenWindowBoundsByPID()
        var results: [DiscoveredWindow] = []
        let runningApps = NSWorkspace.shared.runningApplications.filter { app in
            guard app.activationPolicy == .regular,
                  let bundleID = app.bundleIdentifier,
                  bundleID != Bundle.main.bundleIdentifier else {
                return false
            }
            if let normalizedFilter {
                return normalizedFilter.contains(bundleID.lowercased())
            }
            return true
        }

        for app in runningApps {
            guard let bundleID = app.bundleIdentifier else { continue }
            let appName = app.localizedName ?? bundleID
            let appElement = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(appElement, Self.axMessagingTimeoutSeconds)
            let axWindows = collectCandidateAXWindows(for: appElement)
            let onScreenRects = onScreenRectsByPID[app.processIdentifier] ?? []

            var appDiscovered: [DiscoveredWindow] = []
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
                appDiscovered.append(discovered)
            }

            // If CGWindowList reports on-screen windows for this PID, filter out off-screen ghost windows (e.g. Obsidian's hidden 500×500 background window)
            // while ALWAYS keeping genuinely minimized windows (`win.isMinimized`) or windows of a hidden app (`app.isHidden`) so Coffer can unminimize/unhide them into their zone.
            if !onScreenRects.isEmpty && !app.isHidden {
                let validWindows = appDiscovered.filter { win in
                    if win.isMinimized {
                        return true
                    }
                    return onScreenRects.contains { cgRect in
                        abs(cgRect.minX - win.frame.minX) <= 25 &&
                        abs(cgRect.minY - win.frame.minY) <= 25 &&
                        abs(cgRect.width - win.frame.width) <= 25 &&
                        abs(cgRect.height - win.frame.height) <= 25
                    }
                }
                if !validWindows.isEmpty {
                    appDiscovered = validWindows
                }
            }

            results.append(contentsOf: appDiscovered)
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
            AXUIElementSetMessagingTimeout(appElement, Self.axMessagingTimeoutSeconds)
            let axWindows = collectCandidateAXWindows(for: appElement)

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

        return enumerateEligibleWindows().first(where: \.isFrontmostApp) ?? enumerateEligibleWindows().first
    }

    func setWindowFrame(_ window: DiscoveredWindow, to targetFrame: CGRect) -> WindowMoveOutcome {
        guard isAccessibilityTrusted() else {
            return .permissionMissing
        }

        guard let matchedAXWindow = resolveMatchedAXWindow(for: window) else {
            return .noEligibleWindow(bundleIdentifier: window.bundleIdentifier, appName: window.appDisplayName)
        }

        // Unhide the app if it was hidden with ⌘H.
        if let runningApp = NSRunningApplication(processIdentifier: window.processIdentifier),
           runningApp.isHidden {
            runningApp.unhide()
        }

        // Unminimize from the Dock if the window was minimized (`kAXMinimizedAttribute == true`).
        let wasMinimized = unminimizeIfNeeded(matchedAXWindow, processIdentifier: window.processIdentifier)
        let wasFullScreen = exitNativeFullScreenIfNeeded(matchedAXWindow)
        let needsDelayedAnimationPass = wasMinimized || wasFullScreen

        if needsDelayedAnimationPass {
            let delays = wasMinimized ? [0.20, 0.45, 0.75, 1.05] : [0.45, 0.85, 1.25]
            for delay in delays {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    _ = Self.applyFrameCrossDisplaySafe(to: matchedAXWindow, targetFrame: targetFrame, appName: window.appDisplayName, windowID: window.id)
                }
            }
        }

        let outcome = Self.applyFrameCrossDisplaySafe(
            to: matchedAXWindow,
            targetFrame: targetFrame,
            appName: window.appDisplayName,
            treatFullScreenTransitionAsMoved: needsDelayedAnimationPass,
            windowID: window.id
        )

        // Schedule lightweight settle passes (+75ms for local Electron/WebKit runloop coalescing,
        // and +180ms for wireless AirPlay / Sidecar virtual framebuffer latency ~30-60ms).
        if !wasFullScreen {
            for delayNs: UInt64 in [75_000_000, 180_000_000] {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: delayNs)
                    if let current = Self.readAXFrame(of: matchedAXWindow),
                       (abs(current.minX - targetFrame.minX) > 2 ||
                        abs(current.minY - targetFrame.minY) > 2 ||
                        abs(current.width - targetFrame.width) > 2 ||
                        abs(current.height - targetFrame.height) > 2) {
                        _ = Self.applyFrameCrossDisplaySafe(to: matchedAXWindow, targetFrame: targetFrame, appName: window.appDisplayName, windowID: window.id)
                    }
                }
            }
        }

        return outcome
    }

    func raiseWindowToFront(_ window: DiscoveredWindow) {
        if let app = NSRunningApplication(processIdentifier: window.processIdentifier) {
            if app.isHidden {
                app.unhide()
            }
            // Activate the process only. `.activateAllWindows` orders every window of the app,
            // including unplaced siblings on other displays and Spaces.
            app.activate()
        }
        guard isAccessibilityTrusted(),
              let matchedAXWindow = resolveMatchedAXWindow(for: window) else {
            return
        }
        _ = AXUIElementSetAttributeValue(matchedAXWindow, kAXMainAttribute as CFString, kCFBooleanTrue)
        _ = AXUIElementPerformAction(matchedAXWindow, kAXRaiseAction as CFString)
    }

    func bringApplicationToFront(processIdentifier: pid_t) {
        if let app = NSRunningApplication(processIdentifier: processIdentifier) {
            app.activate()
        }
    }

    private func resolveMatchedAXWindow(for window: DiscoveredWindow) -> AXUIElement? {
        let appElement = AXUIElementCreateApplication(window.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, Self.axMessagingTimeoutSeconds)
        let candidateElements = collectCandidateAXWindows(for: appElement)
        guard !candidateElements.isEmpty else { return nil }

        let eligiblePairs: [(element: AXUIElement, discovered: DiscoveredWindow)] = candidateElements.enumerated().compactMap { index, element in
            guard let discovered = makeDiscoveredWindow(
                from: element,
                index: index,
                processIdentifier: window.processIdentifier,
                bundleID: window.bundleIdentifier,
                appName: window.appDisplayName,
                isFrontmost: window.isFrontmostApp
            ) else {
                return nil
            }
            return (element, discovered)
        }

        let matchedPair = eligiblePairs.first(where: { $0.discovered.id == window.id })
            ?? eligiblePairs.min(by: {
                hypot($0.discovered.frame.minX - window.frame.minX, $0.discovered.frame.minY - window.frame.minY) <
                hypot($1.discovered.frame.minX - window.frame.minX, $1.discovered.frame.minY - window.frame.minY)
            })
            ?? eligiblePairs.max(by: {
                $0.discovered.frame.width * $0.discovered.frame.height <
                $1.discovered.frame.width * $1.discovered.frame.height
            })
        return matchedPair?.element
    }

    @discardableResult
    func launchApplicationIfNeeded(bundleIdentifier: String, launchTarget: String?) -> Bool {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            return false
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true

        if let rawTarget = launchTarget?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawTarget.isEmpty {
            let targetURL: URL
            if let url = URL(string: rawTarget), let scheme = url.scheme, !scheme.isEmpty {
                targetURL = url
            } else {
                let expandedPath = NSString(string: rawTarget).expandingTildeInPath
                targetURL = URL(fileURLWithPath: expandedPath)
            }
            NSWorkspace.shared.open([targetURL], withApplicationAt: appURL, configuration: config, completionHandler: nil)
            return true
        }

        NSWorkspace.shared.openApplication(at: appURL, configuration: config, completionHandler: nil)
        return true
    }

    // MARK: - Private AX & CGWindow helpers

    /// Returns on-screen layer-0 window bounds keyed by owner PID so off-screen ghost windows (e.g. Electron background windows) can be ignored.
    private static func onScreenWindowBoundsByPID() -> [pid_t: [CGRect]] {
        guard let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return [:]
        }
        var result: [pid_t: [CGRect]] = [:]
        for entry in infoList {
            guard let layer = entry[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary else {
                continue
            }
            var rect = CGRect.zero
            if CGRectMakeWithDictionaryRepresentation(boundsDict, &rect),
               rect.width >= minimumControllableWindowWidth,
               rect.height >= minimumControllableWindowHeight {
                result[pid, default: []].append(rect)
            }
        }
        return result
    }

    /// Collects candidate AXWindows in a deterministic order shared by both enumeration and `setWindowFrame`.
    private func collectCandidateAXWindows(for appElement: AXUIElement) -> [AXUIElement] {
        var list: [AXUIElement] = []
        var windowsValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsValue) == .success,
           let axWindows = windowsValue as? [AXUIElement] {
            for elem in axWindows where !list.contains(where: { CFEqual($0, elem) }) {
                list.append(elem)
            }
        }

        for attr in [kAXFocusedWindowAttribute as CFString, kAXMainWindowAttribute as CFString] {
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElement, attr, &ref) == .success,
               let ref,
               CFGetTypeID(ref) == AXUIElementGetTypeID() {
                let elem = ref as! AXUIElement
                if !list.contains(where: { CFEqual($0, elem) }) {
                    list.append(elem)
                }
            }
        }
        return list
    }

    private func unminimizeIfNeeded(_ axWindow: AXUIElement, processIdentifier: pid_t) -> Bool {
        var minimizedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axWindow, kAXMinimizedAttribute as CFString, &minimizedRef) == .success,
              let minimized = minimizedRef as? Bool,
              minimized else {
            return false
        }
        if let app = NSRunningApplication(processIdentifier: processIdentifier) {
            app.unhide()
            app.activate()
        }
        _ = AXUIElementSetAttributeValue(axWindow, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        _ = AXUIElementSetAttributeValue(axWindow, kAXMainAttribute as CFString, kCFBooleanTrue)
        _ = AXUIElementPerformAction(axWindow, kAXRaiseAction as CFString)
        return true
    }

    private func exitNativeFullScreenIfNeeded(_ axWindow: AXUIElement) -> Bool {
        var isFull = false
        var fullScreenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axWindow, "AXFullScreen" as CFString, &fullScreenRef) == .success,
           let flag = fullScreenRef as? Bool,
           flag {
            isFull = true
        } else {
            var subroleRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(axWindow, kAXSubroleAttribute as CFString, &subroleRef) == .success,
               let subrole = subroleRef as? String,
               subrole == "AXFullScreenWindow" {
                isFull = true
            }
        }

        guard isFull else { return false }

        let setErr = AXUIElementSetAttributeValue(axWindow, "AXFullScreen" as CFString, kCFBooleanFalse)
        if setErr != .success {
            var buttonRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(axWindow, kAXFullScreenButtonAttribute as CFString, &buttonRef) == .success,
               let buttonRef,
               CFGetTypeID(buttonRef) == AXUIElementGetTypeID() {
                _ = AXUIElementPerformAction(buttonRef as! AXUIElement, kAXPressAction as CFString)
            }
        }
        return true
    }

    /// Moves and resizes `axWindow` to `targetFrame`, reading back the actual resulting frame so callers know if the window clamped to a minimum width/height.
    @discardableResult
    private static func applyFrameCrossDisplaySafe(
        to axWindow: AXUIElement,
        targetFrame: CGRect,
        appName: String,
        treatFullScreenTransitionAsMoved: Bool = false,
        windowID: String = ""
    ) -> WindowMoveOutcome {
        var origin = CGPoint(x: targetFrame.origin.x, y: targetFrame.origin.y)
        var size = CGSize(width: targetFrame.width, height: targetFrame.height)

        guard let positionValue = AXValueCreate(.cgPoint, &origin),
              let sizeValue = AXValueCreate(.cgSize, &size) else {
            return .positionRejected(appName: appName)
        }

        var isSizeSettable: DarwinBoolean = true
        _ = AXUIElementIsAttributeSettable(axWindow, kAXSizeAttribute as CFString, &isSizeSettable)

        // Shrink first when the window is taller or wider than the zone, then move.
        // A Sidecar iPad is shorter than the built-in display, and macOS rejects a position that would leave that height hanging off it.
        // Otherwise move first, then resize. That order keeps Electron apps (Obsidian) and same-size cross-monitor Safari moves stable.
        let shrinkFirst = DisplayGeometry.shouldShrinkBeforeMove(
            current: readAXFrame(of: axWindow),
            target: targetFrame
        )
        func writeFrame(sizeFirst: Bool) -> (posErr: AXError, sizeErr: AXError) {
            if sizeFirst {
                let sizeErr = AXUIElementSetAttributeValue(axWindow, kAXSizeAttribute as CFString, sizeValue)
                let posErr = AXUIElementSetAttributeValue(axWindow, kAXPositionAttribute as CFString, positionValue)
                return (posErr, sizeErr)
            }
            let posErr = AXUIElementSetAttributeValue(axWindow, kAXPositionAttribute as CFString, positionValue)
            let sizeErr = AXUIElementSetAttributeValue(axWindow, kAXSizeAttribute as CFString, sizeValue)
            return (posErr, sizeErr)
        }
        let firstWrite = writeFrame(sizeFirst: shrinkFirst)
        let secondWrite = writeFrame(sizeFirst: shrinkFirst)
        let posErr1 = firstWrite.posErr
        let sizeErr1 = firstWrite.sizeErr
        let posErr2 = secondWrite.posErr
        let sizeErr2 = secondWrite.sizeErr

        let positionMoved = (posErr1 == .success || posErr2 == .success || treatFullScreenTransitionAsMoved)
        if !positionMoved {
            return .positionRejected(appName: appName)
        }

        if var actualFrame = readAXFrame(of: axWindow) {
            // Some apps (Electron, terminals) apply the size a beat after the call returns. Read again before
            // reporting, because the coordinator sizes the neighbouring zones from this frame.
            // Finder animates its resize, so a read straight after the write can land mid-animation. Keep
            // reading until the frame reaches the target or stops changing, for at most about half a second.
            func closeToTarget(_ frame: CGRect) -> Bool {
                abs(frame.width - targetFrame.width) <= 2 && abs(frame.height - targetFrame.height) <= 2
            }
            var attempts = 0
            while !closeToTarget(actualFrame), attempts < 10 {
                Thread.sleep(forTimeInterval: 0.05)
                attempts += 1
                guard let next = readAXFrame(of: axWindow) else { break }
                let settled = next == actualFrame && attempts >= 2
                actualFrame = next
                if settled { break }
            }
            return .moved(
                windowID: windowID,
                appName: appName,
                targetFrame: actualFrame
            )
        }

        if sizeErr1 != .success && sizeErr2 != .success && isSizeSettable.boolValue && !treatFullScreenTransitionAsMoved {
            return .sizeRejected(appName: appName)
        }

        return .moved(windowID: windowID, appName: appName, targetFrame: targetFrame)
    }

    private static func readAXFrame(of axWindow: AXUIElement) -> CGRect? {
        var newPosRef: CFTypeRef?
        var newSizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axWindow, kAXPositionAttribute as CFString, &newPosRef) == .success,
              AXUIElementCopyAttributeValue(axWindow, kAXSizeAttribute as CFString, &newSizeRef) == .success,
              let newPosRef, let newSizeRef,
              CFGetTypeID(newPosRef) == AXValueGetTypeID(),
              CFGetTypeID(newSizeRef) == AXValueGetTypeID() else {
            return nil
        }
        var actualPt = CGPoint.zero
        var actualSz = CGSize.zero
        AXValueGetValue(newPosRef as! AXValue, .cgPoint, &actualPt)
        AXValueGetValue(newSizeRef as! AXValue, .cgSize, &actualSz)
        return CGRect(origin: actualPt, size: actualSz)
    }

    /// Finds the topmost visible normal window's owner PID on screen (excluding Coffer itself).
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
        var isMinimized = false
        var minimizedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axWindow, kAXMinimizedAttribute as CFString, &minimizedRef) == .success,
           let minimized = minimizedRef as? Bool {
            isMinimized = minimized
        }

        var roleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axWindow, kAXRoleAttribute as CFString, &roleRef) == .success,
           let role = roleRef as? String,
           role != (kAXWindowRole as String) {
            return nil
        }

        // Only reject system dialogs and floating palettes; never reject "AXUnknown" because Electron apps (Obsidian, Cursor, VS Code) use custom titlebars with AXUnknown subrole.
        var subroleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axWindow, kAXSubroleAttribute as CFString, &subroleRef) == .success,
           let subrole = subroleRef as? String {
            let disallowedSubroles: Set<String> = [
                kAXSystemDialogSubrole as String,
                kAXFloatingWindowSubrole as String,
            ]
            if disallowedSubroles.contains(subrole) {
                return nil
            }
        }

        var point = CGPoint(x: 0, y: 0)
        var size = CGSize(width: 800, height: 600)

        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        let hasPos = AXUIElementCopyAttributeValue(axWindow, kAXPositionAttribute as CFString, &posRef) == .success
            && posRef != nil
            && CFGetTypeID(posRef!) == AXValueGetTypeID()
        let hasSize = AXUIElementCopyAttributeValue(axWindow, kAXSizeAttribute as CFString, &sizeRef) == .success
            && sizeRef != nil
            && CFGetTypeID(sizeRef!) == AXValueGetTypeID()

        if hasPos {
            AXValueGetValue(posRef as! AXValue, .cgPoint, &point)
        }
        if hasSize {
            AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
        }

        // For non-minimized windows, require valid position/size and at least 160×140 so 30–90px full-screen toolbar bars are ignored.
        // Minimized windows in the Dock are always eligible so Coffer can unminimize and resize them to their target zone.
        if !isMinimized {
            guard hasPos, hasSize,
                  size.width >= Self.minimumControllableWindowWidth,
                  size.height >= Self.minimumControllableWindowHeight else {
                return nil
            }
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
        let id = "\(processIdentifier)-\(index)-\(Int(size.width))x\(Int(size.height))"
        let sizeSummary = "\(Int(size.width))×\(Int(size.height))" + (isMinimized ? ", Minimized" : "")
        let label = titleString.map { "\($0) (\(sizeSummary))" } ?? "Window \(index + 1) (\(sizeSummary))"

        return DiscoveredWindow(
            id: id,
            processIdentifier: processIdentifier,
            bundleIdentifier: bundleID,
            appDisplayName: appName,
            disambiguationLabel: label,
            windowTitle: titleString ?? "",
            frame: frame,
            isFrontmostApp: isFrontmost,
            isMinimized: isMinimized
        )
    }
}
