import XCTest
@testable import AnchorCore

final class NoticeLeaseTests: XCTestCase {
    func testOnlyALiveSessionSpecificObserverMakesTheGuardReady() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = Session(uid: getuid(), ends: Date().addingTimeInterval(60), policy: Policy())
        let lease = NoticeLease(session, folder: folder)
        XCTAssertFalse(lease.ready); try lease.prepare(owner: getuid()); XCTAssertFalse(lease.ready)
        let live = try XCTUnwrap(lease.claim()); XCTAssertTrue(lease.ready); XCTAssertNil(lease.claim())
        let other = NoticeLease(Session(uid: getuid(), ends: session.ends, policy: Policy()), folder: folder)
        XCTAssertFalse(other.ready)
        try live.close(); XCTAssertFalse(lease.ready); lease.remove()
    }
}
