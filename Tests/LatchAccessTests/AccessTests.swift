import XCTest
import Foundation
import LatchCore
@testable import LatchAccessCore

final class AccessTests: XCTestCase {
    private let app = "com.apple.MobileSMS"
    private func gate(_ message: String, ok: Bool = true, active: Bool = true) -> AccessGate {
        AccessGate(status: { IPCResponse(ok: ok, message: message) }, sessionActive: { active })
    }

    func testUnlockedProtectedAppAllowsOperation() throws {
        var called = false
        let result = try gate("\(app): unlocked").perform(app) { called = true; return "result" }
        XCTAssertTrue(called)
        XCTAssertEqual(result, "result")
    }

    func testLockedBlocksBeforeOperation() {
        var called = false
        XCTAssertThrowsError(try gate("\(app): locked").perform(app) { called = true })
        XCTAssertFalse(called)
    }

    func testMissingProtectionIsNotAnAllow() {
        XCTAssertThrowsError(try gate("com.apple.Photos: unlocked").check(app))
        XCTAssertThrowsError(try gate("").check(app))
    }

    func testUnavailableLatchBlocksBeforeOperation() {
        var called = false
        let gate = AccessGate(status: { throw AccessError.denied("unavailable") }, sessionActive: { true })
        XCTAssertThrowsError(try gate.perform(app) { called = true })
        XCTAssertFalse(called)
    }

    func testUnsuccessfulStatusIsNotTrusted() {
        XCTAssertThrowsError(try gate("\(app): unlocked", ok: false).check(app))
    }

    func testMalformedAndDuplicateStatusDenied() {
        for status in ["\(app): unknown", "\(app): unlocked\n\(app): locked", "\(app): unlocked\n\(app): unlocked",
                       "\(app): unlocked\n", "\(app): unlocked\ninvalid", "\(app): unlocked: extra", "\(app): unlocked ", "\(app):unlocked"] {
            XCTAssertThrowsError(try gate(status).check(app), status)
        }
    }

    func testOtherValidProtectedAppsDoNotBreakParsing() throws {
        try gate("com.apple.Photos: locked\n\(app): unlocked").check(app)
    }

    func testOtherAppsCannotUseHelper() {
        for id in ["com.apple.Photos", "com.apple.KeychainAccess", "com.ronintechnologies.LatchForAgents", "com.apple.iChat", "", app + " "] {
            XCTAssertThrowsError(try gate("\(id): unlocked").check(id))
        }
    }

    func testContactsAndSettingsAreOutsideHelperScope() {
        for app in ["com.apple.AddressBook", "com.apple.systempreferences"] {
            let gate = AccessGate(status: { IPCResponse(ok: true, message: "\(app): unlocked") },
                                  sessionActive: { true })
            XCTAssertThrowsError(try gate.check(app))
            XCTAssertThrowsError(try AccessRequest(action: "inspect", app: app).validate())
        }
    }

    func testLockedConsoleBlocksWithoutQueryingLatch() {
        var queried = false
        let gate = AccessGate(status: { queried = true; return IPCResponse(ok: true, message: "\(self.app): unlocked") }, sessionActive: { false })
        XCTAssertThrowsError(try gate.check(app))
        XCTAssertFalse(queried)
    }

    func testRevocationDuringReadDiscardsResult() {
        var unlocked = true
        let gate = AccessGate(status: { IPCResponse(ok: true, message: "\(self.app): \(unlocked ? "unlocked" : "locked")") }, sessionActive: { true })
        var released: String?
        XCTAssertThrowsError(try { released = try gate.perform(app) { unlocked = false; return "private" } }())
        XCTAssertNil(released)
    }

    func testLatchDisappearanceDuringReadDiscardsResult() {
        var calls = 0
        let gate = AccessGate(status: {
            calls += 1
            if calls > 1 { throw AccessError.denied("stopped") }
            return IPCResponse(ok: true, message: "\(self.app): unlocked")
        }, sessionActive: { true })
        XCTAssertThrowsError(try gate.perform(app) { "private" })
        XCTAssertEqual(calls, 2)
    }

    func testNoCachedGrantBetweenOperations() throws {
        var unlocked = true
        let gate = AccessGate(status: { IPCResponse(ok: true, message: "\(self.app): \(unlocked ? "unlocked" : "locked")") }, sessionActive: { true })
        try gate.perform(app) { }
        unlocked = false
        var called = false
        XCTAssertThrowsError(try gate.perform(app) { called = true })
        XCTAssertFalse(called)
    }

    func testScreenLockDuringOperationDiscardsResult() {
        var active = true
        let gate = AccessGate(status: { IPCResponse(ok: true, message: "\(self.app): unlocked") }, sessionActive: { active })
        XCTAssertThrowsError(try gate.perform(app) { active = false; return "private" })
    }

    func testScreenLockDuringStatusBlocksOperation() {
        var active = true
        var called = false
        let gate = AccessGate(status: { active = false; return IPCResponse(ok: true, message: "\(self.app): unlocked") }, sessionActive: { active })
        XCTAssertThrowsError(try gate.perform(app) { called = true })
        XCTAssertFalse(called)
    }

    func testInvalidRequestsRejected() {
        let requests = [AccessRequest(action: "unlock", app: app), AccessRequest(action: "send", app: app),
                        AccessRequest(action: "permissions", app: app), AccessRequest(action: "inspect"),
                        AccessRequest(action: "inspect", app: app, path: [-1]), AccessRequest(action: "inspect", app: app, path: [256]),
                        AccessRequest(action: "inspect", app: app, path: Array(repeating: 0, count: AccessGate.pathLimit + 1)),
                        AccessRequest(action: "inspect", app: app, value: "text"), AccessRequest(action: "search", app: app, path: [], value: "\n"),
                        AccessRequest(action: "search", app: app, path: [], value: String(repeating: "a", count: 257)),
                        AccessRequest(action: "search", app: app, path: [], value: ""), AccessRequest(action: "select", app: app),
                        AccessRequest(action: "focus", app: app, path: [])]
        for request in requests { XCTAssertThrowsError(try request.validate(), request.action) }
    }

    func testValidBoundedRequests() throws {
        try AccessRequest(action: "permissions").validate()
        try AccessRequest(action: "request-permission").validate()
        try AccessRequest(action: "inspect", app: app, path: [0, 255]).validate()
        try AccessRequest(action: "structure", app: app).validate()
        try AccessRequest(action: "search", app: app, path: [0], value: "Dan Scanlon").validate()
        try AccessRequest(action: "select", app: app, path: [0]).validate()
    }

    func testMissingHelperSocketFailsClosed() {
        XCTAssertThrowsError(try AccessSocket.call(AccessRequest(action: "inspect", app: app), socketPath: "/tmp/latch-missing-\(UUID().uuidString)"))
    }

    func testIsolatedSocketRoundTripAndPermissions() throws {
        let directory = URL(fileURLWithPath: "/tmp/la-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = AccessSocket.Server(directory: directory)
        try server.start { request in
            do {
                try self.gate("\(self.app): locked").check(request.app ?? "")
                return AccessResponse(ok: true, message: "unexpected")
            } catch { return AccessResponse(ok: false, message: "denied") }
        }
        let path = directory.appendingPathComponent("access.sock").path
        let response = try AccessSocket.call(AccessRequest(action: "inspect", app: app), socketPath: path)
        XCTAssertFalse(response.ok)
        XCTAssertNil(response.nodes)
        let dirPermissions = try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? NSNumber
        let socketPermissions = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(dirPermissions?.intValue, 0o700)
        XCTAssertEqual(socketPermissions?.intValue, 0o600)
    }
}
