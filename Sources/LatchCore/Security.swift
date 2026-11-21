import Foundation
import Security
import CommonCrypto
import CryptoKit

public enum LatchError: LocalizedError {
    case message(String)
    public var errorDescription: String? {
        switch self { case .message(let text): return text }
    }
}

public enum Secrets {
    public static func random(_ count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else {
            throw LatchError.message("macOS could not generate secure random data.")
        }
        return Data(bytes)
    }

    public static func derive(_ password: String, salt: Data, rounds: UInt32) throws -> Data {
        let passwordBytes = Array(password.utf8)
        var result = [UInt8](repeating: 0, count: 32)
        let status = passwordBytes.withUnsafeBytes { pass in
            salt.withUnsafeBytes { saltBytes in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                    pass.baseAddress?.assumingMemoryBound(to: Int8.self), passwordBytes.count,
                    saltBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &result, result.count)
            }
        }
        guard status == kCCSuccess else { throw LatchError.message("Passcode derivation failed.") }
        return Data(result)
    }

    public static func digest(_ text: String) -> Data { Data(SHA256.hash(data: Data(text.utf8))) }

    public static func equal(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var difference: UInt8 = 0
        for (left, right) in zip(a, b) { difference |= left ^ right }
        return difference == 0
    }
}

public struct PasscodeRecord: Codable {
    public let salt: Data
    public let hash: Data
    public let rounds: UInt32

    public init(_ passcode: String, rounds: UInt32 = 600_000) throws {
        guard passcode.count >= 8, passcode.utf8.count <= 1024 else {
            throw LatchError.message("Use at least 8 characters, with a maximum of 1024 UTF-8 bytes.")
        }
        self.salt = try Secrets.random(32)
        self.rounds = rounds
        self.hash = try Secrets.derive(passcode, salt: salt, rounds: rounds)
    }

    public func matches(_ passcode: String) throws -> Bool {
        guard passcode.utf8.count <= 1024 else { return false }
        return try Secrets.equal(hash, Secrets.derive(passcode, salt: salt, rounds: rounds))
    }
}

public protocol VaultStorage {
    func load() throws -> Data?
    func save(_ data: Data) throws
}

public final class KeychainStorage: VaultStorage {
    private let service: String
    public init(service: String = "com.ronintechnologies.LatchForAgents.vault") { self.service = service }
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: "vault.v1"]
    }
    public func load() throws -> Data? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw error(status) }
        return data
    }
    public func save(_ data: Data) throws {
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var entry = query
            entry[kSecValueData as String] = data
            entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let added = SecItemAdd(entry as CFDictionary, nil)
            guard added == errSecSuccess else { throw error(added) }
        } else if status != errSecSuccess { throw error(status) }
    }
    private func error(_ status: OSStatus) -> LatchError {
        .message("Keychain: \(SecCopyErrorMessageString(status, nil) as String? ?? String(status)). No authentication changes were accepted.")
    }
}

public struct FailureState: Codable, Equatable {
    public var attempts = 0
    public var lastAttempt: Date?
    public var blockedUntil: Date?
    public init() {}
    public func remaining(at now: Date) -> TimeInterval {
        guard let until = blockedUntil else { return 0 }
        // Moving the wall clock backwards must not shorten the cooldown.
        return max(0, until.timeIntervalSince(max(now, lastAttempt ?? now)))
    }
    public mutating func record(at now: Date, policy: LockoutPolicy = .default) {
        attempts = min(attempts + 1, 100)
        lastAttempt = now
        let delay = policy.delay(after: attempts)
        if delay > 0 { blockedUntil = now.addingTimeInterval(delay) }
    }
}

public struct ProtectedApp: Codable, Equatable, Identifiable {
    public let id: String
    public var name: String
    public var path: String
    public init(id: String, name: String, path: String) { self.id = id; self.name = name; self.path = path }
    public static let messagesPath = "/System/Applications/Messages.app"
    public static var messages: ProtectedApp {
        // Messages uses com.apple.MobileSMS on newer macOS releases, not com.apple.iChat.
        let id = Bundle(path: messagesPath)?.bundleIdentifier ?? "com.apple.iChat"
        return ProtectedApp(id: id, name: "Messages", path: messagesPath)
    }
}

