import Foundation

enum ShortcutValidationProblem: Equatable, LocalizedError, Sendable {
    case invalidFormat(String)
    case missingModifierKey(String)
    case reservedSystemShortcut(String, reason: String)
    case duplicateShortcut(String, existingOwner: String)

    var errorDescription: String? {
        switch self {
        case .invalidFormat(let chord):
            return "Shortcut '\(chord)' is not recognized. Use a format like 'opt+cmd+d' or 'ctrl+opt+1'."
        case .missingModifierKey(let chord):
            return "Shortcut '\(chord)' must include at least one modifier (cmd, opt, ctrl, or shift)."
        case .reservedSystemShortcut(let chord, let reason):
            return "Shortcut '\(chord)' conflicts with macOS (\(reason)). Choose another combination."
        case .duplicateShortcut(let chord, let owner):
            return "Shortcut '\(chord)' is already assigned to '\(owner)'."
        }
    }
}

/// Validates dotfiles-friendly shortcut chords (`opt+cmd+d`, `ctrl+opt+left`, etc.) and detects OS or duplicate conflicts.
enum ShortcutValidator {
    private static let allowedModifiers: Set<String> = ["cmd", "command", "opt", "option", "alt", "ctrl", "control", "shift"]

    private static let reservedChords: [String: String] = [
        "cmd+q": "Quit application",
        "cmd+w": "Close window",
        "cmd+m": "Minimize window",
        "cmd+h": "Hide application",
        "cmd+tab": "Application switcher",
        "cmd+space": "Spotlight search",
        "ctrl+cmd+q": "Lock screen",
        "opt+cmd+esc": "Force Quit",
    ]

    static func normalize(_ rawChord: String) -> String {
        let parts = rawChord
            .lowercased()
            .split(separator: "+")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var mods: [String] = []
        var keys: [String] = []

        for part in parts {
            switch part {
            case "command", "cmd", "⌘":
                if !mods.contains("cmd") { mods.append("cmd") }
            case "option", "opt", "alt", "⌥":
                if !mods.contains("opt") { mods.append("opt") }
            case "control", "ctrl", "⌃":
                if !mods.contains("ctrl") { mods.append("ctrl") }
            case "shift", "⇧":
                if !mods.contains("shift") { mods.append("shift") }
            default:
                keys.append(part)
            }
        }

        let canonicalOrder = ["ctrl", "opt", "shift", "cmd"]
        let sortedMods = canonicalOrder.filter { mods.contains($0) }
        return (sortedMods + keys).joined(separator: "+")
    }

    /// Formats a dotfiles chord (e.g. `opt+cmd+1`, `ctrl+opt+left`) as native macOS keycap glyphs (`⌥⌘1`, `⌃⌥←`).
    static func displaySymbolString(for rawChord: String) -> String {
        let normalized = normalize(rawChord)
        guard !normalized.isEmpty else { return "" }
        let tokens = normalized.split(separator: "+").map(String.init)
        return tokens.map { token in
            switch token {
            case "ctrl": return "⌃"
            case "opt": return "⌥"
            case "shift": return "⇧"
            case "cmd": return "⌘"
            case "left": return "←"
            case "right": return "→"
            case "up": return "↑"
            case "down": return "↓"
            case "return", "enter": return "↩"
            case "space": return "Space"
            case "tab": return "⇥"
            case "esc", "escape": return "⎋"
            case "delete", "backspace": return "⌫"
            case "minus": return "-"
            case "equal": return "="
            default: return token.uppercased()
            }
        }.joined()
    }

    static func validate(
        chord rawChord: String,
        ownerName: String,
        existingBindings: [(owner: String, chord: String)] = [],
        ignoreMatchingOwnerName: Bool = true
    ) -> ShortcutValidationProblem? {
        let trimmed = rawChord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let normalized = normalize(trimmed)
        let tokens = normalized.split(separator: "+").map(String.init)
        guard tokens.count >= 2 else {
            return .missingModifierKey(trimmed)
        }

        let modifierTokens = tokens.dropLast()
        let keyToken = tokens.last ?? ""

        guard !modifierTokens.isEmpty,
              modifierTokens.allSatisfy({ allowedModifiers.contains($0) }),
              !allowedModifiers.contains(keyToken),
              !keyToken.isEmpty else {
            return .invalidFormat(trimmed)
        }

        if let reason = reservedChords[normalized] {
            return .reservedSystemShortcut(normalized, reason: reason)
        }

        for binding in existingBindings where !(ignoreMatchingOwnerName && binding.owner == ownerName) {
            if normalize(binding.chord) == normalized {
                return .duplicateShortcut(normalized, existingOwner: binding.owner)
            }
        }

        return nil
    }
}
