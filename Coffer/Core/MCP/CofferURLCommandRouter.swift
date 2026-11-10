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

/// Parses and executes `coffer://` URL commands from the CLI (`scripts/coffer`), Raycast, Alfred, Stream Deck, or git hooks.
///
/// Supported URLs:
/// - `coffer://apply?name=tria&profile=work` (or `coffer://apply/tria`)
/// - `coffer://span?profile=work`
/// - `coffer://rotate`
/// - `coffer://snap?placement=leftHalf`
/// - `coffer://shield?active=true` (or `coffer://shield` to toggle)
/// - `coffer://undo`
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

        guard CofferCommandAuth.accepts(token: param(CofferCommandAuth.queryName)) else {
            return false
        }

        if let profileStr = param("profile"),
           let profile = SetupProfile(rawValue: profileStr.lowercased()) {
            appState.setActiveSetupProfile(profile)
        }

        switch command {
        case "apply":
            let pathName = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let targetName = param("name") ?? (pathName.isEmpty ? nil : pathName)
            let launchFlag = (param("launch")?.lowercased() == "true" || param("launch") == "1")
            if let targetName,
               let matched = appState.layouts.first(where: {
                   $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                       .caseInsensitiveCompare(targetName.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame ||
                   $0.id.caseInsensitiveCompare(targetName) == .orderedSame
               }) {
                appState.selectLayout(id: matched.id, forceDiscardUnsaved: true)
                _ = appState.applyLayoutImmediately(matched, launchMissingApps: launchFlag)
                return true
            }
            _ = appState.applyLayoutImmediately(launchMissingApps: launchFlag)
            return true

        case "span":
            _ = appState.applyAllScreensForActiveSetup()
            return true

        case "rotate":
            _ = appState.rotateActiveLayoutAndApply()
            return true

        case "snap":
            if let raw = param("placement") ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).nilIfEmpty,
               let placement = QuickPlacement(rawValue: raw) {
                _ = appState.performQuickPlacement(placement)
                return true
            }
            return false

        case "shield":
            if let activeStr = param("active")?.lowercased() {
                if activeStr == "true" || activeStr == "1" {
                    appState.activateScreenBlocking()
                } else {
                    appState.deactivateScreenBlocking()
                }
            } else {
                appState.toggleScreenBlocking()
            }
            return true

        case "focus":
            let rawMode = param("mode") ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let mode = FocusModeKind(rawValue: rawMode.lowercased()) ?? .none
            let autoApply: Bool = {
                guard let applyParam = param("apply")?.lowercased() else { return true }
                return applyParam == "true" || applyParam == "1"
            }()
            _ = appState.activateFocusMode(mode, autoApply: autoApply)
            return true

        case "undo":
            _ = appState.undoLastLayoutApplication()
            return true

        case "mcp":
            let action = (param("tool") ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
            if CofferFreeRoutes.handle(action: action, appState: appState, param: param) {
                return true
            }
            // The agent desk fails closed. A missing, expired, or unseated license never reaches the route.
            guard CofferLicenseVerifier.allowsAgentDesk() else { return false }
            return CofferAgentRoutes.handle(action: action, appState: appState, param: param)

        default:
            return false
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
