import XCTest
@testable import LatchCore

final class AgentLifetimeTests: XCTestCase {
    let origin = Date(timeIntervalSince1970: 1_800_000_000)

    func fixture() throws -> (Vault, MemoryStorage) {
        let storage = MemoryStorage()
        var initial = VaultState(passcode: try PasscodeRecord("fixture passphrase", rounds: 1000))
        initial.apps = []
        initial.inactivitySeconds = 120
        storage.data = try JSONEncoder().encode(initial)
        return (try Vault(storage: storage), storage)
    }

    func testChosenLifetimeIsUsedAtIssuanceAndExpiry() throws {
        let (vault, _) = try fixture()
        try vault.update(apps: [.messages], inactivity: 120)
        try vault.updateAgentLifetime(300)
        let token = try vault.issueAgent(at: origin)
        XCTAssertEqual(vault.state?.agent?.expires, origin.addingTimeInterval(300))
        XCTAssertEqual(vault.state?.agent?.lifetimeSeconds, 300)
        XCTAssertTrue(try vault.verifyAgent(token, app: ProtectedApp.messages.id, at: origin.addingTimeInterval(299)))
        XCTAssertFalse(try vault.verifyAgent(token, app: ProtectedApp.messages.id, at: origin.addingTimeInterval(300)))
    }

    func testLongerLifetimeIsNotAccidentallyCappedAtOneHour() throws {
        let (vault, _) = try fixture()
        try vault.update(apps: [.messages], inactivity: 120)
        try vault.updateAgentLifetime(4 * 3600)
        let token = try vault.issueAgent(at: origin)
        XCTAssertTrue(try vault.verifyAgent(token, app: ProtectedApp.messages.id, at: origin.addingTimeInterval(7200)))
        let agent = try XCTUnwrap(vault.state?.agent)
        XCTAssertEqual(AgentTokenLifetime.remaining(expires: agent.expires, issuedLifetime: agent.lifetimeSeconds, at: origin.addingTimeInterval(3600)), 3 * 3600)
    }

    func testNinetyDayTokenPersistsAndExpiresAtExactBoundary() throws {
        let (vault, storage) = try fixture()
        let duration = 90 * 24 * 60 * 60
        XCTAssertEqual(AgentTokenLifetime.maximumSeconds, duration)
        XCTAssertEqual(AgentTokenLifetime.maximumMinutes, 129_600)
        try vault.update(apps: [.messages], inactivity: 120)
        try vault.updateAgentLifetime(duration)
        let token = try vault.issueAgent(at: origin)
        let restarted = try Vault(storage: storage)
        XCTAssertEqual(restarted.state?.agentLifetimeSeconds, duration)
        XCTAssertEqual(restarted.state?.inactivitySeconds, 120)
        let agent = try XCTUnwrap(restarted.state?.agent)
        XCTAssertEqual(agent.lifetimeSeconds, duration)
        XCTAssertEqual(agent.expires, origin.addingTimeInterval(Double(duration)))
        let day89 = origin.addingTimeInterval(Double(89 * 86_400))
        XCTAssertEqual(AgentTokenLifetime.remaining(expires: agent.expires, issuedLifetime: agent.lifetimeSeconds, at: day89), 86_400)
        XCTAssertTrue(try restarted.verifyAgent(token, app: ProtectedApp.messages.id, at: day89))
        XCTAssertTrue(try restarted.verifyAgent(token, app: ProtectedApp.messages.id, at: agent.expires.addingTimeInterval(-1)))
        XCTAssertFalse(try restarted.verifyAgent(token, app: ProtectedApp.messages.id, at: agent.expires))
        XCTAssertEqual(AgentTokenLifetime.remaining(expires: agent.expires, issuedLifetime: agent.lifetimeSeconds, at: origin.addingTimeInterval(-86_400)), Double(duration))
    }

    func testLifetimeDescriptionsUseDaysForLongTokens() {
        XCTAssertEqual(AgentTokenLifetime.description(for: 90 * 86_400), "90 days")
        XCTAssertEqual(AgentTokenLifetime.description(for: 86_400), "1 day")
        XCTAssertEqual(AgentTokenLifetime.description(for: 3600), "1 hour")
        XCTAssertEqual(AgentTokenLifetime.description(for: 60), "1 minute")
        XCTAssertEqual(AgentTokenLifetime.description(for: 86_460), "1441 minutes")
    }

    func testChangingLifetimePreservesTwoMinuteAppTimeoutAndCredentials() throws {
        let (vault, _) = try fixture()
        try vault.update(apps: [.messages], inactivity: 120)
        _ = try vault.verify(passcode: "wrong", at: origin)
        let before = vault.state!
        try vault.updateAgentLifetime(1800)
        XCTAssertEqual(vault.state?.inactivitySeconds, 120)
        XCTAssertEqual(vault.state?.apps, before.apps)
        XCTAssertEqual(vault.state?.passcode.hash, before.passcode.hash)
        XCTAssertEqual(vault.state?.failures, before.failures)
        XCTAssertEqual(vault.state?.lockoutPolicy, before.lockoutPolicy)
    }

