import XCTest

@testable import Tincr

final class TincrTests: XCTestCase {
    /// The Rust library is linked and works on iOS: it saves a key for the
    /// next try and finds nobody on this port.
    func testJoinReportsAnUnreachableInviter() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let slug = String(repeating: "A", count: 48)
        XCTAssertThrowsError(try tincJoin("127.0.0.1:1/\(slug)", in: directory)) { error in
            XCTAssertEqual((error as? TincrError)?.code, 2, "\(error)")
        }
        let key = directory.appendingPathComponent("ed25519_key.priv.pending")
        XCTAssertTrue(FileManager.default.fileExists(atPath: key.path))
    }
}
