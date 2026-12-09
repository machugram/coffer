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

/// User-created named workspace mode / group (e.g. "Personal", "Work", "Design").
/// Completely opt-in: hidden throughout Coffer until the user creates a mode.
struct WorkspaceMode: Codable, Equatable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var colorName: String? = nil

    static let defaultPalette = ["blue", "purple", "green", "orange", "pink", "teal"]

    init(id: String = UUID().uuidString.lowercased(), name: String, colorName: String? = nil) {
        self.id = id
        self.name = name
        self.colorName = colorName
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

/// Spatial role of a display relative to the Mac's primary (menu-bar) screen.
/// Enables sharing layouts across Macs with different display UUIDs while preserving monitor intent.
enum DisplayRole: Equatable, Hashable, Sendable, Codable {
    case main
    case left(Int)
    case right(Int)
    case above(Int)
    case below(Int)

    var isSecondary: Bool {
        self != .main
    }

    var rank: Int {
        switch self {
        case .main: return 0
        case .left(let n), .right(let n), .above(let n), .below(let n):
            return max(1, n)
        }
    }

    var displayLabel: String {
        switch self {
        case .main:
            return "Main display"
        case .left(let n):
            return n <= 1 ? "Left of main" : "Left #\(n) of main"
        case .right(let n):
            return n <= 1 ? "Right of main" : "Right #\(n) of main"
        case .above(let n):
            return n <= 1 ? "Above main" : "Above #\(n) of main"
        case .below(let n):
            return n <= 1 ? "Below main" : "Below #\(n) of main"
        }
    }

    var rawToken: String {
        switch self {
        case .main:
            return "main"
        case .left(let n):
            let clamped = max(1, n)
            return clamped == 1 ? "left" : "left-\(clamped)"
        case .right(let n):
            let clamped = max(1, n)
            return clamped == 1 ? "right" : "right-\(clamped)"
        case .above(let n):
            let clamped = max(1, n)
            return clamped == 1 ? "above" : "above-\(clamped)"
        case .below(let n):
            let clamped = max(1, n)
            return clamped == 1 ? "below" : "below-\(clamped)"
        }
    }

    init?(rawToken: String) {
        let normalized = rawToken.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized == "main" {
            self = .main
            return
        }
        let parts = normalized.split(separator: "-", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 2 else { return nil }
        let rank: Int
        if parts.count == 1 {
            rank = 1
        } else if let parsed = Int(parts[1]), parsed >= 1 {
            rank = parsed
        } else {
            return nil
        }
        switch parts[0] {
        case "left": self = .left(rank)
        case "right": self = .right(rank)
        case "above": self = .above(rank)
        case "below": self = .below(rank)
        default: return nil
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let role = DisplayRole(rawToken: raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid DisplayRole token '\(raw)'."
            )
        }
        self = role
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawToken)
    }
}

/// Display identity following PRD §8:
/// 1) stable UUID when available,
/// 2) else name + resolution + scale,
/// 3) else user choice remembered on the layout,
/// 4) else spatial role relative to the main display (for shared configs).
struct DisplayReference: Codable, Equatable, Hashable, Sendable {
    var displayUUID: String?
    var localizedName: String
    var pixelWidth: Int
    var pixelHeight: Int
    var scaleFactor: Double
    var role: DisplayRole? = nil

    static let builtInPreview = DisplayReference(
        displayUUID: "preview-built-in",
        localizedName: "Built-in Display",
        pixelWidth: 3024,
        pixelHeight: 1964,
        scaleFactor: 2.0,
        role: .main
    )

    static func portable(role: DisplayRole) -> DisplayReference {
        DisplayReference(
            displayUUID: nil,
            localizedName: role.displayLabel,
            pixelWidth: 0,
            pixelHeight: 0,
            scaleFactor: 2.0,
            role: role
        )
    }

    func withRole(_ role: DisplayRole?) -> DisplayReference {
        var copy = self
        copy.role = role
        return copy
    }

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

/// Binds a workspace to a Time-of-Day window (evaluated on demand with zero background polling).
/// macOS Focus Modes bind natively via `SetFocusFilterIntent` (`System Settings → Focus → Focus Filters`).
struct FocusScheduleRule: Codable, Equatable, Hashable, Sendable {
    /// Optional start hour in 24-hour local time (`0...23`, e.g. `9` for 09:00).
    var startHour: Int? = nil
    /// Optional end hour in 24-hour local time (`0...23`, e.g. `17` for 17:00).
    var endHour: Int? = nil
    /// Optional setup profile to activate when this Time-of-Day rule triggers (`regular` vs `work`).
    var preferredSetupProfile: SetupProfile? = nil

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

    var badgeSummary: String? {
        guard let start = startHour, let end = endHour else { return nil }
        return String(format: "%02d:00–%02d:00", start, end)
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

    init(chord: String) {
        self.chord = chord
    }

    private enum CodingKeys: String, CodingKey {
        case chord
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let rawChord = try? single.decode(String.self) {
            self.chord = rawChord
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.chord = try container.decode(String.self, forKey: .chord)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(chord)
    }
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
    /// Optional Time-of-Day schedule rule (evaluated on demand; macOS Focus Modes bind via Focus Filters).
    var focusSchedule: FocusScheduleRule?
    var zones: [LayoutZone]
    var assignments: [AppAssignment]
    var shortcut: KeyboardShortcutBinding?
    var softFocus: Bool?
    /// Optional user-created Workspace Mode ID (e.g. "Personal", "Work"). Nil means uncategorized / always visible.
    var modeID: String? = nil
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

    /// Returns a portable copy for sharing/export: backfills missing spatial roles from `connected`
    /// and strips machine-local remembered fallback display overrides.
    func sanitizedForExport(enrichingRolesFrom connected: [ConnectedDisplay]) -> SavedLayout {
        let liveRoles = DisplayGeometry.rolesByDisplayID(for: connected)
        func enrich(_ ref: DisplayReference) -> DisplayReference {
            guard ref.role == nil, !connected.isEmpty,
                  let matched = DisplayGeometry.matchDisplayWithDetails(
                      ref,
                      in: connected,
                      allowRoleFallback: false
                  )?.display,
                  let role = liveRoles[matched.id] else {
                return ref
            }
            return ref.withRole(role)
        }

        var copy = self
        copy.targetDisplay = enrich(targetDisplay)
        copy.rememberedDisplayFallback = nil
        copy.modeID = nil
        if var mapping = copy.setupDisplays {
            mapping.regularDisplay = mapping.regularDisplay.map(enrich)
            mapping.workDisplay = mapping.workDisplay.map(enrich)
            mapping.regularRememberedFallback = nil
            mapping.workRememberedFallback = nil
            copy.setupDisplays = mapping
        }
        if let slices = copy.secondaryScreenSlices {
            copy.secondaryScreenSlices = slices.map { slice in
                var updated = slice
                updated.display = enrich(slice.display)
                return updated
            }
        }
        return copy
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
            setupDisplays: nil,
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
            setupDisplays: nil,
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
    /// Optional per-profile, per-display default layout ID for "Apply All Displays", keyed by `"\(profile.rawValue)::\(displayID)"`.
    var defaultAllDisplaysLayoutIDs: [String: String] = [:]
    /// Opt-in user-created workspace modes (hidden until the user creates at least one).
    var workspaceModes: [WorkspaceMode] = []
    /// Currently selected workspace mode ID (`nil` means "All" workspaces).
    var activeWorkspaceModeID: String? = nil

    init(
        softFocusByDefault: Bool = true,
        launchAtLogin: Bool = false,
        activeSetupProfile: SetupProfile = .regular,
        hasCompletedGuidedOnboarding: Bool = false,
        hasCompletedEditorWalkthrough: Bool = false,
        defaultAllDisplaysLayoutIDs: [String: String] = [:],
        workspaceModes: [WorkspaceMode] = [],
        activeWorkspaceModeID: String? = nil
    ) {
        self.softFocusByDefault = softFocusByDefault
        self.launchAtLogin = launchAtLogin
        self.activeSetupProfile = activeSetupProfile
        self.hasCompletedGuidedOnboarding = hasCompletedGuidedOnboarding
        self.hasCompletedEditorWalkthrough = hasCompletedEditorWalkthrough
        self.defaultAllDisplaysLayoutIDs = defaultAllDisplaysLayoutIDs
        self.workspaceModes = workspaceModes
        self.activeWorkspaceModeID = activeWorkspaceModeID
    }

    private enum CodingKeys: String, CodingKey {
        case softFocusByDefault
        case launchAtLogin
        case activeSetupProfile
        case hasCompletedGuidedOnboarding
        case hasCompletedEditorWalkthrough
        case defaultAllDisplaysLayoutIDs
        case workspaceModes
        case activeWorkspaceModeID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.softFocusByDefault = try container.decodeIfPresent(Bool.self, forKey: .softFocusByDefault) ?? true
        self.launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        self.activeSetupProfile = try container.decodeIfPresent(SetupProfile.self, forKey: .activeSetupProfile) ?? .regular
        self.hasCompletedGuidedOnboarding = try container.decodeIfPresent(Bool.self, forKey: .hasCompletedGuidedOnboarding) ?? true
        self.hasCompletedEditorWalkthrough = try container.decodeIfPresent(Bool.self, forKey: .hasCompletedEditorWalkthrough) ?? false
        self.defaultAllDisplaysLayoutIDs = try container.decodeIfPresent([String: String].self, forKey: .defaultAllDisplaysLayoutIDs) ?? [:]
        self.workspaceModes = try container.decodeIfPresent([WorkspaceMode].self, forKey: .workspaceModes) ?? []
        self.activeWorkspaceModeID = try container.decodeIfPresent(String.self, forKey: .activeWorkspaceModeID)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(softFocusByDefault, forKey: .softFocusByDefault)
        try container.encode(launchAtLogin, forKey: .launchAtLogin)
        try container.encode(activeSetupProfile, forKey: .activeSetupProfile)
        try container.encode(hasCompletedGuidedOnboarding, forKey: .hasCompletedGuidedOnboarding)
        try container.encode(hasCompletedEditorWalkthrough, forKey: .hasCompletedEditorWalkthrough)
        if !defaultAllDisplaysLayoutIDs.isEmpty {
            try container.encode(defaultAllDisplaysLayoutIDs, forKey: .defaultAllDisplaysLayoutIDs)
        }
        if !workspaceModes.isEmpty {
            try container.encode(workspaceModes, forKey: .workspaceModes)
        }
        try container.encodeIfPresent(activeWorkspaceModeID, forKey: .activeWorkspaceModeID)
    }

    static func allDisplaysDefaultKey(profile: SetupProfile, modeID: String? = nil, displayID: String) -> String {
        if let modeID, !modeID.isEmpty {
            return "\(profile.rawValue)::mode:\(modeID)::\(displayID)"
        }
        return "\(profile.rawValue)::\(displayID)"
    }

    func defaultAllDisplaysLayoutID(for profile: SetupProfile, modeID: String? = nil, displayID: String) -> String? {
        defaultAllDisplaysLayoutIDs[Self.allDisplaysDefaultKey(profile: profile, modeID: modeID, displayID: displayID)]
    }

    mutating func setDefaultAllDisplaysLayoutID(
        _ layoutID: String?,
        for profile: SetupProfile,
        modeID: String? = nil,
        displayID: String
    ) {
        let key = Self.allDisplaysDefaultKey(profile: profile, modeID: modeID, displayID: displayID)
        if let layoutID {
            defaultAllDisplaysLayoutIDs[key] = layoutID
        } else {
            defaultAllDisplaysLayoutIDs.removeValue(forKey: key)
        }
    }

    mutating func removeDefaultAllDisplaysLayoutID(_ layoutID: String) {
        defaultAllDisplaysLayoutIDs = defaultAllDisplaysLayoutIDs.filter { $0.value != layoutID }
    }

    mutating func removeDefaultAllDisplaysEntries(forModeID modeID: String) {
        let token = "::mode:\(modeID)::"
        defaultAllDisplaysLayoutIDs = defaultAllDisplaysLayoutIDs.filter { !$0.key.contains(token) }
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

/// Standalone layout export wrapper (legacy format kept for backward-compatible imports).
struct ExportedLayoutDocument: Codable, Equatable, Sendable {
    var schemaVersion: Int = CofferSchema.currentVersion
    var exportedAt: Date
    var layout: SavedLayout
}

struct PortableSetupDisplays: Codable, Equatable, Hashable, Sendable {
    var regular: DisplayRole?
    var work: DisplayRole?
}

struct PortableZone: Codable, Equatable, Hashable, Sendable {
    var label: String?
    var rect: NormalizedRect
    var app: String?
    var bundleId: String?
    var windowTitle: String?
    var open: String?
    var blocked: Bool?

    init(
        label: String? = nil,
        rect: NormalizedRect,
        app: String? = nil,
        bundleId: String? = nil,
        windowTitle: String? = nil,
        open: String? = nil,
        blocked: Bool? = nil
    ) {
        self.label = label
        self.rect = rect
        self.app = app
        self.bundleId = bundleId
        self.windowTitle = windowTitle
        self.open = open
        self.blocked = blocked == true ? true : nil
    }

    private enum CodingKeys: String, CodingKey {
        case label
        case rect
        case app
        case bundleId
        case windowTitle
        case open
        case blocked
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.label = try container.decodeIfPresent(String.self, forKey: .label)
        if let coords = try? container.decode([Double].self, forKey: .rect) {
            guard coords.count == 4 else {
                throw DecodingError.dataCorruptedError(
                    forKey: .rect,
                    in: container,
                    debugDescription: "Portable zone rect array must contain 4 numbers [x, y, width, height]."
                )
            }
            self.rect = NormalizedRect(x: coords[0], y: coords[1], width: coords[2], height: coords[3])
        } else {
            self.rect = try container.decode(NormalizedRect.self, forKey: .rect)
        }
        self.app = try container.decodeIfPresent(String.self, forKey: .app)
        self.bundleId = try container.decodeIfPresent(String.self, forKey: .bundleId)
        self.windowTitle = try container.decodeIfPresent(String.self, forKey: .windowTitle)
        self.open = try container.decodeIfPresent(String.self, forKey: .open)
        let decodedBlocked = try container.decodeIfPresent(Bool.self, forKey: .blocked)
        self.blocked = decodedBlocked == true ? true : nil
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(label, forKey: .label)
        try container.encode([rect.x, rect.y, rect.width, rect.height], forKey: .rect)
        try container.encodeIfPresent(app, forKey: .app)
        try container.encodeIfPresent(bundleId, forKey: .bundleId)
        try container.encodeIfPresent(windowTitle, forKey: .windowTitle)
        try container.encodeIfPresent(open, forKey: .open)
        if blocked == true {
            try container.encode(true, forKey: .blocked)
        }
    }
}

struct PortableDisplaySlice: Codable, Equatable, Hashable, Sendable {
    var display: DisplayRole
    var zones: [PortableZone]
}

/// Clean, human-readable shareable workspace document (`.coffer.json`).
struct PortableLayoutDocument: Codable, Equatable, Hashable, Sendable {
    var name: String
    var display: DisplayRole?
    var setupDisplays: PortableSetupDisplays?
    var shortcut: String?
    var gap: Double?
    var softFocus: Bool?
    var screenBlocking: ScreenBlockingSettings?
    var schedule: FocusScheduleRule?
    var zones: [PortableZone]
    var extraDisplays: [PortableDisplaySlice]?

    init(
        name: String,
        display: DisplayRole? = nil,
        setupDisplays: PortableSetupDisplays? = nil,
        shortcut: String? = nil,
        gap: Double? = nil,
        softFocus: Bool? = nil,
        screenBlocking: ScreenBlockingSettings? = nil,
        schedule: FocusScheduleRule? = nil,
        zones: [PortableZone],
        extraDisplays: [PortableDisplaySlice]? = nil
    ) {
        self.name = name
        self.display = display
        self.setupDisplays = setupDisplays
        self.shortcut = shortcut
        self.gap = gap
        self.softFocus = softFocus
        self.screenBlocking = screenBlocking
        self.schedule = schedule
        self.zones = zones
        self.extraDisplays = extraDisplays
    }

    init(from layout: SavedLayout) {
        self.name = layout.name
        self.display = layout.targetDisplay.role ?? .main

        let regRole = layout.setupDisplays?.regularDisplay?.role
        let workRole = layout.setupDisplays?.workDisplay?.role
        if regRole != workRole && (regRole != nil || workRole != nil) {
            self.setupDisplays = PortableSetupDisplays(regular: regRole, work: workRole)
        } else {
            self.setupDisplays = nil
        }

        self.shortcut = layout.shortcut?.chord
        let gapValue = layout.windowGapPoints ?? 0
        self.gap = gapValue > 0 ? gapValue : nil
        self.softFocus = layout.softFocus

        if let sb = layout.screenBlocking,
           sb.blockOtherDisplays || abs(sb.shieldOpacity - 0.94) > 1e-6 {
            self.screenBlocking = sb
        } else {
            self.screenBlocking = nil
        }

        if let rule = layout.focusSchedule,
           rule.startHour != nil || rule.endHour != nil || rule.preferredSetupProfile != nil {
            self.schedule = rule
        } else {
            self.schedule = nil
        }

        self.zones = Self.makePortableZones(zones: layout.zones, assignments: layout.assignments)

        if let slices = layout.secondaryScreenSlices, !slices.isEmpty {
            self.extraDisplays = slices.map { slice in
                PortableDisplaySlice(
                    display: slice.display.role ?? .right(1),
                    zones: Self.makePortableZones(zones: slice.zones, assignments: slice.assignments)
                )
            }
        } else {
            self.extraDisplays = nil
        }
    }

    private static func makePortableZones(zones: [LayoutZone], assignments: [AppAssignment]) -> [PortableZone] {
        let assignmentsByZoneID = Dictionary(grouping: assignments, by: \.zoneID).compactMapValues(\.first)
        return zones.sorted { $0.order < $1.order }.map { zone in
            let assigned = assignmentsByZoneID[zone.id]
            return PortableZone(
                label: zone.label,
                rect: zone.rect,
                app: assigned?.app.displayName,
                bundleId: assigned?.app.bundleIdentifier,
                windowTitle: assigned?.windowTitleHint,
                open: assigned?.launchTarget,
                blocked: zone.isScreenBlocked ? true : nil
            )
        }
    }

    func toSavedLayout(id: String, now: Date = Date()) -> SavedLayout {
        let baseDisplay = DisplayReference.portable(role: display ?? .main)
        let setupTargets: SetupDisplayTargets? = setupDisplays.map { targets in
            SetupDisplayTargets(
                regularDisplay: targets.regular.map { DisplayReference.portable(role: $0) },
                workDisplay: targets.work.map { DisplayReference.portable(role: $0) }
            )
        }

        let (builtZones, builtAssignments) = Self.reconstructZonesAndAssignments(from: zones)
        let slices: [DisplayScreenSlice]? = extraDisplays?.map { slice in
            let (sliceZones, sliceAssignments) = Self.reconstructZonesAndAssignments(from: slice.zones)
            return DisplayScreenSlice(
                display: DisplayReference.portable(role: slice.display),
                zones: sliceZones,
                assignments: sliceAssignments
            )
        }

        return SavedLayout(
            schemaVersion: CofferSchema.currentVersion,
            id: id,
            name: name,
            targetDisplay: baseDisplay,
            rememberedDisplayFallback: nil,
            setupDisplays: setupTargets,
            screenBlocking: screenBlocking,
            windowGapPoints: gap,
            secondaryScreenSlices: slices,
            focusSchedule: schedule,
            zones: builtZones,
            assignments: builtAssignments,
            shortcut: shortcut.map { KeyboardShortcutBinding(chord: $0) },
            softFocus: softFocus,
            createdAt: now,
            updatedAt: now
        )
    }

    private static func reconstructZonesAndAssignments(from portableZones: [PortableZone]) -> ([LayoutZone], [AppAssignment]) {
        var zones: [LayoutZone] = []
        var assignments: [AppAssignment] = []
        for (idx, item) in portableZones.enumerated() {
            let zoneID = "zone-\(idx + 1)"
            let trimmedLabel = item.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let zoneLabel = trimmedLabel.isEmpty ? "Zone \(idx + 1)" : trimmedLabel
            zones.append(
                LayoutZone(
                    id: zoneID,
                    label: zoneLabel,
                    order: idx,
                    rect: item.rect,
                    isScreenBlocked: item.blocked ?? false
                )
            )
            let trimmedApp = item.app?.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedBundle = item.bundleId?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedBundleID: String?
            if let trimmedBundle, !trimmedBundle.isEmpty {
                resolvedBundleID = trimmedBundle
            } else if let trimmedApp, !trimmedApp.isEmpty {
                resolvedBundleID = resolveBundleIdentifier(forAppName: trimmedApp)
            } else {
                resolvedBundleID = nil
            }
            if let bundleID = resolvedBundleID {
                let fallbackName = bundleID.split(separator: ".").last.map(String.init) ?? bundleID
                let displayName = (trimmedApp?.isEmpty == false) ? trimmedApp! : fallbackName
                assignments.append(
                    AppAssignment(
                        zoneID: zoneID,
                        app: AssignedApp(bundleIdentifier: bundleID, displayName: displayName),
                        windowTitleHint: item.windowTitle,
                        launchTarget: item.open
                    )
                )
            }
        }
        return (zones, assignments)
    }

    private static func resolveBundleIdentifier(forAppName name: String) -> String? {
        let fileName = name.hasSuffix(".app") ? name : "\(name).app"
        for folder in ["/Applications", "/System/Applications", "/System/Applications/Utilities"] {
            let path = (folder as NSString).appendingPathComponent(fileName)
            if let bundleID = Bundle(path: path)?.bundleIdentifier, !bundleID.isEmpty {
                return bundleID
            }
        }
        return nil
    }
}