public struct AgentCredential: Codable {
    public let digest: Data
    public let expires: Date
    public let apps: Set<String>
    public var lifetimeSeconds: Int? = nil
}

public struct VaultState: Codable {
    public var version = 1
    public var passcode: PasscodeRecord
    public var apps: [ProtectedApp] = [.messages]
    public var inactivitySeconds: TimeInterval = 300
    public var failures = FailureState()
    public var lockoutPolicy = LockoutPolicy.default
    public var agentLifetimeSeconds = AgentTokenLifetime.defaultSeconds
    public var agent: AgentCredential?
    public init(passcode: PasscodeRecord) { self.passcode = passcode }

    private enum CodingKeys: String, CodingKey {
        case version, passcode, apps, inactivitySeconds, failures, lockoutPolicy, agentLifetimeSeconds, agent
    }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        passcode = try values.decode(PasscodeRecord.self, forKey: .passcode)
        apps = try values.decode([ProtectedApp].self, forKey: .apps)
        inactivitySeconds = try values.decode(TimeInterval.self, forKey: .inactivitySeconds)
        failures = try values.decode(FailureState.self, forKey: .failures)
        agent = try values.decodeIfPresent(AgentCredential.self, forKey: .agent)
        // Old vaults have no policy field. Preserve their original 5 / 30s / escalating behavior.
        // A present but malformed policy must fail closed rather than silently use defaults.
        lockoutPolicy = values.contains(.lockoutPolicy) ? try values.decode(LockoutPolicy.self, forKey: .lockoutPolicy) : .default
        try lockoutPolicy.validate()
        agentLifetimeSeconds = values.contains(.agentLifetimeSeconds) ? try values.decode(Int.self, forKey: .agentLifetimeSeconds) : AgentTokenLifetime.defaultSeconds
        try AgentTokenLifetime.validate(agentLifetimeSeconds)
        if let issuedLifetime = agent?.lifetimeSeconds { try AgentTokenLifetime.validate(issuedLifetime) }
    }
}

/// Access only from the main actor in the GUI. All authentication paths share this state.
public final class Vault {
    private let storage: VaultStorage
    public private(set) var state: VaultState?
    public init(storage: VaultStorage) throws {
        self.storage = storage
        if let data = try storage.load() {
            let decoded = try JSONDecoder().decode(VaultState.self, from: data)
            guard decoded.version == 1, (15...3600).contains(decoded.inactivitySeconds),
                  (1000...2_000_000).contains(decoded.passcode.rounds),
                  decoded.passcode.hash.count == 32, decoded.passcode.salt.count == 32 else {
                throw LatchError.message("Latch for Agents's security data is invalid. Protection could not start.")
            }
            state = decoded
        }
    }
    private func commit(_ next: VaultState) throws {
        try storage.save(JSONEncoder().encode(next))
        state = next
    }
    /// Repairs only the legacy built in Messages entry, without changing its protection intent.
    /// Credentials, timeout, and failed attempt state are preserved. Old token scopes are revoked.
    @discardableResult
    public func migrateMessagesIdentity(to installed: ProtectedApp = .messages) throws -> Bool {
        guard var next = state, installed.path == ProtectedApp.messagesPath,
              installed.id == "com.apple.MobileSMS",
              next.apps.contains(where: { $0.id == "com.apple.iChat" && $0.path == ProtectedApp.messagesPath }) else { return false }
        var seen = Set<String>()
        next.apps = next.apps.compactMap { app in
            let corrected = app.id == "com.apple.iChat" && app.path == ProtectedApp.messagesPath ? installed : app
            return seen.insert(corrected.id).inserted ? corrected : nil
        }
        next.agent = nil
        try commit(next)
        return true
    }
    public func setup(passcode: String, initialApps: [ProtectedApp] = [.messages]) throws {
        guard state == nil else { throw LatchError.message("Latch for Agents is already configured.") }
        var initial = VaultState(passcode: try PasscodeRecord(passcode))
        initial.apps = initialApps
        try commit(initial)
    }
    public func remaining(at now: Date = Date()) -> TimeInterval { state?.failures.remaining(at: now) ?? 0 }
    public func requireReady(at now: Date = Date()) throws {
        guard state != nil else { throw LatchError.message("Finish setup in Latch for Agents first.") }
        let seconds = remaining(at: now)
        guard seconds == 0 else { throw LatchError.message("Try again in \(Int(ceil(seconds))) seconds.") }
    }
    private func reserveAttempt(at now: Date) throws {
        try requireReady(at: now)
        var next = state!
        next.failures.record(at: now, policy: next.lockoutPolicy)
        // Persist before checking so killing the process cannot discard a failed attempt.
        try commit(next)
    }
    public func verify(passcode: String, at now: Date = Date()) throws -> Bool {
        try reserveAttempt(at: now)
        let success = try state!.passcode.matches(passcode)
        if success { try authenticationSucceeded() }
        return success
    }
    public func authenticationSucceeded() throws {
        guard var next = state else { throw LatchError.message("Latch for Agents is not configured.") }
        next.failures = FailureState()
        try commit(next)
    }
    public func biometricFailed(at now: Date = Date()) throws { try reserveAttempt(at: now) }

