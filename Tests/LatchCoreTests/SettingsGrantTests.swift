import XCTest
@testable import LatchCore

final class SettingsGrantTests: XCTestCase {
    func testSettingsStartLocked() {
        XCTAssertFalse(SettingsGrant().isValid(now: 0, idle: 0))
    }
    func testSettingsGrantExpiresAfterTwoMinutesDespiteActivity() {
        var grant = SettingsGrant()
        grant.issue(now: 100)
        XCTAssertTrue(grant.isValid(now: 219.9, idle: 0))
        XCTAssertFalse(grant.isValid(now: 220, idle: 0))
    }
    func testSettingsGrantExpiresAfterSixtySecondsIdle() {
        var grant = SettingsGrant()
        grant.issue(now: 100)
        XCTAssertTrue(grant.isValid(now: 161, idle: 59.9))
        XCTAssertFalse(grant.isValid(now: 161, idle: 60))
    }
    func testCloseAndSleepCanRevokeSettings() {
        var grant = SettingsGrant()
        grant.issue(now: 100)
        grant.revoke()
        XCTAssertFalse(grant.isValid(now: 101, idle: 0))
    }
}
