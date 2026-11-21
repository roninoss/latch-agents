import Foundation

public struct LockoutPolicy: Codable, Equatable {
    public var maximumFailures: Int
    public var pauseSeconds: Int
    public var increasesPause: Bool
    public static let `default` = LockoutPolicy()
    public static let maximumPauseSeconds = 900

    public init(maximumFailures: Int = 5, pauseSeconds: Int = 30, increasesPause: Bool = true) {
        self.maximumFailures = maximumFailures
        self.pauseSeconds = pauseSeconds
        self.increasesPause = increasesPause
    }

    public func validate() throws {
        guard (1...20).contains(maximumFailures), (5...Self.maximumPauseSeconds).contains(pauseSeconds) else {
            throw LatchError.message("Choose 1 to 20 failed attempts and a pause of 5 to 900 seconds.")
        }
    }

    public func delay(after failures: Int) -> TimeInterval {
        guard failures >= maximumFailures else { return 0 }
        guard increasesPause else { return Double(pauseSeconds) }
        return min(Double(Self.maximumPauseSeconds), Double(pauseSeconds) * pow(2, Double(min(failures - maximumFailures, 10))))
    }
}
