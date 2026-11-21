import Foundation

public struct AppGrant: Equatable {
    public var lastActivity: TimeInterval
    public let hardExpiry: TimeInterval?
}

public struct LockEngine {
    public private(set) var grants: [String: AppGrant] = [:]
    public init() {}
    public func isUnlocked(_ id: String) -> Bool { grants[id] != nil }
    public mutating func unlock(_ id: String, now: TimeInterval, maximumDuration: TimeInterval? = nil) {
        grants[id] = AppGrant(lastActivity: now, hardExpiry: maximumDuration.map { now + min(300, max(1, $0)) })
    }
    public mutating func lock(_ id: String) { grants.removeValue(forKey: id) }
    public mutating func lockAll() { grants.removeAll() }
    @discardableResult
    public mutating func tick(now: TimeInterval, foreground: String?, inputIdle: TimeInterval, timeout: TimeInterval) -> Set<String> {
        var expired: Set<String> = []
        for (id, var grant) in grants {
            // Only activity while this app is in front extends its own grant.
            if id == foreground { grant.lastActivity = max(grant.lastActivity, now - max(0, inputIdle)) }
            if now - grant.lastActivity >= timeout || grant.hardExpiry.map({ now >= $0 }) == true {
                expired.insert(id)
                grants.removeValue(forKey: id)
            } else { grants[id] = grant }
        }
        return expired
    }
}

public struct IPCRequest: Codable {
    public let action: String
    public var app: String?
    public var passcode: String?
    public var token: String?
    public var seconds: Int?
    public init(action: String, app: String? = nil, passcode: String? = nil, token: String? = nil, seconds: Int? = nil) {
        self.action = action; self.app = app; self.passcode = passcode; self.token = token; self.seconds = seconds
    }
}

public struct IPCResponse: Codable {
    public let ok: Bool
    public let message: String
    public init(ok: Bool, message: String) { self.ok = ok; self.message = message }
}
