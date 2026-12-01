import AppKit
import Darwin

/// Offers to move a copy that is open from a disk image, Downloads, or anywhere
/// other than the Applications folder. Development builds are left where they are.
enum ApplicationsFolderMove {
    static let declinedDefaultsKey = "declinedMoveToApplications"

    static func shouldOfferMove(
        bundlePath: String,
        homePath: String,
        userDeclined: Bool,
        debuggerAttached: Bool
    ) -> Bool {
        if userDeclined || debuggerAttached { return false }
        if isDevelopmentBuild(bundlePath) { return false }
        return !isInstalled(bundlePath: bundlePath, homePath: homePath)
    }

    static func isInstalled(bundlePath: String, homePath: String) -> Bool {
        let parent = URL(fileURLWithPath: bundlePath)
            .resolvingSymlinksInPath()
            .deletingLastPathComponent()
            .path
        let userApplications = URL(fileURLWithPath: homePath)
            .appendingPathComponent("Applications", isDirectory: true)
            .resolvingSymlinksInPath()
            .path
        return parent == "/Applications" || parent == userApplications
    }

    static func isDevelopmentBuild(_ bundlePath: String) -> Bool {
        let markers = ["/DerivedData/", "/Build/Products/", "/.build/"]
        return markers.contains { bundlePath.contains($0) }
    }

    static func canTrashSource(_ source: URL) -> Bool {
        let path = source.resolvingSymlinksInPath().path
        if path.contains("/AppTranslocation/") || path.hasPrefix("/Volumes/") {
            return false
        }
        return FileManager.default.isDeletableFile(atPath: source.path)
    }

    @MainActor
    static func offerIfNeeded() {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        let source = Bundle.main.bundleURL
        let declined = UserDefaults.standard.bool(forKey: declinedDefaultsKey)
        guard shouldOfferMove(
            bundlePath: source.path,
            homePath: FileManager.default.homeDirectoryForCurrentUser.path,
            userDeclined: declined,
            debuggerAttached: isDebuggerAttached()
        ) else { return }

        let destination = preferredDestination()
        let alert = NSAlert()
        alert.messageText = "Move \(ProductIdentity.displayName) to Applications?"
        var detail = "\(ProductIdentity.displayName) will move this copy into the Applications folder and open it from there."
        if FileManager.default.fileExists(atPath: destination.path) {
            detail += " The copy already there is replaced."
        }
        alert.informativeText = detail
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else {
            UserDefaults.standard.set(true, forKey: declinedDefaultsKey)
            return
        }

        do {
            try installBundle(from: source, to: destination)
            relaunch(at: destination, trashing: source)
        } catch {
            let failure = NSAlert()
            failure.messageText = "Could not move \(ProductIdentity.displayName)"
            failure.informativeText = error.localizedDescription
            failure.runModal()
        }
    }

    static func preferredDestination(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        let name = Bundle.main.bundleURL.lastPathComponent
        let systemFolder = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if FileManager.default.isWritableFile(atPath: systemFolder.path) {
            return systemFolder.appendingPathComponent(name, isDirectory: true)
        }
        return home
            .appendingPathComponent("Applications", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
    }

    static func installBundle(from source: URL, to destination: URL) throws {
        let manager = FileManager.default
        let folder = destination.deletingLastPathComponent()
        if !manager.fileExists(atPath: folder.path) {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        if manager.fileExists(atPath: destination.path) {
            try manager.removeItem(at: destination)
        }
        try manager.copyItem(at: source, to: destination)
        let quarantine = Process()
        quarantine.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        quarantine.arguments = ["-dr", "com.apple.quarantine", destination.path]
        if (try? quarantine.run()) != nil {
            quarantine.waitUntilExit()
        }
    }

    @MainActor
    static func relaunch(at destination: URL, trashing source: URL) {
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-n", destination.path]
        do {
            try open.run()
        } catch {
            let failure = NSAlert()
            failure.messageText = "Could not open the Applications copy"
            failure.informativeText = error.localizedDescription
            failure.runModal()
            return
        }
        if canTrashSource(source) {
            try? FileManager.default.trashItem(at: source, resultingItemURL: nil)
        }
        NSApp.terminate(nil)
    }

    static func isDebuggerAttached() -> Bool {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        let status = sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0)
        guard status == 0 else { return false }
        return (info.kp_proc.p_flag & P_TRACED) != 0
    }
}
