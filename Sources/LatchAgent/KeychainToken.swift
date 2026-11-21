import Foundation
import Security
import LatchCore

/// Read only access to the separate agent credential, never Latch for Agents's configuration vault.
public struct KeychainToken {
    public static let serviceName = "Latch for Agents Token"
    private let service: String
    private let account: String
    private let keychainPath: String

    public init() {
        self.init(service: Self.serviceName, account: NSUserName(),
                  keychainPath: FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Library/Keychains/login.keychain-db").path)
    }

    // Only tests can select an isolated fixture item. No CLI option overrides the credential source.
    init(service: String, account: String, keychainPath: String) {
        self.service = service
        self.account = account
        self.keychainPath = keychainPath
    }

    public func read(allowInteraction: Bool = false) throws -> String {
        // The user's item lives in the file based login Keychain, not the data protection/iCloud store.
        // A legacy SecKeychain reference restricts the search to that specific local file.
        var keychain: SecKeychain?
        let opened = SecKeychainOpen(keychainPath, &keychain)
        guard opened == errSecSuccess, let keychain else { throw Self.failure(opened) }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecMatchSearchList as String: [keychain],
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecReturnData as String: true,
            kSecUseAuthenticationUI as String: allowInteraction ? kSecUseAuthenticationUIAllow : kSecUseAuthenticationUIFail
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { throw Self.failure(status) }
        guard let data = result as? Data else { throw Self.failure(errSecDecode) }
        return try Self.validate(data)
    }

    static func validate(_ data: Data) throws -> String {
        // Latch for Agents issues exactly 32 random bytes encoded as canonical base64.
        // Never echo malformed input, which may be an accidentally pasted unrelated password.
        guard data.count == 44,
              let token = String(data: data, encoding: .utf8),
              let decoded = Data(base64Encoded: token), decoded.count == 32,
              decoded.base64EncodedString() == token else {
            throw LatchError.message("The saved Keychain value is not in Latch for Agents token format. Replace its Password value with the token from authenticated Latch for Agents settings. The value was not sent to Latch for Agents.")
        }
        return token
    }

    static func failure(_ status: OSStatus) -> LatchError {
        switch status {
        case errSecItemNotFound:
            return .message("Latch for Agents Token was not found in the login Keychain for the current macOS account.")
        case errSecInteractionNotAllowed, errSecAuthFailed:
            return .message("Keychain access requires approval or an unlocked login Keychain. On this Mac, run latchctl token-check --authorize and approve only latchctl, not all applications.")
        case errSecUserCanceled:
            return .message("Keychain access was canceled. No token was sent to Latch for Agents.")
        default:
            return .message("Cannot read the agent token from the login Keychain (OSStatus \(status)). No token was sent to Latch for Agents.")
        }
    }
}
