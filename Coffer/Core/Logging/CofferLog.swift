import Foundation
import os

/// Unified logging for Coffer. Read it live with:
///
///     log stream --predicate 'subsystem == "app.coffer.macos"' --level debug
///
/// Window titles and the command token never go in a log line. App names, layout names and
/// outcome text do, and are marked public so they are readable outside Xcode.
enum CofferLog {
    static let subsystem = Bundle.main.bundleIdentifier ?? "app.coffer.macos"

    /// Layout applies, quick placements and undo.
    static let apply = Logger(subsystem: subsystem, category: "apply")
    /// `~/.config/coffer` loads, saves and external edits.
    static let config = Logger(subsystem: subsystem, category: "config")
    /// `coffer://` commands and the MCP receipts.
    static let commands = Logger(subsystem: subsystem, category: "commands")
    /// Accessibility trust changes.
    static let permissions = Logger(subsystem: subsystem, category: "permissions")
    /// Global hotkeys.
    static let hotkeys = Logger(subsystem: subsystem, category: "hotkeys")
    /// Lightweight GitHub release update checks.
    static let updates = Logger(subsystem: subsystem, category: "updates")
}
