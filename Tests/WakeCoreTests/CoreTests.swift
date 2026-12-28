import XCTest
@testable import WakeCore
final class CoreTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1000)
    let id = "550e8400-e29b-41d4-a716-446655440000"
    func testTimerAndExtension() {
        var s = Session(started: now, end: now.addingTimeInterval(60), origin: .manual, keepDisplay: false)
        XCTAssertEqual(s.remaining(at: now), 60)
        XCTAssertFalse(s.expired(at: now)); XCTAssertTrue(s.expired(at: now.addingTimeInterval(60)))
        s.extend(by: 120, at: now); XCTAssertEqual(s.remaining(at: now), 180)
    }
    func testIndefinite() { let s = Session(started: now, end: nil, origin: .manual, keepDisplay: true); XCTAssertNil(s.remaining(at: now)); XCTAssertFalse(s.expired(at: now)) }
    func testTrigger() {
        var t = Trigger(); t.value = "com.example.app"
        XCTAssertTrue(t.matches(Environment(apps: ["com.example.app"])))
        t.enabled = false; XCTAssertFalse(t.matches(Environment(apps: ["com.example.app"])))
        t.enabled = true; t.kind = .schedule; t.value = "23-6"
        XCTAssertTrue(t.matches(Environment(hour: 1))); XCTAssertFalse(t.matches(Environment(hour: 15)))
    }
    func volume(_ mount: String? = "/Volumes/Test", external: Bool = true, physical: Bool = true, local: Bool = true, protected: Bool = false) -> Volume {
        Volume(id: id, name: "Test", mountPath: mount, external: external, physical: physical, local: local, protected: protected)
    }
    func testExplicitSelectionAndNoInternal() {
        XCTAssertEqual(DiskPolicy.unmountCandidates([volume()],selected:[id]).count,1)
        XCTAssertTrue(DiskPolicy.unmountCandidates([volume()],selected:[]).isEmpty)
        for v in [volume(external:false),volume(physical:false),volume(local:false),volume(protected:true),volume("/"),volume("/Volumes/A/b")] {
            XCTAssertTrue(DiskPolicy.unmountCandidates([v],selected:[id]).isEmpty)
        }
    }
    func testIdentityDuplicateFailsClosed() { XCTAssertTrue(DiskPolicy.unmountCandidates([volume(),volume()],selected:[id]).isEmpty) }
    func testRemountOnlyOwnUnmounters() {
        XCTAssertEqual(DiskPolicy.remountCandidates([volume(nil)],pending:[id],selected:[id]).count,1)
        XCTAssertTrue(DiskPolicy.remountCandidates([volume(nil)],pending:[],selected:[id]).isEmpty)
        XCTAssertTrue(DiskPolicy.remountCandidates([volume(nil)],pending:[id],selected:[]).isEmpty)
        XCTAssertTrue(DiskPolicy.remountCandidates([volume()],pending:[id],selected:[id]).isEmpty)
    }
}
