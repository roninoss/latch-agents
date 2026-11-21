import XCTest
@testable import LatchCore

final class LockoutPolicyTests: XCTestCase {
    let origin = Date(timeIntervalSince1970: 1_800_000_000)

    func fixture() throws -> (Vault, MemoryStorage) {
        let storage = MemoryStorage()
        var state = VaultState(passcode: try PasscodeRecord("fixture passphrase", rounds: 1000))
        state.apps = []
        storage.data = try JSONEncoder().encode(state)
        return (try Vault(storage: storage), storage)
    }

    func testCustomThresholdAndPauseAreEnforced() throws {
        let (vault, _) = try fixture()
        try vault.updateLockoutPolicy(LockoutPolicy(maximumFailures: 2, pauseSeconds: 10, increasesPause: false))
        XCTAssertFalse(try vault.verify(passcode: "wrong", at: origin))
        XCTAssertEqual(vault.remaining(at: origin), 0)
        XCTAssertFalse(try vault.verify(passcode: "wrong", at: origin))
        XCTAssertEqual(vault.remaining(at: origin), 10)
        XCTAssertThrowsError(try vault.verify(passcode: "fixture passphrase", at: origin.addingTimeInterval(9)))
        XCTAssertTrue(try vault.verify(passcode: "fixture passphrase", at: origin.addingTimeInterval(10)))
        XCTAssertEqual(vault.state?.failures.attempts, 0)
    }

    func testOneGuessCanTriggerPause() throws {
        let (vault, _) = try fixture()
        try vault.updateLockoutPolicy(LockoutPolicy(maximumFailures: 1, pauseSeconds: 5))
        XCTAssertFalse(try vault.verify(passcode: "wrong", at: origin))
        XCTAssertEqual(vault.remaining(at: origin), 5)
    }

    func testFixedPauseDoesNotEscalate() throws {
        let (vault, _) = try fixture()
        try vault.updateLockoutPolicy(LockoutPolicy(maximumFailures: 1, pauseSeconds: 7, increasesPause: false))
        for index in 0..<10 {
            let now = origin.addingTimeInterval(Double(index * 7))
            XCTAssertFalse(try vault.verify(passcode: "wrong", at: now))
            XCTAssertEqual(vault.remaining(at: now), 7)
        }
    }

    func testCustomEscalationUsesChosenBaseAndKeepsCeiling() throws {
        let (vault, _) = try fixture()
        try vault.updateLockoutPolicy(LockoutPolicy(maximumFailures: 1, pauseSeconds: 200, increasesPause: true))
        var now = origin
        for expected in [200.0, 400, 800, 900, 900] {
            XCTAssertFalse(try vault.verify(passcode: "wrong", at: now))
            XCTAssertEqual(vault.remaining(at: now), expected)
            now = now.addingTimeInterval(expected)
        }
    }

    func testPolicyAndCooldownPersistAcrossRestart() throws {
        let (vault, storage) = try fixture()
        let policy = LockoutPolicy(maximumFailures: 1, pauseSeconds: 90, increasesPause: false)
        try vault.updateLockoutPolicy(policy)
        _ = try vault.verify(passcode: "wrong", at: origin)
        let restarted = try Vault(storage: storage)
        XCTAssertEqual(restarted.state?.lockoutPolicy, policy)
        XCTAssertEqual(restarted.remaining(at: origin.addingTimeInterval(20)), 70)
    }

    func testChangingPolicyDoesNotShortenActiveCooldownOrClearFailures() throws {
        let (vault, storage) = try fixture()
        for _ in 0..<5 { _ = try vault.verify(passcode: "wrong", at: origin) }
        let failures = vault.state?.failures
        try vault.updateLockoutPolicy(LockoutPolicy(maximumFailures: 20, pauseSeconds: 5, increasesPause: false))
        XCTAssertEqual(vault.state?.failures, failures)
        XCTAssertEqual(vault.remaining(at: origin), 30)
        XCTAssertEqual(try Vault(storage: storage).remaining(at: origin), 30)
        XCTAssertThrowsError(try vault.verify(passcode: "fixture passphrase", at: origin.addingTimeInterval(6)))
    }

