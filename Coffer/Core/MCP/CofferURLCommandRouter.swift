import Foundation
import Security

/// Local anti-forgery token for `coffer://` commands.
/// A browser can open the scheme, but it cannot read `~/.config/coffer/mcp.token` (mode 0600).
enum CofferCommandAuth {
    static let queryName = "token"
    /// Tests point this at a temporary file. Production uses the home-directory file.
    static var tokenFileURLOverride: URL?

    static var tokenFileURL: URL {
        if let tokenFileURLOverride { return tokenFileURLOverride }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent(ProductIdentity.configDirectoryName, isDirectory: true)
            .appendingPathComponent("mcp.token", isDirectory: false)
    }

    @discardableResult
    static func ensureToken() -> String {
        let url = tokenFileURL
        let directory = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let existing = try? String(contentsOf: url, encoding: .utf8) {
            let trimmed = existing.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count >= 32 {
                tightenPermissions(at: url)
                return trimmed
            }
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let token: String
        if status == errSecSuccess {
            token = Data(bytes).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        } else {
            token = UUID().uuidString.replacingOccurrences(of: "-", with: "") + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        }
        try? token.write(to: url, atomically: true, encoding: .utf8)
        tightenPermissions(at: url)
        return token
    }

    static func accepts(token presented: String?) -> Bool {
        guard let presented else { return false }
        let offered = presented.trimmingCharacters(in: .whitespacesAndNewlines)
        guard offered.count >= 32 else { return false }
        let expected = ensureToken()
        let left = Array(offered.utf8)
        let right = Array(expected.utf8)
        guard left.count == right.count else { return false }
        var diff: UInt8 = 0
        for index in left.indices {
            diff |= left[index] ^ right[index]
        }
        return diff == 0
    }

    private static func tightenPermissions(at url: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

/// Copies the agent-desk MCP scripts next to `mcp.token` so Cursor can run a stable path.
enum CofferMCPAgentInstaller {
    static let scriptNames = ["coffer-mcp", "coffer-mcp-agent"]

    static var commandURL: URL {
        CofferCommandAuth.tokenFileURL
            .deletingLastPathComponent()
            .appendingPathComponent("coffer-mcp-agent", isDirectory: false)
    }

    static var commandPath: String { commandURL.path }

    static func installBundledScripts() {
        let directory = commandURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for name in scriptNames {
            guard let source = Bundle.main.url(forResource: name, withExtension: nil) else { continue }
            let destination = directory.appendingPathComponent(name, isDirectory: false)
            if FileManager.default.fileExists(atPath: destination.path) {
                try? FileManager.default.removeItem(at: destination)
            }
            try? FileManager.default.copyItem(at: source, to: destination)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
        }
    }
}

/// Tells the caller what a `coffer://` command did. `open -g` returns as soon as the URL is handed
/// to Coffer, so scripts pass `rid=<id>` and read `~/.config/coffer/command-results/<id>.json`
/// to learn whether the command worked. Receipts are owner-only and pruned after two minutes.
enum CofferCommandReceipt {
    static let maxAge: TimeInterval = 120

    static var directoryURL: URL {
        CofferCommandAuth.tokenFileURL
            .deletingLastPathComponent()
            .appendingPathComponent("command-results", isDirectory: true)
    }

    /// Accepts short ids of letters, digits and dashes so a caller cannot choose a path.
    static func sanitizedID(_ raw: String?) -> String? {
        guard let raw, (1...64).contains(raw.count),
              raw.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else {
            return nil
        }
        return raw
    }

    static func write(id: String, ok: Bool, message: String?, now: Date = Date()) {
        let fileManager = FileManager.default
        let directory = directoryURL
        do {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            prune(in: directory, now: now)
            var payload: [String: Any] = ["id": id, "ok": ok, "at": now.timeIntervalSince1970]
            if let message { payload["message"] = message }
            let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
            let file = directory.appendingPathComponent("\(id).json", isDirectory: false)
            try data.write(to: file, options: .atomic)
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            CofferLog.commands.error("Could not write command receipt: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func prune(in directory: URL, now: Date) {
        let fileManager = FileManager.default
        guard let files = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return }
        for file in files {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, now.timeIntervalSince(modified) > maxAge {
                try? fileManager.removeItem(at: file)
            }
        }
    }
}

/// Parses and executes `coffer://` URL commands from the CLI (`scripts/coffer`), Raycast, Alfred, Stream Deck, or git hooks.
///
/// Supported URLs:
/// - `coffer://apply?name=tria&profile=work` (or `coffer://apply/tria`)
/// - `coffer://span?profile=work`
/// - `coffer://rotate`
/// - `coffer://snap?placement=leftHalf`
/// - `coffer://shield?active=true` (or `coffer://shield` to toggle)
/// - `coffer://undo`
/// - `coffer://import?file=/absolute/path/to/workspace.coffer.json`
@MainActor
enum CofferURLCommandRouter {
    @discardableResult
    static func handle(_ url: URL, appState: AppState) -> Bool {
        guard url.scheme?.lowercased() == "coffer" else { return false }

        let command = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = components?.queryItems ?? []

        func param(_ key: String) -> String? {
            queryItems.first(where: { $0.name.caseInsensitiveCompare(key) == .orderedSame })?.value
        }
        let receiptID = CofferCommandReceipt.sanitizedID(param("rid"))

        guard CofferCommandAuth.accepts(token: param(CofferCommandAuth.queryName)) else {
            CofferLog.commands.error("Rejected coffer://\(command, privacy: .public): the command token is missing or wrong")
            if let receiptID {
                CofferCommandReceipt.write(
                    id: receiptID,
                    ok: false,
                    message: "Coffer rejected the command: the token is missing or wrong. Open Coffer once to recreate ~/.config/coffer/mcp.token."
                )
            }
            return false
        }

        let messageBefore = appState.selectedQuickActionMessage
        let ok = execute(command: command, url: url, appState: appState, param: param)
        CofferLog.commands.info("coffer://\(command, privacy: .public) finished ok=\(ok, privacy: .public)")
        if let receiptID {
            let after = appState.selectedQuickActionMessage
            // A failure repeats its reason even when the text matches the previous command's message.
            CofferCommandReceipt.write(id: receiptID, ok: ok, message: (after != messageBefore || !ok) ? after : nil)
        }
        return ok
    }

    private static func execute(
        command: String,
        url: URL,
        appState: AppState,
        param: (String) -> String?
    ) -> Bool {
        if let profileStr = param("profile"),
           let profile = SetupProfile(rawValue: profileStr.lowercased()) {
            appState.setActiveSetupProfile(profile)
        }

        let launchFlag = !(param("launch")?.lowercased() == "false" || param("launch") == "0")

        switch command {
        case "apply":
            let pathName = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let targetName = param("name") ?? (pathName.isEmpty ? nil : pathName)
            if let targetName,
               let matched = appState.layouts.first(where: {
                   $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                       .caseInsensitiveCompare(targetName.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame ||
                   $0.id.caseInsensitiveCompare(targetName) == .orderedSame
               }) {
                appState.selectLayout(id: matched.id, forceDiscardUnsaved: true)
                let report = appState.applyLayoutImmediately(matched, launchMissingApps: launchFlag)
                return report?.failedOutcomes.isEmpty == true
            }
            if let targetName {
                appState.noteQuickAction("No layout named '\(targetName)'.")
                return false
            }
            let report = appState.applyLayoutImmediately(launchMissingApps: launchFlag)
            return report?.failedOutcomes.isEmpty == true

        case "span":
            let report = appState.applyAllScreensForActiveSetup(launchMissingApps: launchFlag)
            return report?.failedOutcomes.isEmpty == true

        case "rotate":
            let report = appState.rotateActiveLayoutAndApply()
            return report?.failedOutcomes.isEmpty == true

        case "snap":
            if let raw = param("placement") ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).nilIfEmpty,
               let placement = QuickPlacement(rawValue: raw) {
                return appState.performQuickPlacement(placement).isSuccess
            }
            appState.noteQuickAction("Unknown placement.")
            return false

        case "shield":
            if let activeStr = param("active")?.lowercased() {
                if activeStr == "true" || activeStr == "1" {
                    return appState.activateScreenBlocking()
                } else {
                    appState.deactivateScreenBlocking()
                    return true
                }
            } else {
                if appState.isScreenBlockingActive {
                    appState.deactivateScreenBlocking()
                    return true
                } else {
                    return appState.activateScreenBlocking()
                }
            }

        case "undo":
            guard let report = appState.undoLastLayoutApplication() else {
                appState.noteQuickAction("Nothing to undo.")
                return false
            }
            return report.failedOutcomes.isEmpty

        case "import":
            guard let path = param("file"), path.hasPrefix("/") else {
                appState.noteQuickAction("Import needs an absolute file path.")
                return false
            }
            return appState.importLayout(from: URL(fileURLWithPath: path))

        case "mcp":
            let action = (param("tool") ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
            if CofferFreeRoutes.handle(action: action, appState: appState, param: param) {
                return true
            }
            // The agent desk routes are compiled in only by the CofferAgent scheme; see CofferAgentRouteStub.swift.
            return CofferAgentRoutes.handle(action: action, appState: appState, param: param)

        default:
            appState.noteQuickAction("Unknown command '\(command)'.")
            return false
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
