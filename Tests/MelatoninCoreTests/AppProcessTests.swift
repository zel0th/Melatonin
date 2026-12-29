import Foundation
import XCTest
@testable import MelatoninCore

final class AppProcessTests: XCTestCase {
    let date = Date(timeIntervalSince1970: 1000)
    func testExactInstanceMatches() {
        let target=AppProcessIdentity(bundleID:"com.example.editor",pid:42,launchDate:date)
        XCTAssertTrue(target.isRunning(in:[target]))
        XCTAssertFalse(target.isRunning(in:[]))
    }
    func testOtherInstancesAndPIDReuseCannotExtendOldSession() {
        let target=AppProcessIdentity(bundleID:"com.example.editor",pid:42,launchDate:date)
        let sameAppOtherPID=AppProcessIdentity(bundleID:target.bundleID,pid:43,launchDate:date)
        let reusedPID=AppProcessIdentity(bundleID:target.bundleID,pid:42,launchDate:date.addingTimeInterval(10))
        let differentBundle=AppProcessIdentity(bundleID:"com.example.other",pid:42,launchDate:date)
        XCTAssertFalse(target.isRunning(in:[sameAppOtherPID,reusedPID,differentBundle]))
    }
    func testInvalidIdentityNeverMatches() {
        let invalid=AppProcessIdentity(bundleID:"",pid:0,launchDate:date)
        XCTAssertFalse(invalid.isRunning(in:[invalid]))
    }
}