    func testChangingLifetimeRevokesRatherThanExtendsExistingToken() throws {
        let (vault, _) = try fixture()
        try vault.update(apps: [.messages], inactivity: 120)
        let old = try vault.issueAgent(at: origin)
        try vault.updateAgentLifetime(86400)
        XCTAssertNil(vault.state?.agent)
        XCTAssertFalse(try vault.verifyAgent(old, app: ProtectedApp.messages.id, at: origin))
        let replacement = try vault.issueAgent(at: origin)
        XCTAssertNotEqual(old, replacement)
        XCTAssertEqual(vault.state?.agent?.expires, origin.addingTimeInterval(86400))
    }

    func testLifetimeAndAbsoluteExpirySurviveRestart() throws {
        let (vault, storage) = try fixture()
        try vault.update(apps: [.messages], inactivity: 120)
        try vault.updateAgentLifetime(120)
        let token = try vault.issueAgent(at: origin)
        let restarted = try Vault(storage: storage)
        XCTAssertEqual(restarted.state?.agentLifetimeSeconds, 120)
        let agent = try XCTUnwrap(restarted.state?.agent)
        XCTAssertEqual(agent.expires, origin.addingTimeInterval(120))
        XCTAssertEqual(AgentTokenLifetime.remaining(expires: agent.expires, issuedLifetime: agent.lifetimeSeconds, at: origin.addingTimeInterval(90)), 30)
        XCTAssertFalse(try restarted.verifyAgent(token, app: ProtectedApp.messages.id, at: origin.addingTimeInterval(120)))
    }

    func testLegacyVaultKeepsOriginalExpiryAndTwoMinuteTimeout() throws {
        let (vault, storage) = try fixture()
        try vault.update(apps: [.messages], inactivity: 120)
        _ = try vault.issueAgent(at: origin)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: storage.data!) as? [String: Any])
        json.removeValue(forKey: "agentLifetimeSeconds")
        var agent = try XCTUnwrap(json["agent"] as? [String: Any])
        agent.removeValue(forKey: "lifetimeSeconds")
        json["agent"] = agent
        storage.data = try JSONSerialization.data(withJSONObject: json)
        let migrated = try Vault(storage: storage)
        XCTAssertEqual(migrated.state?.agentLifetimeSeconds, 3600)
        XCTAssertEqual(migrated.state?.agent?.expires, origin.addingTimeInterval(3600))
        XCTAssertNil(migrated.state?.agent?.lifetimeSeconds)
        XCTAssertEqual(migrated.state?.inactivitySeconds, 120)
    }

    func testInvalidLifetimeCannotBeSaved() throws {
        let (vault, storage) = try fixture()
        let original = storage.data
        for seconds in [-1, 0, 59, 61, 7_776_060, Int.max] {
            XCTAssertThrowsError(try vault.updateAgentLifetime(seconds))
        }
        XCTAssertEqual(storage.data, original)
    }

    func testLifetimeWriteFailureDoesNotRevokeTokenOrChangePreference() throws {
        let (vault, storage) = try fixture()
        try vault.update(apps: [.messages], inactivity: 120)
        _ = try vault.issueAgent(at: origin)
        let digest = vault.state?.agent?.digest
        storage.rejectWrites = true
        XCTAssertThrowsError(try vault.updateAgentLifetime(600))
        XCTAssertEqual(vault.state?.agentLifetimeSeconds, 3600)
        XCTAssertEqual(vault.state?.agent?.digest, digest)
    }

    func testMalformedStoredLifetimeIsRejected() throws {
        let (_, storage) = try fixture()
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with: storage.data!) as? [String: Any])
        for value: Any in [NSNull(), "bad", 0, 61, 7_776_060] {
            var json = original
            json["agentLifetimeSeconds"] = value
            storage.data = try JSONSerialization.data(withJSONObject: json)
            XCTAssertThrowsError(try Vault(storage: storage))
        }
    }

    func testRemainingTimeIsBoundedByIssuedDurationIncludingLegacyTokens() {
        XCTAssertEqual(AgentTokenLifetime.remaining(expires: origin.addingTimeInterval(100_000), issuedLifetime: 600, at: origin), 600)
        XCTAssertEqual(AgentTokenLifetime.remaining(expires: origin.addingTimeInterval(100_000), issuedLifetime: nil, at: origin), 3600)
        XCTAssertEqual(AgentTokenLifetime.remaining(expires: origin, issuedLifetime: 600, at: origin), 0)
    }

    func testIssuedLifetimeMetadataMustBeValid() throws {
        let (vault, storage) = try fixture()
        try vault.update(apps: [.messages], inactivity: 120)
        _ = try vault.issueAgent(at: origin)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: storage.data!) as? [String: Any])
        var agent = try XCTUnwrap(json["agent"] as? [String: Any])
        agent["lifetimeSeconds"] = 7_776_060
        json["agent"] = agent
        storage.data = try JSONSerialization.data(withJSONObject: json)
        XCTAssertThrowsError(try Vault(storage: storage))
    }
}
