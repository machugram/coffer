import XCTest
@testable import Coffer

final class CommandReceiptTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("coffer-receipt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        CofferCommandAuth.tokenFileURLOverride = directory.appendingPathComponent("mcp.token")
    }

    override func tearDownWithError() throws {
        CofferCommandAuth.tokenFileURLOverride = nil
        try? FileManager.default.removeItem(at: directory)
    }

    func testIDsCannotChooseAPath() {
        XCTAssertEqual(CofferCommandReceipt.sanitizedID("abc-123"), "abc-123")
        XCTAssertNil(CofferCommandReceipt.sanitizedID("../escape"))
        XCTAssertNil(CofferCommandReceipt.sanitizedID("a/b"))
        XCTAssertNil(CofferCommandReceipt.sanitizedID(""))
        XCTAssertNil(CofferCommandReceipt.sanitizedID(nil))
        XCTAssertNil(CofferCommandReceipt.sanitizedID(String(repeating: "a", count: 65)))
    }

    func testReceiptIsWrittenOwnerOnly() throws {
        CofferCommandReceipt.write(id: "abc123", ok: false, message: "Nothing to undo.")
        let file = CofferCommandReceipt.directoryURL.appendingPathComponent("abc123.json")
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        XCTAssertEqual(object?["ok"] as? Bool, false)
        XCTAssertEqual(object?["message"] as? String, "Nothing to undo.")
        let permissions = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
    }

    func testOldReceiptsArePruned() throws {
        CofferCommandReceipt.write(id: "old1", ok: true, message: nil)
        let old = CofferCommandReceipt.directoryURL.appendingPathComponent("old1.json")
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-CofferCommandReceipt.maxAge - 60)],
            ofItemAtPath: old.path
        )
        CofferCommandReceipt.write(id: "new1", ok: true, message: nil)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: CofferCommandReceipt.directoryURL.appendingPathComponent("new1.json").path
        ))
    }
}