    // These mutations are called only by the GUI after validating its in-memory settings grant.
    public func update(apps: [ProtectedApp], inactivity: TimeInterval) throws {
        guard var next = state, (15...3600).contains(inactivity) else { throw LatchError.message("Choose a timeout from 15 seconds to 60 minutes.") }
        guard Set(apps.map(\.id)).count == apps.count else { throw LatchError.message("This app is already protected.") }
        next.apps = apps
        next.inactivitySeconds = inactivity
        next.agent = nil
        try commit(next)
    }
    public func updateLockoutPolicy(_ policy: LockoutPolicy) throws {
        guard var next = state else { throw LatchError.message("Latch for Agents is not configured.") }
        try policy.validate()
        next.lockoutPolicy = policy
        next.agent = nil
        // Deliberately retain failures and blockedUntil. A settings change cannot cancel a pause.
        try commit(next)
    }
    public func changePasscode(_ passcode: String) throws {
        guard var next = state else { throw LatchError.message("Latch for Agents is not configured.") }
        next.passcode = try PasscodeRecord(passcode)
        next.agent = nil
        try commit(next)
    }
    public func updateAgentLifetime(_ seconds: Int) throws {
        guard var next = state else { throw LatchError.message("Latch for Agents is not configured.") }
        try AgentTokenLifetime.validate(seconds)
        next.agentLifetimeSeconds = seconds
        // Never silently extend an already issued bearer credential.
        next.agent = nil
        try commit(next)
    }
    public func issueAgent(at now: Date = Date()) throws -> String {
        guard var next = state, !next.apps.isEmpty else { throw LatchError.message("Protect an app first.") }
        try AgentTokenLifetime.validate(next.agentLifetimeSeconds)
        let token = try Secrets.random(32).base64EncodedString()
        next.agent = AgentCredential(digest: Secrets.digest(token), expires: now.addingTimeInterval(Double(next.agentLifetimeSeconds)), apps: Set(next.apps.map(\.id)), lifetimeSeconds: next.agentLifetimeSeconds)
        try commit(next)
        return token
    }
    public func revokeAgent() throws {
        guard var next = state else { return }
        next.agent = nil
        try commit(next)
    }
    public func verifyAgent(_ token: String, app: String, at now: Date = Date()) throws -> Bool {
        let previousFailures = state?.failures ?? FailureState()
        try reserveAttempt(at: now)
        guard let credential = state!.agent, now < credential.expires,
              credential.apps.contains(app), Secrets.equal(credential.digest, Secrets.digest(token)) else { return false }
        // A scoped token must not clear passcode failures and enable unlimited guesses at settings.
        var next = state!
        next.failures = previousFailures
        try commit(next)
        return true
    }
}