    func testPolicyChangeRevokesAgentTokenButPreservesAppsAndPasscode() throws {
        let (vault, _) = try fixture()
        try vault.update(apps: [.messages], inactivity: 120)
        _ = try vault.issueAgent(at: origin)
        let hash = vault.state?.passcode.hash
        try vault.updateLockoutPolicy(LockoutPolicy(maximumFailures: 3, pauseSeconds: 15))
        XCTAssertNil(vault.state?.agent)
        XCTAssertEqual(vault.state?.apps, [.messages])
        XCTAssertEqual(vault.state?.inactivitySeconds, 120)
        XCTAssertEqual(vault.state?.passcode.hash, hash)
    }

    func testAgentAndBiometricFailuresUseCustomPolicy() throws {
        let (vault, _) = try fixture()
        try vault.update(apps: [.messages], inactivity: 300)
        try vault.updateLockoutPolicy(LockoutPolicy(maximumFailures: 2, pauseSeconds: 45))
        _ = try vault.issueAgent(at: origin)
        XCTAssertFalse(try vault.verifyAgent("wrong token", app: ProtectedApp.messages.id, at: origin))
        try vault.biometricFailed(at: origin)
        XCTAssertEqual(vault.remaining(at: origin), 45)
        XCTAssertThrowsError(try vault.verify(passcode: "fixture passphrase", at: origin))
    }

    func testInvalidPolicyCannotBeSaved() throws {
        let (vault, storage) = try fixture()
        let saved = storage.data
        for guesses in [-1, 0, 21, Int.max] {
            XCTAssertThrowsError(try vault.updateLockoutPolicy(LockoutPolicy(maximumFailures: guesses)))
        }
        for seconds in [-1, 0, 4, 901, Int.max] {
            XCTAssertThrowsError(try vault.updateLockoutPolicy(LockoutPolicy(pauseSeconds: seconds)))
        }
        XCTAssertEqual(storage.data, saved)
        XCTAssertEqual(vault.state?.lockoutPolicy, .default)
    }

    func testPolicyWriteFailureLeavesAllStateUnchanged() throws {
        let (vault, storage) = try fixture()
        storage.rejectWrites = true
        XCTAssertThrowsError(try vault.updateLockoutPolicy(LockoutPolicy(maximumFailures: 1, pauseSeconds: 5)))
        XCTAssertEqual(vault.state?.lockoutPolicy, .default)
        XCTAssertEqual(vault.state?.failures.attempts, 0)
    }

    func testLegacyVaultDefaultsWithoutLosingCredentialOrCooldown() throws {
        let (vault, storage) = try fixture()
        for _ in 0..<5 { _ = try vault.verify(passcode: "wrong", at: origin) }
        let before = vault.state!
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: storage.data!) as? [String: Any])
        json.removeValue(forKey: "lockoutPolicy")
        storage.data = try JSONSerialization.data(withJSONObject: json)
        let legacy = try Vault(storage: storage)
        XCTAssertEqual(legacy.state?.lockoutPolicy, .default)
        XCTAssertEqual(legacy.state?.passcode.hash, before.passcode.hash)
        XCTAssertEqual(legacy.state?.failures, before.failures)
        XCTAssertEqual(legacy.state?.apps, [])
        XCTAssertEqual(legacy.remaining(at: origin), 30)
    }

    func testMalformedPresentPolicyDoesNotFallBackToDefaults() throws {
        let (_, storage) = try fixture()
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with: storage.data!) as? [String: Any])
        for value: Any in [NSNull(), "invalid", ["maximumFailures": 0, "pauseSeconds": 30, "increasesPause": true], ["maximumFailures": 2]] {
            var json = original
            json["lockoutPolicy"] = value
            storage.data = try JSONSerialization.data(withJSONObject: json)
            XCTAssertThrowsError(try Vault(storage: storage))
        }
    }
}
