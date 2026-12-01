import Foundation

/// Schema version for `~/.config/coffer` and standalone exported layout files.
enum CofferSchema {
    static let currentVersion = 1

    /// Entry point for future migrations before decoding into `currentVersion` models.
    static func migrateConfigDataIfNeeded(_ data: Data) throws -> Data {
        data
    }

    static func migrateLayoutDataIfNeeded(_ data: Data) throws -> Data {
        data
    }
}

/// Named screen setup mode so a layout can route to different displays in Regular (laptop/home) vs Work (desk/multi-monitor).
enum SetupProfile: String, Codable, CaseIterable, Identifiable, Sendable {
    case regular
    case work

    var id: String { rawValue }

    var title: String {
        switch self {
        case .regular: return "Regular setup"
        case .work: return "Work setup"
        }
    }

    var shortTitle: String {
        switch self {
        case .regular: return "Regular"
        case .work: return "Work"
        }
    }

    var systemImage: String {
        switch self {
        case .regular: return "laptopcomputer"
        case .work: return "display.2"
        }
    }
}

/// Normalized axis-aligned rectangle within the usable display area (`0...1` in both axes).
/// Origin `(0, 0)` is top-left of the usable display area.
struct NormalizedRect: Codable, Equatable, Hashable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    static let fullScreen = NormalizedRect(x: 0, y: 0, width: 1, height: 1)

    var minX: Double { x }
    var minY: Double { y }
    var maxX: Double { x + width }
    var maxY: Double { y + height }
    var area: Double { width * height }
}

struct LayoutZone: Codable, Equatable, Hashable, Identifiable, Sendable {
    var id: String
    var label: String
    var order: Int
    var rect: NormalizedRect
    /// When true, this zone can be covered with a dark privacy/focus shield ("screen blocking") without quitting apps.
    var isScreenBlocked: Bool = false

    init(
        id: String,
        label: String,
        order: Int,
        rect: NormalizedRect,
        isScreenBlocked: Bool = false
    ) {
        self.id = id
        self.label = label
        self.order = order
        self.rect = rect
        self.isScreenBlocked = isScreenBlocked
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case label
        case order
        case rect
        case isScreenBlocked
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.label = try container.decode(String.self, forKey: .label)
        self.order = try container.decode(Int.self, forKey: .order)
        self.rect = try container.decode(NormalizedRect.self, forKey: .rect)
        self.isScreenBlocked = try container.decodeIfPresent(Bool.self, forKey: .isScreenBlocked) ?? false
    }
}

struct AssignedApp: Codable, Equatable, Hashable, Sendable {
    /// Stable bundle identifier (e.g. `com.apple.Safari`).
    var bundleIdentifier: String
    /// Display name retained for UI when the app is not currently running.
    var displayName: String
}

struct AppAssignment: Codable, Equatable, Hashable, Sendable {
    var zoneID: String
    var app: AssignedApp
    /// Optional case-insensitive window title / repo / project substring hint (e.g. `"door"`, `"client-api"`).
    /// Disambiguates multi-window apps (such as two Cursor or Terminal windows) and allows placing the same app
    /// in multiple zones when each zone assignment has a distinct hint.
    var windowTitleHint: String? = nil
    /// Optional local folder/repo path (e.g. `"~/Projects/demo"`) or URL (e.g. `"http://localhost:3000"`)
    /// opened when Coffer launches a missing app (on apply, from preflight, or `coffer apply`; skip with `--no-launch`).
    var launchTarget: String? = nil

    init(
        zoneID: String,
        app: AssignedApp,
        windowTitleHint: String? = nil,
        launchTarget: String? = nil
    ) {
        self.zoneID = zoneID
        self.app = app
        let trimmedHint = windowTitleHint?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.windowTitleHint = (trimmedHint?.isEmpty == false) ? trimmedHint : nil
        let trimmedTarget = launchTarget?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.launchTarget = (trimmedTarget?.isEmpty == false) ? trimmedTarget : nil
    }
}

/// Display identity following PRD §8:
/// 1) stable UUID when available,
/// 2) else name + resolution + scale,
/// 3) else user choice remembered on the layout.
struct DisplayReference: Codable, Equatable, Hashable, Sendable {
    var displayUUID: String?
    var localizedName: String
    var pixelWidth: Int
    var pixelHeight: Int
    var scaleFactor: Double

    static let builtInPreview = DisplayReference(
        displayUUID: "preview-built-in",
        localizedName: "Built-in Display",
        pixelWidth: 3024,
        pixelHeight: 1964,
        scaleFactor: 2.0
    )

