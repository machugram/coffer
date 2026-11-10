import CryptoKit
import Foundation
import XCTest
@testable import Coffer

final class CofferLicenseTests: XCTestCase {
    private var tempRoot: URL!
    private var signingKey: Curve25519.Signing.PrivateKey!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("CofferLicense-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        signingKey = Curve25519.Signing.PrivateKey()
        CofferLicenseVerifier.fileURLOverride = tempRoot.appendingPathComponent("license.json")
        CofferLicenseVerifier.machineIDOverride = "TEST-MACHINE"
        CofferLicenseVerifier.now = { ISO8601DateFormatter().date(from: "2026-11-09T00:00:00Z")! }
    }

    override func tearDownWithError() throws {
        CofferLicenseVerifier.fileURLOverride = nil
        CofferLicenseVerifier.machineIDOverride = nil
        CofferLicenseVerifier.publicKeyOverride = nil
        CofferLicenseVerifier.now = { Date() }
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    func testCanonicalMessageIsStable() {
        let message = CofferLicenseVerifier.canonicalMessage(
            plan: "student",
            github: "43356170",
            expires: "2028-11-09T00:00:00Z",
            seats: ["BBB", "aaa"]
        )
        let text = String(decoding: message, as: UTF8.self)
        XCTAssertEqual(
            text,
            "v1\nplan student\ngithub 43356170\nexpires 2028-11-09T00:00:00Z\nseats aaa,bbb\n"
        )
    }

    func testStudentLicenseAllowsThisMac() throws {
        try writeLicense(plan: "student", expires: "2028-11-09T00:00:00Z", seats: ["test-machine"])
        let license = try CofferLicenseVerifier.evaluate()
        XCTAssertEqual(license.plan, .student)
        XCTAssertEqual(license.githubUserID, "43356170")
        XCTAssertTrue(CofferLicenseVerifier.allowsAgentDesk())
    }

    func testIndieLicenseWithoutExpiryAllowsThisMac() throws {
        try writeLicense(plan: "indie", expires: nil, seats: ["test-machine"])
        XCTAssertEqual(try CofferLicenseVerifier.evaluate().plan, .indie)
    }

    func testMissingFileRefusesTheDesk() {
        XCTAssertFalse(CofferLicenseVerifier.allowsAgentDesk())
        XCTAssertThrowsError(try CofferLicenseVerifier.evaluate()) { error in
            XCTAssertEqual(error as? CofferLicenseError, .unreadable)
        }
    }

    func testTamperedSignatureRefusesTheDesk() throws {
        try writeLicense(plan: "student", expires: "2028-11-09T00:00:00Z", seats: ["test-machine"]) { object in
            var signature = Data(base64Encoded: object["signature"] as! String)!
            signature[signature.count - 1] ^= 0xff
            object["signature"] = signature.base64EncodedString()
        }
        XCTAssertThrowsError(try CofferLicenseVerifier.evaluate()) { error in
            XCTAssertEqual(error as? CofferLicenseError, .badSignature)
        }
    }

    func testTamperedSeatRefusesTheDesk() throws {
        try writeLicense(plan: "student", expires: "2028-11-09T00:00:00Z", seats: ["test-machine"]) { object in
            object["seats"] = ["other-mac"]
        }
        XCTAssertThrowsError(try CofferLicenseVerifier.evaluate()) { error in
            XCTAssertEqual(error as? CofferLicenseError, .badSignature)
        }
    }

    func testExpiredStudentLicenseRefusesTheDesk() throws {
        try writeLicense(plan: "student", expires: "2026-11-09T00:00:00Z", seats: ["test-machine"])
        XCTAssertThrowsError(try CofferLicenseVerifier.evaluate()) { error in
            XCTAssertEqual(error as? CofferLicenseError, .expired)
        }
    }

    func testOtherMacRefusesTheDesk() throws {
        try writeLicense(plan: "student", expires: "2028-11-09T00:00:00Z", seats: ["other-mac"])
        CofferLicenseVerifier.machineIDOverride = "test-machine"
        XCTAssertThrowsError(try CofferLicenseVerifier.evaluate()) { error in
            XCTAssertEqual(error as? CofferLicenseError, .machineNotSeated)
        }
    }

    func testFourthSeatRefusesTheDesk() throws {
        try writeLicense(
            plan: "indie",
            expires: nil,
            seats: ["test-machine", "two", "three", "four"]
        )
        XCTAssertThrowsError(try CofferLicenseVerifier.evaluate()) { error in
            XCTAssertEqual(error as? CofferLicenseError, .tooManySeats)
        }
    }

    func testStudentLicenseWithoutExpiryRefusesTheDesk() throws {
        try writeLicense(plan: "student", expires: nil, seats: ["test-machine"])
        XCTAssertThrowsError(try CofferLicenseVerifier.evaluate()) { error in
            XCTAssertEqual(error as? CofferLicenseError, .studentNeedsExpiry)
        }
    }

    func testIssuerScriptMatchesTheVerifier() throws {
        let keyURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/coffer/license-signing.key")
        guard FileManager.default.fileExists(atPath: keyURL.path) else {
            throw XCTSkip("No local signing key at \(keyURL.path)")
        }
        let script = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("scripts/coffer-license")
        let output = tempRoot.appendingPathComponent("issued.json")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
        process.arguments = [
            script.path,
            "issue",
            "--plan", "student",
            "--github", "43356170",
            "--expires", "2028-11-09T00:00:00Z",
            "--seat", "test-machine",
            "--out", output.path,
        ]
        let stderr = Pipe()
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        let errorText = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertEqual(process.terminationStatus, 0, errorText)
        CofferLicenseVerifier.fileURLOverride = output
        let license = try CofferLicenseVerifier.evaluate()
        XCTAssertEqual(license.plan, .student)
        XCTAssertTrue(CofferLicenseVerifier.allowsAgentDesk())
    }

    private func writeLicense(
        plan: String,
        expires: String?,
        seats: [String],
        tamper: ((inout [String: Any]) -> Void)? = nil
    ) throws {
        var object: [String: Any] = [
            "v": 1,
            "plan": plan,
            "github": "43356170",
            "seats": seats,
        ]
        if let expires {
            object["expires"] = expires
        }
        let message = CofferLicenseVerifier.canonicalMessage(
            plan: plan,
            github: "43356170",
            expires: expires,
            seats: seats
        )
        object["signature"] = try signingKey.signature(for: message).base64EncodedString()
        tamper?(&object)
        let data = try JSONSerialization.data(withJSONObject: object)
        try data.write(to: CofferLicenseVerifier.fileURL)
        CofferLicenseVerifier.publicKeyOverride = signingKey.publicKey
    }
}
