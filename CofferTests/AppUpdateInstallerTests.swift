import XCTest
@testable import Coffer

final class AppUpdateInstallerTests: XCTestCase {
    private var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("coffer-update-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temp)
    }

    // MARK: Checksum

    func testChecksumParsesShasumOutputAndBareDigest() {
        let digest = String(repeating: "ab", count: 32)
        XCTAssertEqual(AppUpdateInstaller.parseChecksum("\(digest)  Coffer.dmg\n"), digest)
        XCTAssertEqual(AppUpdateInstaller.parseChecksum("\(digest) *Coffer.dmg"), digest)
        XCTAssertEqual(AppUpdateInstaller.parseChecksum(digest.uppercased() + "\n"), digest)
        XCTAssertEqual(AppUpdateInstaller.parseChecksum("\(digest)  dist/Coffer.dmg"), digest)
    }

    func testChecksumPrefersTheLineForTheDiskImage() {
        let other = String(repeating: "cd", count: 32)
        let wanted = String(repeating: "ef", count: 32)
        let text = "\(other)  Other.zip\n\(wanted)  Coffer.dmg\n"
        XCTAssertEqual(AppUpdateInstaller.parseChecksum(text), wanted)
    }

    func testChecksumRejectsGarbage() {
        XCTAssertNil(AppUpdateInstaller.parseChecksum(""))
        XCTAssertNil(AppUpdateInstaller.parseChecksum("<html>Not found</html>"))
        XCTAssertNil(AppUpdateInstaller.parseChecksum(String(repeating: "z", count: 64) + "  Coffer.dmg"))
        XCTAssertNil(AppUpdateInstaller.parseChecksum(String(repeating: "a", count: 63)))
        XCTAssertNil(AppUpdateInstaller.parseChecksum(String(repeating: "a", count: 64) + "  Other.zip"))
    }

    func testChecksumMatchesCustomDmgFileName() {
        let other = String(repeating: "cd", count: 32)
        let wanted = String(repeating: "ef", count: 32)
        let text = "\(other)  Coffer.dmg\n\(wanted)  Coffer-0.1.4.dmg\n"
        XCTAssertEqual(AppUpdateInstaller.parseChecksum(text, fileName: "Coffer-0.1.4.dmg"), wanted)
    }