    /// Returns `true` when this display represents an AirPlay receiver (Apple TV, AirPlay 2 Smart TV, AirPlay-to-Mac)
    /// or a wireless Sidecar iPad extended display.
    var isAirPlayOrWireless: Bool {
        let lowerName = localizedName.lowercased()
        let lowerUUID = (displayUUID ?? "").lowercased()
        if lowerUUID.contains("airplay") || lowerUUID.contains("sidecar") || lowerUUID.contains("virtual") {
            return true
        }
        let keywords = [
            "airplay",
            "apple tv",
            "sidecar",
            "ipad",
            "roku",
            "webos",
            "bravia",
            "samsung",
            "vizio",
            "fire tv",
            "chromecast",
            "living room",
            "conference room",
            "boardroom",
        ]
        if keywords.contains(where: { lowerName.contains($0) }) {
            return true
        }
        let tokens = lowerName.split { !$0.isLetter && !$0.isNumber }
        return tokens.contains("tv")
    }

    var systemIconName: String {
        if isAirPlayOrWireless {
            return "airplayvideo"
        }
        let lower = localizedName.lowercased()
        if lower.contains("built-in") || lower.contains("retina") || lower.contains("macbook") {
            return "laptopcomputer"
        }
        return "display"
    }
}

/// Per-setup target screen mappings so a single layout knows which monitor to use in Regular vs Work setups.
struct SetupDisplayTargets: Codable, Equatable, Hashable, Sendable {
    var regularDisplay: DisplayReference?
    var workDisplay: DisplayReference?
    var regularRememberedFallback: DisplayReference?
    var workRememberedFallback: DisplayReference?

    func targetDisplay(for profile: SetupProfile, defaultDisplay: DisplayReference) -> DisplayReference {
        switch profile {
        case .regular:
            return regularDisplay ?? defaultDisplay
        case .work:
            return workDisplay ?? defaultDisplay
        }
    }

    mutating func setTargetDisplay(_ display: DisplayReference, for profile: SetupProfile) {
        switch profile {
        case .regular:
            regularDisplay = display
        case .work:
            workDisplay = display
        }
    }

    func rememberedFallback(for profile: SetupProfile, defaultFallback: DisplayReference?) -> DisplayReference? {
        switch profile {
        case .regular:
            return regularRememberedFallback ?? defaultFallback
        case .work:
            return workRememberedFallback ?? defaultFallback
        }
    }

    mutating func setRememberedFallback(_ display: DisplayReference?, for profile: SetupProfile) {
        switch profile {
        case .regular:
            regularRememberedFallback = display
        case .work:
            workRememberedFallback = display
        }
    }
}

/// Per-layout screen-blocking configuration (shields secondary monitors and/or blocked zones during focus/screenshare).
struct ScreenBlockingSettings: Codable, Equatable, Hashable, Sendable {
    /// When true, applying this layout (or toggling Screen Blocking) shields connected displays other than the target display.
    var blockOtherDisplays: Bool = false
    /// Opacity of the dark shield (`0.5...1.0`), default `0.94`.
    var shieldOpacity: Double = 0.94
}

/// macOS Focus Mode tags a layout can bind to (triggered via Shortcuts/URL scheme or matched in the menu bar).
enum FocusModeKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case work
    case deepWork = "deep-work"
    case doNotDisturb = "dnd"
    case personal
    case evening

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "None"
        case .work: return "Work Focus"
        case .deepWork: return "Deep Work"
        case .doNotDisturb: return "Do Not Disturb"
        case .personal: return "Personal"
        case .evening: return "Evening / Wind Down"
        }
    }

    var systemImage: String {
        switch self {
        case .none: return "circle.dashed"
        case .work: return "briefcase.fill"
        case .deepWork: return "brain.head.profile"
        case .doNotDisturb: return "moon.fill"
        case .personal: return "person.fill"
        case .evening: return "sunset.fill"
        }
    }
}

/// Binds a workspace to a macOS Focus Mode and/or a Time-of-Day window (evaluated on demand with zero background polling).
struct FocusScheduleRule: Codable, Equatable, Hashable, Sendable {
    var focusMode: FocusModeKind = .none
    /// Optional start hour in 24-hour local time (`0...23`, e.g. `9` for 09:00).
    var startHour: Int? = nil
    /// Optional end hour in 24-hour local time (`0...23`, e.g. `17` for 17:00).
    var endHour: Int? = nil
    /// Optional setup profile to activate when this Focus/Time rule triggers (`regular` vs `work`).
    var preferredSetupProfile: SetupProfile? = nil
    /// When true, activating this layout via Focus Mode also raises Screen Blocking shields.
    var autoShieldOnFocus: Bool = false

    func matchesHour(_ hour: Int) -> Bool {
        guard let start = startHour, let end = endHour,
              (0...23).contains(start), (0...23).contains(end) else {
            return false
        }
        if start == end {
            return true
        } else if start < end {
            return hour >= start && hour < end
        } else {
            // Overnight window (e.g. 21:00 -> 05:00)
            return hour >= start || hour < end
        }
    }

