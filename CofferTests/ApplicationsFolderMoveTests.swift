import XCTest
@testable import Coffer

final class ApplicationsFolderMoveTests: XCTestCase {
    func testDiskImageAndDownloadsOfferTheMove() {
        XCTAssertTrue(
            ApplicationsFolderMove.shouldOfferMove(
                bundlePath: "/Volumes/Coffer/Coffer.app",
                homePath: "/Users/example",
                userDeclined: false,
                debuggerAttached: false
            )
        )
        XCTAssertTrue(
            ApplicationsFolderMove.shouldOfferMove(
                bundlePath: "/Users/example/Downloads/Coffer.app",
                homePath: "/Users/example",
                userDeclined: false,
                debuggerAttached: false
            )
        )
        XCTAssertTrue(
            ApplicationsFolderMove.shouldOfferMove(
                bundlePath: "/tmp/AppTranslocation/TEST/d/Coffer.app",
                homePath: "/Users/example",
                userDeclined: false,
                debuggerAttached: false
            )
        )
    }

    func testApplicationsCopiesAndDevelopmentBuildsStayPut() {
        XCTAssertFalse(
            ApplicationsFolderMove.shouldOfferMove(
                bundlePath: "/Applications/Coffer.app",
                homePath: "/Users/example",
                userDeclined: false,
                debuggerAttached: false
            )
        )
        XCTAssertFalse(
            ApplicationsFolderMove.shouldOfferMove(
                bundlePath: "/Users/example/Applications/Coffer.app",
                homePath: "/Users/example",
                userDeclined: false,
                debuggerAttached: false
            )
        )
        XCTAssertFalse(
            ApplicationsFolderMove.shouldOfferMove(
                bundlePath: "/Users/example/Projects/coffer/build/DerivedData/Build/Products/Agent/Coffer.app",
                homePath: "/Users/example",
                userDeclined: false,
                debuggerAttached: false
            )
        )
        XCTAssertFalse(
            ApplicationsFolderMove.shouldOfferMove(
                bundlePath: "/Volumes/Coffer/Coffer.app",
                homePath: "/Users/example",
                userDeclined: true,
                debuggerAttached: false
            )
        )
        XCTAssertFalse(
            ApplicationsFolderMove.shouldOfferMove(
                bundlePath: "/Volumes/Coffer/Coffer.app",
                homePath: "/Users/example",
                userDeclined: false,
                debuggerAttached: true
            )
        )
    }

    func testDiskImageAndTranslocatedCopiesAreLeftInPlace() {
        XCTAssertFalse(ApplicationsFolderMove.canTrashSource(URL(fileURLWithPath: "/Volumes/Coffer/Coffer.app")))
        XCTAssertFalse(
            ApplicationsFolderMove.canTrashSource(
                URL(fileURLWithPath: "/tmp/AppTranslocation/TEST/d/Coffer.app")
            )
        )
    }
}
