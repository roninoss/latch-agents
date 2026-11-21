import XCTest
@testable import LatchCore

final class MemoryStorage: VaultStorage {
    var data: Data?
    var rejectWrites = false
    func load() throws -> Data? { data }
    func save(_ data: Data) throws {
        if rejectWrites { throw LatchError.message("Simulated write failure") }
        self.data = data
    }
}

final class SecurityTests: XCTestCase {
    func testSocketDirectoryRejectsSymlinkWithoutChangingTargetPermissions() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let target = root.appendingPathComponent("target", isDirectory: true)
        let link = root.appendingPathComponent("link", isDirectory: true)
        try files.createDirectory(at: target, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
        try files.createSymbolicLink(at: link, withDestinationURL: target)

        XCTAssertThrowsError(try LatchPaths.prepare(directory: link))
        let permissions = try files.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o755)
    }

    let origin = Date(timeIntervalSince1970: 1_800_000_000)
    func fixture() throws -> (Vault, MemoryStorage) {
        let storage = MemoryStorage()
        var state = VaultState(passcode: try PasscodeRecord("correct passphrase", rounds: 1000))
        // These credential tests deliberately use a fixed historical identifier, independent of the host OS.
        state.apps = [ProtectedApp(id: "com.apple.iChat", name: "Messages", path: ProtectedApp.messagesPath)]
        storage.data = try JSONEncoder().encode(state)
        return (try Vault(storage: storage), storage)
    }
    func testPasscodeHashUsesRandomSalt() throws {
        let a = try PasscodeRecord("long password", rounds: 1000)
        let b = try PasscodeRecord("long password", rounds: 1000)
        XCTAssertNotEqual(a.salt, b.salt)
        XCTAssertNotEqual(a.hash, b.hash)
        XCTAssertTrue(try a.matches("long password"))
        XCTAssertFalse(try a.matches("wrong password"))
        XCTAssertFalse(try a.matches(String(repeating: "x", count: 1025)))
    }
    func testShortPasscodeRejected() {
        XCTAssertThrowsError(try PasscodeRecord("1234567", rounds: 1000))
    }
    func testConstantTimeComparisonHandlesLengths() {
        XCTAssertTrue(Secrets.equal(Data([1, 2]), Data([1, 2])))
        XCTAssertFalse(Secrets.equal(Data([1, 2]), Data([1, 3])))
        XCTAssertFalse(Secrets.equal(Data([1, 2]), Data([1])))
    }
    func testFiveFailuresTriggerCooldownAndBlockCorrectPasscode() throws {
        let (vault, _) = try fixture()
        for _ in 0..<5 { XCTAssertFalse(try vault.verify(passcode: "wrong", at: origin)) }
        XCTAssertEqual(vault.remaining(at: origin), 30)
        XCTAssertThrowsError(try vault.verify(passcode: "correct passphrase", at: origin.addingTimeInterval(29)))
        XCTAssertEqual(vault.state?.failures.attempts, 5)
        XCTAssertTrue(try vault.verify(passcode: "correct passphrase", at: origin.addingTimeInterval(30)))
        XCTAssertEqual(vault.state?.failures.attempts, 0)
    }
    func testCooldownSurvivesRestart() throws {
        let (vault, storage) = try fixture()
        for _ in 0..<5 { _ = try vault.verify(passcode: "wrong", at: origin) }
        let restarted = try Vault(storage: storage)
        XCTAssertEqual(restarted.remaining(at: origin.addingTimeInterval(10)), 20)
        XCTAssertThrowsError(try restarted.verify(passcode: "correct passphrase", at: origin.addingTimeInterval(10)))
    }
    func testEscalationIsCappedAtFifteenMinutes() {
        var failures = FailureState()
        var now = origin
        for attempt in 1...20 {
            failures.record(at: now)
            let expected = attempt < 5 ? 0 : min(900, 30 * pow(2, Double(attempt - 5)))
            XCTAssertEqual(failures.remaining(at: now), expected)
            now = now.addingTimeInterval(expected)
        }
    }
    func testClockRollbackCannotClearCooldown() {
        var failures = FailureState()
        for _ in 0..<5 { failures.record(at: origin) }
        XCTAssertEqual(failures.remaining(at: origin.addingTimeInterval(-3600)), 30)
    }
    func testFailuresSharedWithBiometrics() throws {
        let (vault, _) = try fixture()
        for _ in 0..<4 { _ = try vault.verify(passcode: "wrong", at: origin) }
        try vault.biometricFailed(at: origin)
        XCTAssertEqual(vault.remaining(at: origin), 30)
        XCTAssertThrowsError(try vault.requireReady(at: origin))
    }
    func testWriteFailureCannotAuthenticateOrMutate() throws {
        let (vault, storage) = try fixture()
        storage.rejectWrites = true
        XCTAssertThrowsError(try vault.verify(passcode: "correct passphrase", at: origin))
        XCTAssertThrowsError(try vault.update(apps: [], inactivity: 15))
        XCTAssertEqual(vault.state?.apps.first?.id, "com.apple.iChat")
        XCTAssertEqual(vault.state?.inactivitySeconds, 300)
    }
    func testSetupCannotOverwriteExistingVault() throws {
        let (vault, _) = try fixture()
        XCTAssertThrowsError(try vault.setup(passcode: "a new passcode"))
        XCTAssertTrue(try vault.verify(passcode: "correct passphrase", at: origin))
    }
    func testTokenScopedExpiringAndRevocable() throws {
        let (vault, _) = try fixture()
        let token = try vault.issueAgent(at: origin)
        XCTAssertTrue(try vault.verifyAgent(token, app: "com.apple.iChat", at: origin))
        XCTAssertFalse(try vault.verifyAgent(token, app: "com.apple.Safari", at: origin))
        XCTAssertFalse(try vault.verifyAgent(token, app: "com.apple.iChat", at: origin.addingTimeInterval(3600)))
        try vault.revokeAgent()
        XCTAssertFalse(try vault.verifyAgent(token, app: "com.apple.iChat", at: origin))
    }
    func testTokenIsStoredHashedAndRotationInvalidatesOldToken() throws {
        let (vault, storage) = try fixture()
        let old = try vault.issueAgent(at: origin)
        XCTAssertFalse(String(data: storage.data!, encoding: .utf8)!.contains(old))
        let new = try vault.issueAgent(at: origin)
        XCTAssertFalse(try vault.verifyAgent(old, app: "com.apple.iChat", at: origin))
        XCTAssertTrue(try vault.verifyAgent(new, app: "com.apple.iChat", at: origin))
    }
    func testAgentCannotResetPasscodeFailureCounter() throws {
        let (vault, _) = try fixture()
        let token = try vault.issueAgent(at: origin)
        for _ in 0..<4 { _ = try vault.verify(passcode: "wrong", at: origin) }
        XCTAssertTrue(try vault.verifyAgent(token, app: "com.apple.iChat", at: origin))
        XCTAssertEqual(vault.state?.failures.attempts, 4)
        XCTAssertFalse(try vault.verify(passcode: "wrong", at: origin))
        XCTAssertEqual(vault.remaining(at: origin), 30)
        XCTAssertThrowsError(try vault.verifyAgent(token, app: "com.apple.iChat", at: origin))
    }
    func testValidTokensDoNotAccumulateFailures() throws {
        let (vault, _) = try fixture()
        let token = try vault.issueAgent(at: origin)
        for _ in 0..<10 { XCTAssertTrue(try vault.verifyAgent(token, app: "com.apple.iChat", at: origin)) }
        XCTAssertEqual(vault.state?.failures.attempts, 0)
    }
    func testInvalidTokensTriggerSharedCooldown() throws {
        let (vault, _) = try fixture()
        _ = try vault.issueAgent(at: origin)
        for _ in 0..<5 { XCTAssertFalse(try vault.verifyAgent("invalid", app: "com.apple.iChat", at: origin)) }
        XCTAssertEqual(vault.remaining(at: origin), 30)
        XCTAssertThrowsError(try vault.verify(passcode: "correct passphrase", at: origin))
    }
    func testRealWorkFactorRoundTrip() throws {
        let record = try PasscodeRecord("a realistic test passphrase")
        XCTAssertEqual(record.rounds, 600_000)
        XCTAssertTrue(try record.matches("a realistic test passphrase"))
        XCTAssertFalse(try record.matches("an incorrect test passphrase"))
    }
    func testConfigChangeRevokesToken() throws {
        let (vault, _) = try fixture()
        _ = try vault.issueAgent(at: origin)
        try vault.update(apps: [.messages], inactivity: 60)
        XCTAssertNil(vault.state?.agent)
    }
    func testInvalidSettingsAreRejected() throws {
        let (vault, _) = try fixture()
        for duration in [0.0, 14, 3601, Double.infinity, Double.nan] {
            XCTAssertThrowsError(try vault.update(apps: [], inactivity: duration))
        }
        XCTAssertThrowsError(try vault.update(apps: [.messages, .messages], inactivity: 60))
    }
    func testCorruptVaultDoesNotBecomeSetup() throws {
        let storage = MemoryStorage()
        storage.data = Data("broken".utf8)
        XCTAssertThrowsError(try Vault(storage: storage))
    }
    func testRestartAlwaysHasNoAppGrants() {
        var engine = LockEngine()
        engine.unlock("test", now: 0)
        XCTAssertTrue(engine.isUnlocked("test"))
        XCTAssertFalse(LockEngine().isUnlocked("test"))
    }
}
