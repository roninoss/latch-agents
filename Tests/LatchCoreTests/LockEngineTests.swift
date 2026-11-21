import XCTest
@testable import LatchCore

final class LockEngineTests: XCTestCase {
    func testForegroundInputExtendsOnlyThatApp() {
        var engine = LockEngine()
        engine.unlock("one", now: 0)
        engine.unlock("two", now: 0)
        XCTAssertEqual(engine.tick(now: 60, foreground: "one", inputIdle: 0, timeout: 60), ["two"])
        XCTAssertTrue(engine.isUnlocked("one"))
    }
    func testForegroundIdleAppExpires() {
        var engine = LockEngine()
        engine.unlock("one", now: 100)
        XCTAssertEqual(engine.tick(now: 160, foreground: "one", inputIdle: 60, timeout: 60), ["one"])
    }
    func testOtherAppActivityDoesNotRenewBackgroundGrant() {
        var engine = LockEngine()
        engine.unlock("one", now: 100)
        XCTAssertEqual(engine.tick(now: 160, foreground: "other", inputIdle: 0, timeout: 60), ["one"])
    }
    func testOldInputDoesNotImmediatelyExpireFreshRemoteGrant() {
        var engine = LockEngine()
        engine.unlock("one", now: 1000, maximumDuration: 300)
        XCTAssertTrue(engine.tick(now: 1001, foreground: "one", inputIdle: 5000, timeout: 60).isEmpty)
        XCTAssertTrue(engine.isUnlocked("one"))
    }
    func testRemoteGrantHardExpiresEvenWithActivity() {
        var engine = LockEngine()
        engine.unlock("one", now: 100, maximumDuration: 300)
        XCTAssertEqual(engine.tick(now: 400, foreground: "one", inputIdle: 0, timeout: 600), ["one"])
    }
    func testRemoteGrantCannotExceedFiveMinutes() {
        var engine = LockEngine()
        engine.unlock("one", now: 0, maximumDuration: 99999)
        XCTAssertEqual(engine.tick(now: 300, foreground: "one", inputIdle: 0, timeout: 600), ["one"])
    }
    func testInactivityCanExpireRemoteGrantSooner() {
        var engine = LockEngine()
        engine.unlock("one", now: 0, maximumDuration: 300)
        XCTAssertEqual(engine.tick(now: 30, foreground: nil, inputIdle: 0, timeout: 30), ["one"])
    }
    func testLockAllRemovesEveryGrant() {
        var engine = LockEngine()
        engine.unlock("one", now: 0)
        engine.unlock("two", now: 0)
        engine.lockAll()
        XCTAssertTrue(engine.grants.isEmpty)
    }
    func testLockOneDoesNotRevokeAnother() {
        var engine = LockEngine()
        engine.unlock("one", now: 0)
        engine.unlock("two", now: 0)
        engine.lock("one")
        XCTAssertFalse(engine.isUnlocked("one"))
        XCTAssertTrue(engine.isUnlocked("two"))
    }
    func testIPCRequestRoundTrip() throws {
        let request = IPCRequest(action: "unlock", app: "com.apple.iChat", token: "example", seconds: 30)
        let decoded = try JSONDecoder().decode(IPCRequest.self, from: JSONEncoder().encode(request))
        XCTAssertEqual(decoded.action, "unlock")
        XCTAssertEqual(decoded.app, "com.apple.iChat")
        XCTAssertEqual(decoded.token, "example")
        XCTAssertNil(decoded.passcode)
        XCTAssertEqual(decoded.seconds, 30)
    }
}
