import AppKit
import CryptoKit
import Darwin
import Foundation
import Security

/// One-click update: download the release's disk image, check it is the same signed app,
/// swap it in and reopen. Nothing is replaced until the new copy has passed every check.
enum AppUpdateError: LocalizedError, Equatable {
    case cannotInstallHere(String)
    case downloadFailed(String)
    case checksumMismatch
    case mountFailed(String)
    case appNotFound
    case verificationFailed(String)
    case handOffFailed(String)

    var errorDescription: String? {
        switch self {
        case .cannotInstallHere(let reason):
            return reason
        case .downloadFailed(let detail):
            return "The download failed. \(detail)"
        case .checksumMismatch:
            return "The download did not match the published checksum, so it was discarded."
        case .mountFailed(let detail):
            return "Could not open the downloaded disk image. \(detail)"
        case .appNotFound:
            return "The disk image did not contain Coffer."
        case .verificationFailed(let detail):
            return "The downloaded app failed a safety check, so it was not installed. \(detail)"
        case .handOffFailed(let detail):
            return "Could not start the installer. \(detail)"
        }
    }
}

enum AppUpdatePhase: Equatable {
    case idle
    case downloading
    case verifying
    case installing
    case failed(String)

    var isBusy: Bool {
        switch self {
        case .downloading, .verifying, .installing: return true
        case .idle, .failed: return false
        }
    }

    var statusText: String? {
        switch self {
        case .idle: return nil
        case .downloading: return "Downloading…"
        case .verifying: return "Checking the download…"
        case .installing: return "Installing and reopening…"
        case .failed(let message): return message
        }
    }
}

/// A verified copy of the new app, staged next to the one it will replace.
struct PreparedAppUpdate: Equatable {
    let stagedApp: URL
    let stagingFolder: URL
    let destination: URL
}

enum AppUpdateInstaller {
    static let appName = "Coffer.app"

