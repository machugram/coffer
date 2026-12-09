import Carbon
import Foundation

/// Carbon virtual-key spec for a normalized chord such as `opt+cmd+d`.
struct CarbonHotKeySpec: Equatable, Sendable {
    var keyCode: UInt32
    var modifiers: UInt32
}

/// Maps dotfiles chords onto the modifier bits and virtual key codes `RegisterEventHotKey` expects.
enum HotkeyChordParser {
    /// HIToolbox `cmdKey` / `shiftKey` / `optionKey` / `controlKey`.
    static let command: UInt32 = 1 << 8
    static let shift: UInt32 = 1 << 9
    static let option: UInt32 = 1 << 11
    static let control: UInt32 = 1 << 12

    static func spec(for rawChord: String) -> CarbonHotKeySpec? {
        let normalized = ShortcutValidator.normalize(rawChord)
        let tokens = normalized.split(separator: "+").map(String.init)
        guard let key = tokens.last, !key.isEmpty, tokens.count >= 2 else { return nil }
        guard let keyCode = keyCodes[key] else { return nil }

        var modifiers: UInt32 = 0
        for token in tokens.dropLast() {
            switch token {
            case "cmd": modifiers |= command
            case "shift": modifiers |= shift
            case "opt": modifiers |= option
            case "ctrl": modifiers |= control
            default: return nil
            }
        }
        guard modifiers != 0 else { return nil }
        return CarbonHotKeySpec(keyCode: keyCode, modifiers: modifiers)
    }

    /// ANSI virtual key codes from HIToolbox `Events.h`. These are not alphabetical.
    private static let keyCodes: [String: UInt32] = [
        "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06, "x": 0x07,
        "c": 0x08, "v": 0x09, "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10,
        "t": 0x11, "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17, "9": 0x19,
        "7": 0x1A, "8": 0x1C, "0": 0x1D, "o": 0x1F, "u": 0x20, "i": 0x22, "p": 0x23, "l": 0x25,
        "j": 0x26, "k": 0x28, "n": 0x2D, "m": 0x2E,
        "space": 0x31, "return": 0x24, "enter": 0x24, "tab": 0x30, "esc": 0x35, "escape": 0x35,
        "delete": 0x33, "backspace": 0x33,
        "left": 0x7B, "right": 0x7C, "down": 0x7D, "up": 0x7E,
        "f1": 0x7A, "f2": 0x78, "f3": 0x63, "f4": 0x76, "f5": 0x60, "f6": 0x61,
        "f7": 0x62, "f8": 0x64, "f9": 0x65, "f10": 0x6D, "f11": 0x67, "f12": 0x6F,
        "-": 0x1B, "minus": 0x1B, "=": 0x18, "equal": 0x18,
        ",": 0x2B, ".": 0x2F, "/": 0x2C, ";": 0x29, "'": 0x27,
        "[": 0x21, "]": 0x1E, "\\": 0x2A, "`": 0x32,
    ]
}

/// The global chords Coffer registers with Carbon. Later duplicates of an earlier chord are dropped.
enum GlobalHotkeyPlan {
    static let signature: OSType = 0x436F6672 // 'Cofr'

    enum Kind: Equatable, Sendable {
        case toggleEditor
        case undo
        case toggleScreenBlocking
        case snap(QuickPlacement)
        case applyLayout(String)
    }

    struct Item: Equatable, Sendable {
        var id: UInt32
        var chord: String
        var kind: Kind
    }

    static func items(for library: CofferLibrarySnapshot) -> [Item] {
        let shortcuts = library.config.shortcuts
        var planned: [Item] = [
            Item(id: 1, chord: shortcuts.toggleEditor.chord, kind: .toggleEditor),
            Item(id: 2, chord: shortcuts.resolvedUndoChord, kind: .undo),
            Item(id: 3, chord: shortcuts.resolvedScreenBlockChord, kind: .toggleScreenBlocking),
        ]
        for (index, placement) in QuickPlacement.allCases.enumerated() {
            planned.append(Item(id: UInt32(10 + index), chord: placement.chord, kind: .snap(placement)))
        }
        for (index, layout) in library.layouts.enumerated() {
            guard let chord = layout.shortcut?.chord.trimmingCharacters(in: .whitespacesAndNewlines),
                  !chord.isEmpty else { continue }
            planned.append(Item(id: UInt32(1000 + index), chord: chord, kind: .applyLayout(layout.id)))
        }

        var seen = Set<String>()
        return planned.filter { item in
            let key = ShortcutValidator.normalize(item.chord)
            guard !key.isEmpty, seen.insert(key).inserted else { return false }
            return true
        }
    }
}

/// Registers `RegisterEventHotKey` chords so they fire while Coffer is in the background.
@MainActor
final class GlobalHotkeyCenter {
    nonisolated(unsafe) private var eventHandler: EventHandlerRef?
    nonisolated(unsafe) private var hotKeyRefs: [EventHotKeyRef] = []
    private var actions: [UInt32: GlobalHotkeyPlan.Kind] = [:]
    private var perform: ((GlobalHotkeyPlan.Kind) -> Void)?

    deinit {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
    }

    /// Installs the current plan. Returns human-readable chords that Carbon rejected.
    @discardableResult
    func register(
        _ items: [GlobalHotkeyPlan.Item],
        perform: @escaping (GlobalHotkeyPlan.Kind) -> Void
    ) -> [String] {
        self.perform = perform
        unregisterHotKeys()
        installHandlerIfNeeded()

        var failures: [String] = []
        for item in items {
            guard let spec = HotkeyChordParser.spec(for: item.chord) else {
                failures.append(item.chord)
                continue
            }
            let hotKeyID = EventHotKeyID(signature: GlobalHotkeyPlan.signature, id: item.id)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                spec.keyCode,
                spec.modifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                hotKeyRefs.append(ref)
                actions[item.id] = item.kind
            } else {
                failures.append("\(item.chord) (OSStatus \(status))")
            }
        }
        return failures
    }

    private func unregisterHotKeys() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        actions.removeAll()
    }

    private func installHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return status }
                let center = Unmanaged<GlobalHotkeyCenter>.fromOpaque(userData).takeUnretainedValue()
                let id = hotKeyID.id
                Task { @MainActor in
                    center.deliver(id)
                }
                return noErr
            },
            1,
            &spec,
            userData,
            &eventHandler
        )
    }

    private func deliver(_ id: UInt32) {
        guard let kind = actions[id] else { return }
        perform?(kind)
    }
}
