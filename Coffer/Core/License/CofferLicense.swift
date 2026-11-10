import CryptoKit
import Foundation
import IOKit

/// A signed grant for the agent desk. The private key stays in `~/.config/coffer/license-signing.key`.
/// This file holds only the public half. No license, no agent desk.
enum CofferLicenseVerifier {
    static let maxSeats = 3

    /// Tests point this at a temporary file. Production reads `~/.config/coffer/license.json`.
    static var fileURLOverride: URL?
    /// Tests pin the seat id. Production reads `IOPlatformUUID`.
    static var machineIDOverride: String?
    /// Tests sign with a throwaway key. Production uses the embedded public key.
    static var publicKeyOverride: Curve25519.Signing.PublicKey?
    static var now: () -> Date = { Date() }

    static var fileURL: URL {
        if let fileURLOverride { return fileURLOverride }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent(ProductIdentity.configDirectoryName, isDirectory: true)
            .appendingPathComponent("license.json", isDirectory: false)
    }

    static func allowsAgentDesk() -> Bool {
        (try? evaluate()) != nil
    }

    static func evaluate() throws -> CofferLicense {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw CofferLicenseError.unreadable
        }
        let license = try CofferLicense(json: data)
        guard license.signatureIsValid(publicKey: publicKeyOverride ?? embeddedPublicKey) else {
            throw CofferLicenseError.badSignature
        }
        let seats = license.normalizedSeats
        if seats.isEmpty {
            throw CofferLicenseError.malformed
        }
        if seats.count > maxSeats {
            throw CofferLicenseError.tooManySeats
        }
        if license.plan == .student, license.expires == nil {
            throw CofferLicenseError.studentNeedsExpiry
        }
        if let expires = license.expires, expires <= now() {
            throw CofferLicenseError.expired
        }
        guard let machine = currentMachineID()?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !machine.isEmpty else {
            throw CofferLicenseError.machineUnavailable
        }
        guard seats.contains(machine) else {
            throw CofferLicenseError.machineNotSeated
        }
        return license
    }

    /// Bytes the issuer signs. `scripts/coffer-license` must produce this exact text.
    static func canonicalMessage(plan: String, github: String, expires: String?, seats: [String]) -> Data {
        let seatList = normalizedSeats(seats).joined(separator: ",")
        let expiry = expires?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "-"
        let text = "v1\nplan \(plan)\ngithub \(github)\nexpires \(expiry)\nseats \(seatList)\n"
        return Data(text.utf8)
    }

    static func currentMachineID() -> String? {
        if let machineIDOverride { return machineIDOverride }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let value = IORegistryEntryCreateCFProperty(service, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    fileprivate static func normalizedSeats(_ seats: [String]) -> [String] {
        Array(Set(seats.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })).sorted()
    }

    /// Public half of `~/.config/coffer/license-signing.key`.
    private static let embeddedPublicKey = try! Curve25519.Signing.PublicKey(rawRepresentation: Data([
        0x2f, 0xd1, 0x41, 0x20, 0x0b, 0x63, 0xbf, 0xcb, 0x19, 0xf3, 0x28, 0x00, 0xc9, 0xd1, 0x99, 0xa1,
        0x07, 0x70, 0x23, 0x98, 0xd3, 0x0f, 0xf0, 0xfa, 0xa0, 0x84, 0xb2, 0x2c, 0x9e, 0x4e, 0xeb, 0xff,
    ]))
}

struct CofferLicense: Equatable {
    enum Plan: String, Equatable {
        case student
        case indie
    }

    let plan: Plan
    let githubUserID: String
    /// Raw expiry string from the file. The signature covers this text, not a reformatted date.
    let expiresText: String?
    let expires: Date?
    let seats: [String]
    let signature: Data

    var normalizedSeats: [String] {
        CofferLicenseVerifier.normalizedSeats(seats)
    }

    fileprivate func signatureIsValid(publicKey: Curve25519.Signing.PublicKey) -> Bool {
        let message = CofferLicenseVerifier.canonicalMessage(
            plan: plan.rawValue,
            github: githubUserID,
            expires: expiresText,
            seats: seats
        )
        return publicKey.isValidSignature(signature, for: message)
    }

    fileprivate init(json data: Data) throws {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CofferLicenseError.malformed
        }
        guard (object["v"] as? Int) == 1 else { throw CofferLicenseError.malformed }
        guard let plan = (object["plan"] as? String).flatMap(Plan.init(rawValue:)) else {
            throw CofferLicenseError.malformed
        }
        guard let github = object["github"] as? String,
              !github.isEmpty,
              github.allSatisfy(\.isNumber) else {
            throw CofferLicenseError.malformed
        }
        guard let seats = object["seats"] as? [String] else { throw CofferLicenseError.malformed }
        guard let signatureText = object["signature"] as? String,
              let signature = Data(base64Encoded: signatureText),
              signature.count == 64 else {
            throw CofferLicenseError.malformed
        }
        let expiresText = (object["expires"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let expires: Date?
        if let expiresText {
            guard let parsed = CofferLicense.expiryFormatter.date(from: expiresText) else {
                throw CofferLicenseError.malformed
            }
            expires = parsed
        } else {
            expires = nil
        }
        self.plan = plan
        self.githubUserID = github
        self.expiresText = expiresText
        self.expires = expires
        self.seats = seats
        self.signature = signature
    }

    private static let expiryFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()
}

enum CofferLicenseError: Error, Equatable {
    case unreadable
    case malformed
    case badSignature
    case expired
    case machineNotSeated
    case tooManySeats
    case studentNeedsExpiry
    case machineUnavailable
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
