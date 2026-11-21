import Foundation

/// A settings grant is never persisted and cannot be issued by remote credentials.
public struct SettingsGrant {
    private var deadline: TimeInterval?
    public init() {}
    public mutating func issue(now: TimeInterval) { deadline = now + 120 }
    public mutating func revoke() { deadline = nil }
    public func isValid(now: TimeInterval, idle: TimeInterval) -> Bool {
        guard let deadline else { return false }
        return now < deadline && idle < 60
    }
}