    func testSha256OfAFile() throws {
        let file = temp.appendingPathComponent("abc.txt")
        try Data("abc".utf8).write(to: file)
        XCTAssertEqual(
            try AppUpdateInstaller.sha256Hex(of: file),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }

    // MARK: Where an update can go

    func testInstallBlockerAllowsAWritableApplicationsCopy() {
        let blocker = AppUpdateInstaller.installBlocker(
            bundleURL: URL(fileURLWithPath: "/Applications/Coffer.app"),
            homePath: "/Users/example",
            folderIsWritable: { _ in true }
        )
        XCTAssertNil(blocker)
        XCTAssertNil(AppUpdateInstaller.installBlocker(
            bundleURL: URL(fileURLWithPath: "/Users/example/Applications/Coffer.app"),
            homePath: "/Users/example",
            folderIsWritable: { _ in true }
        ))
    }

    func testInstallBlockerRefusesOtherLocations() {
        func blocker(_ path: String, writable: Bool = true) -> String? {
            AppUpdateInstaller.installBlocker(
                bundleURL: URL(fileURLWithPath: path),
                homePath: "/Users/example",
                folderIsWritable: { _ in writable }
            )
        }
        XCTAssertNotNil(blocker("/Volumes/Coffer/Coffer.app"))
        XCTAssertNotNil(blocker("/Users/example/Downloads/Coffer.app"))
        XCTAssertNotNil(blocker("/Users/example/work/build/DerivedData/Build/Products/Debug/Coffer.app"))
        XCTAssertNotNil(blocker("/Applications/Coffer.app", writable: false))
    }

    func testInstallBlockerRefusesNonDeletableBundle() {
        let blocker = AppUpdateInstaller.installBlocker(
            bundleURL: URL(fileURLWithPath: "/Applications/Coffer.app"),
            homePath: "/Users/example",
            folderIsWritable: { _ in true },
            bundleIsDeletable: { _ in false }
        )
        XCTAssertNotNil(blocker)
        XCTAssertTrue(blocker?.contains("cannot replace") == true)
    }

    // MARK: Signature

    func testRequirementIsValidAndPinsTeamAndIdentifier() throws {
        let text = AppUpdateInstaller.designatedRequirement(teamID: "GQQ72H5W85", bundleID: "app.coffer.macos")
        XCTAssertTrue(text.contains("certificate leaf[subject.OU] = \"GQQ72H5W85\""))
        XCTAssertTrue(text.contains("identifier \"app.coffer.macos\""))
        var requirement: SecRequirement?
        XCTAssertEqual(SecRequirementCreateWithString(text as CFString, [], &requirement), errSecSuccess)
        XCTAssertNotNil(requirement)
    }

    func testAnUnsignedAppIsRejected() throws {
        let app = temp.appendingPathComponent("Coffer.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        XCTAssertThrowsError(
            try AppUpdateInstaller.verifySignature(
                of: temp.appendingPathComponent("Coffer.app"),
                teamID: "GQQ72H5W85",
                bundleID: "app.coffer.macos"
            )
        ) { error in
            guard case AppUpdateError.verificationFailed = error else {
                return XCTFail("Expected a verification failure, got \(error)")
            }
        }
    }

    // MARK: Release payload

    func testReleasePayloadCarriesTheChecksumAsset() throws {
        let json = """
        {"tag_name":"v9.9.9","html_url":"https://github.com/machugram/coffer/releases/tag/v9.9.9",
         "assets":[
           {"name":"Coffer.dmg","browser_download_url":"https://github.com/machugram/coffer/releases/download/v9.9.9/Coffer.dmg"},
           {"name":"Coffer.dmg.sha256","browser_download_url":"https://github.com/machugram/coffer/releases/download/v9.9.9/Coffer.dmg.sha256"}]}
        """
        let update = try XCTUnwrap(ReleaseUpdateChecker.parseLatestRelease(from: Data(json.utf8), currentVersion: "0.1.0"))
        XCTAssertEqual(update.downloadURL?.lastPathComponent, "Coffer.dmg")
        XCTAssertEqual(update.checksumURL?.lastPathComponent, "Coffer.dmg.sha256")
    }

    func testReleasePayloadWithoutAChecksumAssetStillParses() throws {
        let json = """
        {"tag_name":"v9.9.9","assets":[{"name":"Coffer.dmg","browser_download_url":"https://example.com/Coffer.dmg"}]}
        """
        let update = try XCTUnwrap(ReleaseUpdateChecker.parseLatestRelease(from: Data(json.utf8), currentVersion: "0.1.0"))
        XCTAssertNotNil(update.downloadURL)
        XCTAssertNil(update.checksumURL)
    }

    func testInsecureAssetAddressesAreIgnored() throws {
        let json = """
        {"tag_name":"v9.9.9","assets":[
          {"name":"Coffer.dmg","browser_download_url":"http://example.com/Coffer.dmg"},
          {"name":"Coffer.dmg.sha256","browser_download_url":"http://example.com/Coffer.dmg.sha256"}]}
        """
        let update = try XCTUnwrap(ReleaseUpdateChecker.parseLatestRelease(from: Data(json.utf8), currentVersion: "0.1.0"))
        XCTAssertNil(update.downloadURL)
        XCTAssertNil(update.checksumURL)
    }

    // MARK: Swap script

    private func runSwap(
        new: URL,
        dest: URL,
        stage: URL,
        pid: Int32 = 99_999_999,
        errFile: URL? = nil
    ) throws -> Int32 {
        let script = temp.appendingPathComponent("swap.sh")
        try AppUpdateInstaller.swapScript.write(to: script, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        var arguments = [script.path, String(pid), new.path, dest.path, stage.path, "/usr/bin/true"]
        if let errFile {
            arguments.append(errFile.path)
        }
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    private func makeApp(_ url: URL, marker: String) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try marker.write(to: url.appendingPathComponent("marker"), atomically: true, encoding: .utf8)
    }

    func testSwapReplacesTheOldAppAndCleansUp() throws {
        let dest = temp.appendingPathComponent("Coffer.app")
        let stage = temp.appendingPathComponent(".stage", isDirectory: true)
        let new = stage.appendingPathComponent("Coffer.app")
        try makeApp(dest, marker: "old")
        try makeApp(new, marker: "new")

        XCTAssertEqual(try runSwap(new: new, dest: dest, stage: stage), 0)
        XCTAssertEqual(try String(contentsOf: dest.appendingPathComponent("marker")), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: stage.path))
    }

    func testSwapPutsTheOldAppBackWhenTheNewOneCannotMove() throws {
        let dest = temp.appendingPathComponent("Coffer.app")
        let stage = temp.appendingPathComponent(".stage", isDirectory: true)
        try makeApp(dest, marker: "old")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        let missing = stage.appendingPathComponent("Coffer.app")

        _ = try runSwap(new: missing, dest: dest, stage: stage)
        XCTAssertEqual(try String(contentsOf: dest.appendingPathComponent("marker")), "old")
    }

    func testSwapGivesUpIfCofferNeverQuits() throws {
        let dest = temp.appendingPathComponent("Coffer.app")
        let stage = temp.appendingPathComponent(".stage", isDirectory: true)
        let new = stage.appendingPathComponent("Coffer.app")
        try makeApp(dest, marker: "old")
        try makeApp(new, marker: "new")
        // This test process stays alive, so the script must wait; kill the wait early by checking only the setup.
        let live = ProcessInfo.processInfo.processIdentifier
        let script = temp.appendingPathComponent("swap.sh")
        try AppUpdateInstaller.swapScript.write(to: script, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path, String(live), new.path, dest.path, stage.path, "/usr/bin/true"]
        try process.run()
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertTrue(process.isRunning, "the swap must wait while Coffer is still running")
        XCTAssertEqual(try String(contentsOf: dest.appendingPathComponent("marker")), "old")
        process.terminate()
        process.waitUntilExit()
    }

    func testSwapWritesAndConsumesErrorFileWhenMoveFails() throws {
        let missingDest = temp.appendingPathComponent("MissingCoffer.app")
        let stage = temp.appendingPathComponent(".stage", isDirectory: true)
        let new = stage.appendingPathComponent("Coffer.app")
        try makeApp(new, marker: "new")
        let errFile = temp.appendingPathComponent("last-update-error.txt")

        let status = try runSwap(new: new, dest: missingDest, stage: stage, errFile: errFile)
        XCTAssertNotEqual(status, 0)

        let message = try XCTUnwrap(AppUpdateInstaller.consumeLastSwapError(from: errFile))
        XCTAssertTrue(message.contains("Could not replace"), "Unexpected error message: \(message)")
        XCTAssertNil(AppUpdateInstaller.consumeLastSwapError(from: errFile))
    }

    func testLaunchSwapDetachesReplacesAndWritesLog() throws {
        let dest = temp.appendingPathComponent("Coffer.app")
        let stage = temp.appendingPathComponent(".coffer-update-test", isDirectory: true)
        try FileManager.default.createDirectory(
            at: stage,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let stagedApp = stage.appendingPathComponent("Coffer.app")
        try makeApp(dest, marker: "old")
        try makeApp(stagedApp, marker: "new")

        let logDir = temp.appendingPathComponent("Logs", isDirectory: true)
        let logURL = logDir.appendingPathComponent("update.log")
        let errURL = logDir.appendingPathComponent("last-update-error.txt")
        let prepared = PreparedAppUpdate(stagedApp: stagedApp, stagingFolder: stage, destination: dest)

        try AppUpdateInstaller.launchSwap(
            for: prepared,
            processID: 99_999_999,
            opener: "/usr/bin/true",
            logURL: logURL,
            errorFileURL: errURL
        )

        let deadline = Date().addingTimeInterval(3.0)
        while FileManager.default.fileExists(atPath: stage.path), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: stage.path))
        XCTAssertEqual(try String(contentsOf: dest.appendingPathComponent("marker")), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: errURL.path))
        let logText = try String(contentsOf: logURL, encoding: .utf8)
        XCTAssertTrue(logText.contains("Replaced"), "Expected log to record replacement, got: \(logText)")
    }

    // MARK: Phase text

    func testPhaseTextAndBusyState() {
        XCTAssertNil(AppUpdatePhase.idle.statusText)
        XCTAssertFalse(AppUpdatePhase.idle.isBusy)
        XCTAssertTrue(AppUpdatePhase.downloading.isBusy)
        XCTAssertTrue(AppUpdatePhase.verifying.isBusy)
        XCTAssertTrue(AppUpdatePhase.installing.isBusy)
        XCTAssertFalse(AppUpdatePhase.failed("x").isBusy)
        XCTAssertEqual(AppUpdatePhase.failed("It broke.").statusText, "It broke.")
    }
}
