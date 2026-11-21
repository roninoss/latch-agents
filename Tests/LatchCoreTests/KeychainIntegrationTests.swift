import XCTest
import Security
@testable import LatchCore

final class KeychainIntegrationTests: XCTestCase {
    func testRealKeychainRoundTripInIsolatedItem() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["LATCH_SKIP_KEYCHAIN_TESTS"] == "1",
                      "This environment cannot access an unlocked login Keychain.")
        // Never touch the installed app's vault or any existing user credential.
        let service = "com.ronintechnologies.LatchForAgents.test.\(UUID().uuidString)"
        defer {
            SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                           kSecAttrService as String: service,
                           kSecAttrAccount as String: "vault.v1"] as CFDictionary)
        }
        let storage = KeychainStorage(service: service)
        XCTAssertNil(try storage.load())
        try storage.save(Data("isolated test value".utf8))
        XCTAssertEqual(try storage.load(), Data("isolated test value".utf8))
        try storage.save(Data("updated isolated test value".utf8))
        XCTAssertEqual(try KeychainStorage(service: service).load(), Data("updated isolated test value".utf8))
    }
}