    func matchesFocusMode(_ candidate: FocusModeKind) -> Bool {
        focusMode != .none && focusMode == candidate
    }

    var badgeSummary: String? {
        var parts: [String] = []
        if focusMode != .none {
            parts.append(focusMode.title)
        }
        if let start = startHour, let end = endHour {
            parts.append(String(format: "%02d:00–%02d:00", start, end))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Additional per-monitor zone + assignment slice so a single workspace can span 2 or 3 monitors simultaneously.
struct DisplayScreenSlice: Codable, Equatable, Hashable, Sendable {
    var display: DisplayReference
    var zones: [LayoutZone]
    var assignments: [AppAssignment]
}

struct KeyboardShortcutBinding: Codable, Equatable, Hashable, Sendable {
    /// Human-readable representation suited to dotfiles (e.g. `opt+cmd+1`).
    var chord: String
}

struct SavedLayout: Codable, Equatable, Hashable, Identifiable, Sendable {
    var schemaVersion: Int = CofferSchema.currentVersion
    var id: String
    var name: String
    var targetDisplay: DisplayReference
    var rememberedDisplayFallback: DisplayReference?
    /// Optional per-setup screen targets (Regular vs Work). Backward-compatible with existing JSON files.
    var setupDisplays: SetupDisplayTargets?
    /// Optional screen-blocking preferences for secondary displays / blocked zones.
    var screenBlocking: ScreenBlockingSettings?
    /// Optional aesthetic breathing gap / padding (`0...16` points) between tiled windows and outer screen edges.
    var windowGapPoints: Double?
    /// Optional additional monitor slices when a single workspace spans multiple displays at once.
    var secondaryScreenSlices: [DisplayScreenSlice]?
    /// Optional Focus Mode + Time-of-Day rule (evaluated on demand or triggered via `coffer://focus`).
    var focusSchedule: FocusScheduleRule?
    var zones: [LayoutZone]
    var assignments: [AppAssignment]
    var shortcut: KeyboardShortcutBinding?
    var softFocus: Bool?
    var createdAt: Date
    var updatedAt: Date

    func resolvedTargetDisplay(for profile: SetupProfile) -> DisplayReference {
        setupDisplays?.targetDisplay(for: profile, defaultDisplay: targetDisplay) ?? targetDisplay
    }

    mutating func setTargetDisplay(_ display: DisplayReference, for profile: SetupProfile) {
        var mapping = setupDisplays ?? SetupDisplayTargets(
            regularDisplay: targetDisplay,
            workDisplay: targetDisplay
        )
        mapping.setTargetDisplay(display, for: profile)
        setupDisplays = mapping
        targetDisplay = display
    }

    func resolvedRememberedFallback(for profile: SetupProfile) -> DisplayReference? {
        setupDisplays?.rememberedFallback(for: profile, defaultFallback: rememberedDisplayFallback)
            ?? rememberedDisplayFallback
    }

    mutating func setRememberedFallback(_ display: DisplayReference?, for profile: SetupProfile) {
        var mapping = setupDisplays ?? SetupDisplayTargets(
            regularDisplay: targetDisplay,
            workDisplay: targetDisplay
        )
        mapping.setRememberedFallback(display, for: profile)
        setupDisplays = mapping
        rememberedDisplayFallback = display
    }

    var effectiveScreenBlocking: ScreenBlockingSettings {
        screenBlocking ?? ScreenBlockingSettings()
    }

    var effectiveWindowGapPoints: Double {
        min(24.0, max(0.0, windowGapPoints ?? 0.0))
    }

    var blockedZones: [LayoutZone] {
        zones.filter(\.isScreenBlocked)
    }

    static func starterTwoColumn(
        id: String = UUID().uuidString.lowercased(),
        name: String = "Two columns",
        display: DisplayReference = .builtInPreview,
        now: Date = Date()
    ) -> SavedLayout {
        SavedLayout(
            id: id,
            name: name,
            targetDisplay: display,
            rememberedDisplayFallback: nil,
            setupDisplays: SetupDisplayTargets(regularDisplay: display, workDisplay: display),
            screenBlocking: ScreenBlockingSettings(),
            zones: [
                LayoutZone(
                    id: "zone-left",
                    label: "Left",
                    order: 0,
                    rect: NormalizedRect(x: 0, y: 0, width: 0.5, height: 1)
                ),
                LayoutZone(
                    id: "zone-right",
                    label: "Right",
                    order: 1,
                    rect: NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 1)
                ),
            ],
            assignments: [],
            shortcut: nil,
            softFocus: nil,
            createdAt: now,
            updatedAt: now
        )
    }

    static func starterThreeZone(
        id: String = UUID().uuidString.lowercased(),
        name: String = "Main + stack",
        display: DisplayReference = .builtInPreview,
        now: Date = Date()
    ) -> SavedLayout {
        SavedLayout(
            id: id,
            name: name,
            targetDisplay: display,
            rememberedDisplayFallback: nil,
            setupDisplays: SetupDisplayTargets(regularDisplay: display, workDisplay: display),
            screenBlocking: ScreenBlockingSettings(),
            zones: [
                LayoutZone(
                    id: "zone-main",
                    label: "Main",
                    order: 0,
                    rect: NormalizedRect(x: 0, y: 0, width: 0.6, height: 1)
                ),
                LayoutZone(
                    id: "zone-top-right",
                    label: "Top right",
                    order: 1,
                    rect: NormalizedRect(x: 0.6, y: 0, width: 0.4, height: 0.5)
                ),
                LayoutZone(
                    id: "zone-bottom-right",
                    label: "Bottom right",
                    order: 2,
                    rect: NormalizedRect(x: 0.6, y: 0.5, width: 0.4, height: 0.5)
                ),
            ],
            assignments: [],
            shortcut: nil,
            softFocus: nil,
            createdAt: now,
            updatedAt: now
        )
    }
}

struct CofferPreferences: Codable, Equatable, Hashable, Sendable {
    var softFocusByDefault: Bool = true
    var launchAtLogin: Bool = false
    /// Active setup profile (`regular` vs `work`), persisted in `config.json` with a default for backward compatibility.
    var activeSetupProfile: SetupProfile = .regular
    var hasCompletedGuidedOnboarding: Bool = false
    /// Missing from older config files, so those installs still see the editor tour once.
    var hasCompletedEditorWalkthrough: Bool = false

    init(
        softFocusByDefault: Bool = true,
        launchAtLogin: Bool = false,
        activeSetupProfile: SetupProfile = .regular,
        hasCompletedGuidedOnboarding: Bool = false,
        hasCompletedEditorWalkthrough: Bool = false
    ) {
        self.softFocusByDefault = softFocusByDefault
        self.launchAtLogin = launchAtLogin
        self.activeSetupProfile = activeSetupProfile
        self.hasCompletedGuidedOnboarding = hasCompletedGuidedOnboarding
        self.hasCompletedEditorWalkthrough = hasCompletedEditorWalkthrough
    }

    private enum CodingKeys: String, CodingKey {
        case softFocusByDefault
        case launchAtLogin
        case activeSetupProfile
        case hasCompletedGuidedOnboarding
        case hasCompletedEditorWalkthrough
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.softFocusByDefault = try container.decodeIfPresent(Bool.self, forKey: .softFocusByDefault) ?? true
        self.launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        self.activeSetupProfile = try container.decodeIfPresent(SetupProfile.self, forKey: .activeSetupProfile) ?? .regular
        self.hasCompletedGuidedOnboarding = try container.decodeIfPresent(Bool.self, forKey: .hasCompletedGuidedOnboarding) ?? true
        self.hasCompletedEditorWalkthrough = try container.decodeIfPresent(Bool.self, forKey: .hasCompletedEditorWalkthrough) ?? false
    }
}

struct CofferGlobalShortcuts: Codable, Equatable, Hashable, Sendable {
    var toggleEditor: KeyboardShortcutBinding = KeyboardShortcutBinding(chord: "opt+cmd+d")
    var openPicker: KeyboardShortcutBinding? = nil
    /// Nil keeps the built-in `opt+cmd+z` chord so older `config.json` files still get Undo.
    var undoLastApply: KeyboardShortcutBinding? = nil
    /// Nil keeps the built-in `opt+cmd+b` chord so older `config.json` files still get Screen Blocking.
    var toggleScreenBlocking: KeyboardShortcutBinding? = nil

    var resolvedUndoChord: String {
        let chord = undoLastApply?.chord.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return chord.isEmpty ? "opt+cmd+z" : chord
    }

    var resolvedScreenBlockChord: String {
        let chord = toggleScreenBlocking?.chord.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return chord.isEmpty ? "opt+cmd+b" : chord
    }
}

/// Canonical `config.json` stored at `~/.config/coffer/config.json`.
/// Individual layouts live in `~/.config/coffer/layouts/<id>.json` for clean per-layout git diffs.
struct CofferConfig: Codable, Equatable, Hashable, Sendable {
    var schemaVersion: Int = CofferSchema.currentVersion
    var preferences: CofferPreferences = CofferPreferences()
    var shortcuts: CofferGlobalShortcuts = CofferGlobalShortcuts()
    /// Ordered layout IDs matching files under `layouts/`.
    var layoutOrder: [String] = []
}

/// Standalone layout export wrapper (Phase 6 UI; schema locked in Phase 1).
struct ExportedLayoutDocument: Codable, Equatable, Sendable {
    var schemaVersion: Int = CofferSchema.currentVersion
    var exportedAt: Date
    var layout: SavedLayout
}
