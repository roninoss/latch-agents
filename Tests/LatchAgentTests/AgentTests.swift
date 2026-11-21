import XCTest
import Security
@testable import LatchAgent
@testable import LatchCore

final class AgentTests: XCTestCase {
    func testKeychainUnlockHasNoCredentialInArgumentsOrParsedRequest() throws {
        guard case .control(let request, let mode) = try ControlCommand.parse(["unlock", "com.example.fixture", "--token-keychain", "--seconds", "120"]) else { return XCTFail("Expected unlock") }
        XCTAssertEqual(mode, .tokenKeychain)
        XCTAssertEqual(request.app, "com.example.fixture")
        XCTAssertEqual(request.seconds, 120)
        XCTAssertNil(request.token)
        XCTAssertNil(request.passcode)
    }

    func testCheckOnlyAllowsExplicitAuthorizationFlag() throws {
        guard case .tokenCheck(let automatic) = try ControlCommand.parse(["token-check"]),
              case .tokenCheck(let authorized) = try ControlCommand.parse(["token-check", "--authorize"]) else { return XCTFail("Expected checks") }
        XCTAssertFalse(automatic)
        XCTAssertTrue(authorized)
        for args in [["token-check", "--print"], ["token-check", "secret"], ["token-check", "--authorize", "--authorize"]] {
            XCTAssertThrowsError(try ControlCommand.parse(args))
        }
    }

    func testCredentialModeConflictsAndDuplicateOptionsAreRejected() {
        let flags = ["--token-keychain", "--token-stdin", "--passcode-stdin"]
        for first in flags {
            for second in flags {
                XCTAssertThrowsError(try ControlCommand.parse(["unlock", "com.example.fixture", first, second]))
            }
        }
        XCTAssertThrowsError(try ControlCommand.parse(["unlock", "com.example.fixture", "--seconds", "1", "--seconds", "2"]))
    }

    func testInvalidUnlocksFailDuringParsingBeforeKeychainAccess() {
        for args in [
            ["unlock"], ["unlock", "--token-keychain"],
            ["unlock", "com.example.fixture", "--token-keychain", "--seconds", "0"],
            ["unlock", "com.example.fixture", "--token-keychain", "--seconds", "301"],
            ["unlock", "com.example.fixture", "--token-keychain", "--seconds"],
            ["unlock", "com.example.fixture", "--token-keychain", "--authorize"],
            ["unlock", "com.example.fixture", "--token", "never-a-real-token"],
            ["unlock", "com.example.fixture", "--keychain-path", "/tmp/other"],
            ["status", "--token-keychain"], ["lock", "one", "two"]
        ] { XCTAssertThrowsError(try ControlCommand.parse(args)) }
    }

    func testExistingCredentialModesAndReadOnlyCommandsStillParse() throws {
        for (flags, expected): ([String], CredentialMode) in [([], .passcodeTTY), (["--token-stdin"], .tokenStdin), (["--passcode-stdin"], .passcodeStdin)] {
            guard case .control(let request, let mode) = try ControlCommand.parse(["unlock", "com.example.fixture"] + flags) else { return XCTFail("Expected unlock") }
            XCTAssertEqual(mode, expected)
            XCTAssertNil(request.seconds)
        }
        for args in [["status"], ["lock"], ["lock", "com.example.fixture"]] {
            guard case .control(_, let mode) = try ControlCommand.parse(args) else { return XCTFail("Expected control") }
            XCTAssertNil(mode)
        }
    }

    func testCanonicalTokenValidationAndSafeErrors() throws {
        let valid = Data(repeating: 42, count: 32).base64EncodedString()
        XCTAssertEqual(try KeychainToken.validate(Data(valid.utf8)), valid)
        for value in ["", "unrelated-private-password", valid + "\n", " " + valid, String(repeating: "!", count: 44), Data(repeating: 0, count: 31).base64EncodedString()] {
            do {
                _ = try KeychainToken.validate(Data(value.utf8))
                XCTFail("Malformed credential must fail")
            } catch {
                if !value.isEmpty { XCTAssertFalse(error.localizedDescription.contains(value)) }
            }
        }
        XCTAssertThrowsError(try KeychainToken.validate(Data(repeating: 0xff, count: 44)))
    }

    func testUnlockOutputCannotEchoCredentialFromServer() {
        let fixtureSecret = "private-fixture-value"
        for mode: CredentialMode in [.tokenKeychain, .tokenStdin, .passcodeStdin, .passcodeTTY] {
            for ok in [true, false] {
                let response = IPCResponse(ok: ok, message: fixtureSecret)
                XCTAssertFalse(ControlCommand.resultMessage(response, credential: mode).contains(fixtureSecret))
            }
        }
        XCTAssertEqual(ControlCommand.resultMessage(IPCResponse(ok: true, message: "com.example.fixture: locked"), credential: nil), "com.example.fixture: locked")
    }