    static var updateLogsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Coffer", isDirectory: true)
    }

    static var updateLogURL: URL {
        updateLogsDirectory.appendingPathComponent("update.log")
    }

    static var lastSwapErrorURL: URL {
        updateLogsDirectory.appendingPathComponent("last-update-error.txt")
    }

    static func consumeLastSwapError(from url: URL = lastSwapErrorURL) -> String? {
        let manager = FileManager.default
        guard manager.fileExists(atPath: url.path) else { return nil }
        let raw = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? manager.removeItem(at: url)
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: Where an update can be installed

    /// An update replaces the running copy in place, so that copy has to sit in an Applications
    /// folder we can write to. Disk images, Downloads and development builds fall back to the release page.
    static func installBlocker(
        bundleURL: URL,
        homePath: String,
        folderIsWritable: (String) -> Bool,
        bundleIsDeletable: (String) -> Bool = { _ in true }
    ) -> String? {
        let resolved = bundleURL.resolvingSymlinksInPath()
        let path = resolved.path
        if ApplicationsFolderMove.isDevelopmentBuild(path) {
            return "This is a development build, so it cannot update itself."
        }
        if !ApplicationsFolderMove.isInstalled(bundlePath: path, homePath: homePath) {
            return "Move Coffer to the Applications folder to update it from here."
        }
        let folder = resolved.deletingLastPathComponent().path
        if !folderIsWritable(folder) || !bundleIsDeletable(path) {
            return "Coffer cannot replace the copy in \(folder). Download the update instead."
        }
        return nil
    }

    static func installBlocker(bundleURL: URL = Bundle.main.bundleURL) -> String? {
        installBlocker(
            bundleURL: bundleURL,
            homePath: FileManager.default.homeDirectoryForCurrentUser.path,
            folderIsWritable: { FileManager.default.isWritableFile(atPath: $0) },
            bundleIsDeletable: { FileManager.default.isDeletableFile(atPath: $0) }
        )
    }

    // MARK: Checksum

    /// Reads the digest out of a `sha256sum`-style file: `<64 hex>  Coffer.dmg`, or just the digest.
    static func parseChecksum(_ text: String, fileName: String = "Coffer.dmg") -> String? {
        let hex = CharacterSet(charactersIn: "0123456789abcdefABCDEF")
        var bare: String?
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard let first = fields.first, first.count == 64,
                  first.unicodeScalars.allSatisfy({ hex.contains($0) }) else { continue }
            let digest = first.lowercased()
            if fields.count == 1 { bare = bare ?? digest; continue }
            let name = fields[1].trimmingCharacters(in: CharacterSet(charactersIn: "*"))
            if name == fileName || URL(fileURLWithPath: name).lastPathComponent == fileName { return digest }
        }
        return bare
    }

    static func sha256Hex(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Signature

    /// The new app must be Developer ID signed by the same team, with the same identifier, as the one running.
    static func designatedRequirement(teamID: String, bundleID: String) -> String {
        [
            "anchor apple generic",
            "identifier \"\(bundleID)\"",
            "certificate leaf[subject.OU] = \"\(teamID)\"",
            "certificate 1[field.1.2.840.113635.100.6.2.6] exists",
            "certificate leaf[field.1.2.840.113635.100.6.1.13] exists",
        ].joined(separator: " and ")
    }

    static func teamIdentifier(of code: SecStaticCode) -> String? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any] else { return nil }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }

    static func runningTeamIdentifier() -> String? {
        var running: SecCode?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(running, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        return teamIdentifier(of: staticCode)
    }

    static func verifySignature(of app: URL, teamID: String, bundleID: String) throws {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &staticCode) == errSecSuccess, let staticCode else {
            throw AppUpdateError.verificationFailed("The app could not be read.")
        }
        var requirement: SecRequirement?
        let text = designatedRequirement(teamID: teamID, bundleID: bundleID)
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else {
            throw AppUpdateError.verificationFailed("The signing requirement was invalid.")
        }
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        var failure: Unmanaged<CFError>?
        let status = SecStaticCodeCheckValidityWithErrors(staticCode, flags, requirement, &failure)
        guard status == errSecSuccess else {
            let detail = (failure?.takeRetainedValue() as Error?)?.localizedDescription ?? "Status \(status)."
            throw AppUpdateError.verificationFailed("It is not signed by the same developer as this copy. \(detail)")
        }
    }

    static func verifyNotarization(of app: URL) throws {
        let result = try run("/usr/sbin/spctl", ["--assess", "--type", "execute", app.path])
        guard result.status == 0 else {
            throw AppUpdateError.verificationFailed("macOS did not accept it as a notarized app.")
        }
    }

    static func bundleVersion(of app: URL) -> String? {
        Bundle(url: app)?.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    // MARK: Prepare (download, check, stage)

    /// Downloads and verifies the update and leaves the new app staged beside `bundleURL`.
    /// Throws without having touched the installed copy.
    static func prepare(
        update: AvailableReleaseUpdate,
        bundleURL: URL = Bundle.main.bundleURL,
        session: URLSession = .shared,
        onPhase: @escaping @MainActor (AppUpdatePhase) -> Void
    ) async throws -> PreparedAppUpdate {
        if let blocker = installBlocker(bundleURL: bundleURL) {
            throw AppUpdateError.cannotInstallHere(blocker)
        }
        guard let downloadURL = update.downloadURL else {
            throw AppUpdateError.cannotInstallHere("This release has no disk image to install.")
        }
        guard let teamID = runningTeamIdentifier(), let bundleID = Bundle.main.bundleIdentifier else {
            throw AppUpdateError.cannotInstallHere("This copy is not signed with a developer ID, so it cannot update itself.")
        }

        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("coffer-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        await onPhase(.downloading)
        let dmg = work.appendingPathComponent("Coffer.dmg")
        try await download(downloadURL, to: dmg, session: session)

        await onPhase(.verifying)
        if let checksumURL = update.checksumURL {
            let published = try await fetchText(checksumURL, session: session)
            guard let expected = parseChecksum(published, fileName: downloadURL.lastPathComponent) else {
                throw AppUpdateError.downloadFailed("The published checksum could not be read.")
            }
            guard try sha256Hex(of: dmg) == expected else { throw AppUpdateError.checksumMismatch }
        }

        return try await Task.detached(priority: .userInitiated) {
            try stage(dmg: dmg, work: work, update: update, bundleURL: bundleURL, teamID: teamID, bundleID: bundleID)
        }.value
    }

    private static func stage(
        dmg: URL,
        work: URL,
        update: AvailableReleaseUpdate,
        bundleURL: URL,
        teamID: String,
        bundleID: String
    ) throws -> PreparedAppUpdate {
        let manager = FileManager.default
        let mount = work.appendingPathComponent("mount", isDirectory: true)
        try manager.createDirectory(at: mount, withIntermediateDirectories: true)

        let attach = try run("/usr/bin/hdiutil", [
            "attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, dmg.path,
        ])
        guard attach.status == 0 else { throw AppUpdateError.mountFailed(attach.output) }
        defer { _ = try? run("/usr/bin/hdiutil", ["detach", "-force", mount.path]) }

        let mountedApp = mount.appendingPathComponent(appName, isDirectory: true)
        guard manager.fileExists(atPath: mountedApp.path) else { throw AppUpdateError.appNotFound }

        let destination = bundleURL.resolvingSymlinksInPath()
        let stagingFolder = destination.deletingLastPathComponent()
            .appendingPathComponent(".coffer-update-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(
            at: stagingFolder,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let staged = stagingFolder.appendingPathComponent(appName, isDirectory: true)

        do {
            let copy = try run("/usr/bin/ditto", [mountedApp.path, staged.path])
            guard copy.status == 0 else { throw AppUpdateError.mountFailed(copy.output) }

            try verifySignature(of: staged, teamID: teamID, bundleID: bundleID)
            try verifyNotarization(of: staged)
            guard let version = bundleVersion(of: staged), version == update.version else {
                throw AppUpdateError.verificationFailed("It is not version \(update.version).")
            }
            guard ReleaseUpdateChecker.isNewerVersion(version, than: ReleaseUpdateChecker.currentAppVersion()) else {
                throw AppUpdateError.verificationFailed("It is not newer than this copy.")
            }
        } catch {
            try? manager.removeItem(at: stagingFolder)
            throw error
        }
        return PreparedAppUpdate(stagedApp: staged, stagingFolder: stagingFolder, destination: destination)
    }

    // MARK: Hand off

    /// Waits for `pid` to exit, swaps the staged app in, and reopens Coffer. If the swap fails the
    /// old copy is put back, so the user is never left without an app.
    static let swapScript = """
    #!/bin/sh
    trap '' HUP
    pid="$1"; new="$2"; dest="$3"; stage="$4"; opener="${5:-/usr/bin/open}"; errfile="${6:-}"
    backup="$stage/previous.app"
    log() { printf '%s %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$*"; }
    record_error() {
      log "ERROR: $*"
      if [ -n "$errfile" ]; then
        printf '%s\n' "$*" > "$errfile"
      fi
    }
    reopen() {
      if ! "$opener" -n "$dest"; then
        sleep 0.5
        if ! "$opener" -n "$dest"; then
          log "ERROR: Could not reopen $dest via $opener"
          return 1
        fi
      fi
      return 0
    }
    if [ -n "$errfile" ]; then
      rm -f "$errfile"
    fi
    i=0
    while kill -0 "$pid" 2>/dev/null; do
      i=$((i+1))
      if [ "$i" -gt 300 ]; then
        record_error "Timed out waiting for Coffer ($pid) to exit."
        rm -rf "$stage"
        exit 1
      fi
      sleep 0.1
    done
    if ! err="$(mv "$dest" "$backup" 2>&1)"; then
      record_error "Could not replace the previous Coffer copy: ${err:-move failed}"
      rm -rf "$stage"
      reopen
      exit 1
    fi
    if err="$(mv "$new" "$dest" 2>&1)"; then
      /usr/bin/xattr -dr com.apple.quarantine "$dest" 2>/dev/null || true
      if [ -n "$errfile" ]; then
        rm -f "$errfile"
      fi
      log "Replaced $dest"
      reopen
    else
      record_error "Could not move the new Coffer copy into place: ${err:-move failed}"
      mv "$backup" "$dest" 2>/dev/null || true
      reopen
      rm -rf "$stage"
      exit 1
    fi
    rm -rf "$stage"
    """

    static func launchSwap(
        for prepared: PreparedAppUpdate,
        processID: Int32 = ProcessInfo.processInfo.processIdentifier,
        opener: String = "/usr/bin/open",
        logURL: URL = updateLogURL,
        errorFileURL: URL? = lastSwapErrorURL
    ) throws {
        let manager = FileManager.default
        let script = prepared.stagingFolder.appendingPathComponent("swap.sh")
        do {
            try swapScript.write(to: script, atomically: true, encoding: .utf8)
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)

            let logDir = logURL.deletingLastPathComponent()
            try manager.createDirectory(
                at: logDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            if let errorDir = errorFileURL?.deletingLastPathComponent(), errorDir != logDir {
                try manager.createDirectory(
                    at: errorDir,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
            }

            try spawnDetachedSwap(
                arguments: [
                    "/bin/sh",
                    script.path,
                    String(processID),
                    prepared.stagedApp.path,
                    prepared.destination.path,
                    prepared.stagingFolder.path,
                    opener,
                    errorFileURL?.path ?? "",
                ],
                logURL: logURL
            )
        } catch {
            try? manager.removeItem(at: prepared.stagingFolder)
            throw AppUpdateError.handOffFailed(error.localizedDescription)
        }
    }

    private static func spawnDetachedSwap(arguments: [String], logURL: URL) throws {
        var attr: posix_spawnattr_t?
        let attrInit = posix_spawnattr_init(&attr)
        guard attrInit == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(attrInit), userInfo: [
                NSLocalizedDescriptionKey: String(cString: strerror(attrInit)),
            ])
        }
        defer { posix_spawnattr_destroy(&attr) }

        let flags = Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT)
        let setFlags = posix_spawnattr_setflags(&attr, flags)
        guard setFlags == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(setFlags), userInfo: [
                NSLocalizedDescriptionKey: String(cString: strerror(setFlags)),
            ])
        }

        var fileActions: posix_spawn_file_actions_t?
        let faInit = posix_spawn_file_actions_init(&fileActions)
        guard faInit == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(faInit), userInfo: [
                NSLocalizedDescriptionKey: String(cString: strerror(faInit)),
            ])
        }
        defer { posix_spawn_file_actions_destroy(&fileActions) }

        let openIn = posix_spawn_file_actions_addopen(&fileActions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        guard openIn == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(openIn), userInfo: [
                NSLocalizedDescriptionKey: String(cString: strerror(openIn)),
            ])
        }
        let openOut = posix_spawn_file_actions_addopen(
            &fileActions,
            STDOUT_FILENO,
            logURL.path,
            O_WRONLY | O_CREAT | O_APPEND,
            0o600
        )
        guard openOut == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(openOut), userInfo: [
                NSLocalizedDescriptionKey: String(cString: strerror(openOut)),
            ])
        }
        let dupErr = posix_spawn_file_actions_adddup2(&fileActions, STDOUT_FILENO, STDERR_FILENO)
        guard dupErr == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(dupErr), userInfo: [
                NSLocalizedDescriptionKey: String(cString: strerror(dupErr)),
            ])
        }

        var cArgs: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
        defer {
            for ptr in cArgs { free(ptr) }
        }
        var cEnv: [UnsafeMutablePointer<CChar>?] = ProcessInfo.processInfo.environment.map {
            strdup("\($0.key)=\($0.value)")
        } + [nil]
        defer {
            for ptr in cEnv { free(ptr) }
        }

        var childPID: pid_t = 0
        let rc = posix_spawn(&childPID, "/bin/sh", &fileActions, &attr, &cArgs, &cEnv)
        guard rc == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(rc), userInfo: [
                NSLocalizedDescriptionKey: String(cString: strerror(rc)),
            ])
        }
    }

    // MARK: Plumbing

    private static func download(_ url: URL, to file: URL, session: URLSession) async throws {
        guard url.scheme?.lowercased() == "https" else {
            throw AppUpdateError.downloadFailed("The download address is not secure.")
        }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.setValue("Coffer/\(ReleaseUpdateChecker.currentAppVersion())", forHTTPHeaderField: "User-Agent")
        do {
            let (temporary, response) = try await session.download(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw AppUpdateError.downloadFailed("The server did not return the file.")
            }
            try FileManager.default.moveItem(at: temporary, to: file)
        } catch let error as AppUpdateError {
            throw error
        } catch {
            throw AppUpdateError.downloadFailed(error.localizedDescription)
        }
    }

    private static func fetchText(_ url: URL, session: URLSession) async throws -> String {
        guard url.scheme?.lowercased() == "https" else {
            throw AppUpdateError.downloadFailed("The checksum address is not secure.")
        }
        do {
            let (data, response) = try await session.data(for: URLRequest(url: url, timeoutInterval: 20))
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw AppUpdateError.downloadFailed("The checksum could not be fetched.")
            }
            return String(decoding: data, as: UTF8.self)
        } catch let error as AppUpdateError {
            throw error
        } catch {
            throw AppUpdateError.downloadFailed(error.localizedDescription)
        }
    }

    @discardableResult
    private static func run(_ tool: String, _ arguments: [String]) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
