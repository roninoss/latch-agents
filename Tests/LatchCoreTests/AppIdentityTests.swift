import AppKit
import XCTest
@testable import LatchCore

final class AppIdentityTests: XCTestCase {
    let legacy = ProtectedApp(id: "com.apple.iChat", name: "Messages", path: ProtectedApp.messagesPath)
    let modern = ProtectedApp(id: "com.apple.MobileSMS", name: "Messages", path: ProtectedApp.messagesPath)

    func fixture(apps: [ProtectedApp]) throws -> (Vault, MemoryStorage) {
        let storage = MemoryStorage()
        var state = VaultState(passcode: try PasscodeRecord("migration test passcode", rounds: 1000))
        state.apps = apps
        state.inactivitySeconds = 900
        for _ in 0..<5 { state.failures.record(at: Date(timeIntervalSince1970: 1_800_000_000)) }
        state.agent = AgentCredential(digest: Secrets.digest("test token"), expires: .distantFuture, apps: [legacy.id])
        storage.data = try JSONEncoder().encode(state)
        return (try Vault(storage: storage), storage)
    }

    func testDefaultIdentityMatchesInstalledMessages() throws {
        let installedID = try XCTUnwrap(Bundle(path: ProtectedApp.messagesPath)?.bundleIdentifier)
        XCTAssertEqual(ProtectedApp.messages.id, installedID)
    }

    func testLaunchServicesResolvesMessages() throws {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: ProtectedApp.messages.id)
        try XCTSkipIf(url == nil, "Messages is not registered with Launch Services in this session.")
        XCTAssertEqual(url?.path, ProtectedApp.messagesPath)
    }

    func testDefaultIdentityFindsActualRunningMessages() throws {
        let runningByPath = NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == ProtectedApp.messagesPath }
        guard !runningByPath.isEmpty else { throw XCTSkip("Messages is not running. This test never launches it.") }
        let foundByID = NSRunningApplication.runningApplications(withBundleIdentifier: ProtectedApp.messages.id)
        XCTAssertEqual(Set(runningByPath.map(\.processIdentifier)), Set(foundByID.map(\.processIdentifier)))
    }

    func testMigrationPreservesPasscodeTimeoutAndCooldown() throws {
        let other = ProtectedApp(id: "example.other", name: "Other", path: "/Applications/Other.app")
        let (vault, storage) = try fixture(apps: [legacy, other])
        let before = try XCTUnwrap(vault.state)
        XCTAssertTrue(try vault.migrateMessagesIdentity(to: modern))
        let after = try XCTUnwrap(vault.state)
        XCTAssertEqual(after.apps, [modern, other])
        XCTAssertEqual(after.passcode.hash, before.passcode.hash)
        XCTAssertEqual(after.passcode.salt, before.passcode.salt)
        XCTAssertEqual(after.passcode.rounds, before.passcode.rounds)
        XCTAssertEqual(after.failures, before.failures)
        XCTAssertEqual(after.inactivitySeconds, before.inactivitySeconds)
        XCTAssertNil(after.agent)
        XCTAssertEqual(try Vault(storage: storage).state?.apps, [modern, other])
    }

    func testMigrationIsIdempotent() throws {
        let (vault, storage) = try fixture(apps: [legacy])
        XCTAssertTrue(try vault.migrateMessagesIdentity(to: modern))
        let saved = storage.data
        XCTAssertFalse(try vault.migrateMessagesIdentity(to: modern))
        XCTAssertEqual(storage.data, saved)
    }

    func testMigrationDoesNotDuplicateAnAlreadyAddedModernMessages() throws {
        let (vault, _) = try fixture(apps: [legacy, modern])
        XCTAssertTrue(try vault.migrateMessagesIdentity(to: modern))
        XCTAssertEqual(vault.state?.apps, [modern])
    }

    func testMigrationNeverAddsAnAppTheUserRemoved() throws {
        let (vault, _) = try fixture(apps: [])
        XCTAssertFalse(try vault.migrateMessagesIdentity(to: modern))
        XCTAssertEqual(vault.state?.apps, [])
    }

    func testMigrationRejectsUnexpectedIdentityOrPath() throws {
        let (vault, _) = try fixture(apps: [legacy])
        XCTAssertFalse(try vault.migrateMessagesIdentity(to: ProtectedApp(id: "example.untrusted", name: "Messages", path: ProtectedApp.messagesPath)))
        XCTAssertFalse(try vault.migrateMessagesIdentity(to: ProtectedApp(id: modern.id, name: "Messages", path: "/tmp/Messages.app")))
        XCTAssertFalse(try vault.migrateMessagesIdentity(to: legacy))
        XCTAssertEqual(vault.state?.apps, [legacy])
    }

    func testFailedMigrationWriteDoesNotLoseState() throws {
        let (vault, storage) = try fixture(apps: [legacy])
        storage.rejectWrites = true
        XCTAssertThrowsError(try vault.migrateMessagesIdentity(to: modern))
        XCTAssertEqual(vault.state?.apps, [legacy])
        XCTAssertNotNil(vault.state?.agent)
    }
}