    func testKeychainFailureMessagesAreBoundedAndActionable() {
        XCTAssertTrue(KeychainToken.failure(errSecInteractionNotAllowed).localizedDescription.contains("token-check --authorize"))
        XCTAssertTrue(KeychainToken.failure(errSecItemNotFound).localizedDescription.contains("not found"))
        XCTAssertTrue(KeychainToken.failure(errSecUserCanceled).localizedDescription.contains("canceled"))
        XCTAssertTrue(KeychainToken.failure(errSecDecode).localizedDescription.contains("OSStatus"))
    }

    func testRealKeychainReadOnlyRoundTripInIsolatedItem() throws {
        let value = Data(repeating: 42, count: 32).base64EncodedString()
        try withFixtureToken(value) { reader, service, path in
            XCTAssertEqual(try reader.read(), value)
            XCTAssertEqual(try reader.read(), value, "Reading must not remove or replace the saved token")
            XCTAssertThrowsError(try KeychainToken(service: service, account: "wrong-account", keychainPath: path).read())
        }
    }

    func testMissingAndMalformedKeychainItemsFailWithoutFallback() throws {
        let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Keychains/login.keychain-db").path
        let missing = KeychainToken(service: "com.ronintechnologies.LatchForAgents.agent-test.\(UUID())", account: "fixture", keychainPath: path)
        XCTAssertThrowsError(try missing.read())
        try withFixtureToken("not-a-latch-token") { reader, _, _ in
            XCTAssertThrowsError(try reader.read())
        }
    }

    func testKeychainTokenAuthenticatesThroughIsolatedLocalSocket() throws {
        let storage = FixtureStorage()
        var state = VaultState(passcode: try PasscodeRecord("fixture password only", rounds: 1000))
        state.apps = []
        storage.data = try JSONEncoder().encode(state)
        let vault = try Vault(storage: storage)
        let app = ProtectedApp(id: "com.example.fixture", name: "Fixture", path: "/tmp/fixture.app")
        try vault.update(apps: [app], inactivity: 120)
        let token = try vault.issueAgent()
        let directory = URL(fileURLWithPath: "/tmp/latch-agent-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = LocalServer(directory: directory)
        try server.start { request, reply in
            let accepted = request.action == "unlock" && request.passcode == nil && request.app == app.id && request.seconds == 120 &&
                ((try? vault.verifyAgent(request.token ?? "", app: app.id)) == true)
            reply(IPCResponse(ok: accepted, message: accepted ? "accepted" : "rejected"))
        }
        try withFixtureToken(token) { reader, _, _ in
            guard case .control(var request, _) = try ControlCommand.parse(["unlock", app.id, "--token-keychain", "--seconds", "120"]) else { return XCTFail("Expected unlock") }
            request.token = try reader.read()
            let response = try LocalClient.send(request, socketPath: directory.appendingPathComponent("control.sock").path)
            XCTAssertTrue(response.ok)
            XCTAssertEqual(response.message, "accepted")
        }
        XCTAssertEqual(vault.state?.inactivitySeconds, 120)
    }

    /// Real Keychain integration uses a UUID service and disposable data, never the user's item.
    private func withFixtureToken(_ value: String, body: (KeychainToken, String, String) throws -> Void) throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["LATCH_SKIP_KEYCHAIN_TESTS"] == "1",
                      "This environment cannot access an unlocked login Keychain.")
        let service = "com.ronintechnologies.LatchForAgents.agent-test.\(UUID().uuidString)"
        let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Keychains/login.keychain-db").path
        var keychain: SecKeychain?
        guard SecKeychainOpen(path, &keychain) == errSecSuccess else {
            XCTFail("Could not open the login Keychain")
            return
        }
        let opened = try XCTUnwrap(keychain)
        let match: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service, kSecAttrAccount as String: "fixture",
                                   kSecMatchSearchList as String: [opened]]
        defer { SecItemDelete(match as CFDictionary) }
        let entry: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service, kSecAttrAccount as String: "fixture",
                                   kSecUseKeychain as String: opened, kSecValueData as String: Data(value.utf8)]
        let added = SecItemAdd(entry as CFDictionary, nil)
        guard added == errSecSuccess else {
            XCTFail("Could not create isolated Keychain fixture (status \(added))")
            return
        }
        try body(KeychainToken(service: service, account: "fixture", keychainPath: path), service, path)
    }
}

private final class FixtureStorage: VaultStorage {
    var data: Data?
    func load() throws -> Data? { data }
    func save(_ data: Data) throws { self.data = data }
}
