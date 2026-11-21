import Foundation

public enum AgentTokenLifetime {
    public static let defaultSeconds = 3600
    public static let maximumSeconds = 90 * 24 * 60 * 60
    public static let maximumMinutes = maximumSeconds / 60

    public static func validate(_ seconds: Int) throws {
        guard (60...maximumSeconds).contains(seconds), seconds.isMultiple(of: 60) else {
            throw LatchError.message("Choose a token lifetime of 1 minute to 90 days (\(maximumMinutes) whole minutes).")
        }
    }

    public static func description(for seconds: Int) -> String {
        if seconds.isMultiple(of: 86_400) {
            let days = seconds / 86_400
            return "\(days) \(days == 1 ? "day" : "days")"
        }
        if seconds.isMultiple(of: 3600) {
            let hours = seconds / 3600
            return "\(hours) \(hours == 1 ? "hour" : "hours")"
        }
        if seconds.isMultiple(of: 60) {
            let minutes = seconds / 60
            return "\(minutes) \(minutes == 1 ? "minute" : "minutes")"
        }
        return "\(seconds) \(seconds == 1 ? "second" : "seconds")"
    }

    /// Restarts restore only the remaining time, never a fresh lifetime.
    /// Bounding by the issued lifetime also limits wall clock rollback across a restart.
    public static func remaining(expires: Date, issuedLifetime: Int?, at now: Date = Date()) -> TimeInterval {
        max(0, min(Double(issuedLifetime ?? defaultSeconds), expires.timeIntervalSince(now)))
    }
}
