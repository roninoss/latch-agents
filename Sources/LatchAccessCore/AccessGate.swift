import Foundation
import LatchCore

public enum AccessError: Error, LocalizedError {
    case denied(String)
    public var errorDescription: String? {
        switch self { case .denied(let message): return message }
    }
}

/// A cooperative, fail-closed gate, not an OS sandbox. Never unlocks an app.
public final class AccessGate {
    public static let appPaths = ["com.apple.MobileSMS": "/System/Applications/Messages.app"]
    public static let allowedApps = Set(appPaths.keys)
    public static let pathLimit = 40
    private let status: () throws -> IPCResponse
    private let sessionActive: () -> Bool

    public init(status: @escaping () throws -> IPCResponse = { try LocalClient.send(IPCRequest(action: "status")) },
                sessionActive: @escaping () -> Bool) {
        self.status = status
        self.sessionActive = sessionActive
    }

    /// No cached grants. Unknown, missing, duplicated, or malformed state is denial.
    public func check(_ app: String) throws {
        guard Self.allowedApps.contains(app) else { throw AccessError.denied("This app is not supported by the helper.") }
        guard sessionActive() else { throw AccessError.denied("The Mac must be unlocked in the active console session.") }
        let response: IPCResponse
        do { response = try status() }
        catch { throw AccessError.denied("Latch for Agents is unavailable. Access denied.") }
        guard response.ok else { throw AccessError.denied("Latch for Agents could not establish protection. Access denied.") }
        var states: [String: String] = [:]
        for line in response.message.split(separator: "\n", omittingEmptySubsequences: false) {
            let parts = line.components(separatedBy: ": ")
            guard parts.count == 2, !parts[0].isEmpty,
                  ["locked", "unlocked"].contains(parts[1]), states[parts[0]] == nil else {
                throw AccessError.denied("Invalid Latch for Agents status. Access denied.")
            }
            states[parts[0]] = parts[1]
        }
        guard states[app] == "unlocked" else {
            throw AccessError.denied("Messages must be protected by Latch for Agents and explicitly unlocked before access.")
        }
        guard sessionActive() else { throw AccessError.denied("The console session changed. Access denied.") }
    }

    /// Check each native operation and discard its result if access has changed.
    /// macOS cannot atomically couple another process's grant to an AX operation.
    public func perform<T>(_ app: String, _ operation: () throws -> T) throws -> T {
        try check(app)
        let result = try operation()
        try check(app)
        return result
    }
}

public struct AccessRequest: Codable {
    public let action: String
    public var app: String?
    public var path: [Int]?
    public var value: String?

    public init(action: String, app: String? = nil, path: [Int]? = nil, value: String? = nil) {
        self.action = action; self.app = app; self.path = path; self.value = value
    }

    public func validate() throws {
        guard ["permissions", "request-permission", "inspect", "structure", "focus", "search", "select"].contains(action) else {
            throw AccessError.denied("Unknown action.")
        }
        if ["permissions", "request-permission"].contains(action) {
            guard app == nil, path == nil, value == nil else { throw AccessError.denied("Permission commands take no app, path, or value.") }
            return
        }
        guard let app, AccessGate.allowedApps.contains(app) else { throw AccessError.denied("Specify a supported app ID.") }
        if let path {
            guard path.count <= AccessGate.pathLimit, path.allSatisfy({ (0..<256).contains($0) }) else { throw AccessError.denied("Invalid element path.") }
        }
        switch action {
        case "focus":
            guard path == nil, value == nil else { throw AccessError.denied("Focus takes no element path or value.") }
        case "search":
            guard path != nil, let value, !value.isEmpty, value.utf8.count <= 256,
                  !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                throw AccessError.denied("Search requires a path and 1 to 256 bytes of plain text.")
            }
        case "select":
            guard path != nil, value == nil else { throw AccessError.denied("Select requires an element path and no value.") }
        default:
            guard value == nil else { throw AccessError.denied("Inspection takes no value.") }
        }
    }
}

public struct AccessResponse: Codable {
    public let ok: Bool
    public let message: String
    public let nodes: [AccessNode]?
    public init(ok: Bool, message: String, nodes: [AccessNode]? = nil) {
        self.ok = ok; self.message = message; self.nodes = nodes
    }
}

public struct AccessNode: Codable {
    public let path: [Int]
    public let role: String
    public let subrole: String?
    public let title: String?
    public let value: String?
    public let description: String?
    public let children: Int
    public init(path: [Int], role: String, subrole: String?, title: String?, value: String?, description: String?, children: Int) {
        self.path = path; self.role = role; self.subrole = subrole; self.title = title
        self.value = value; self.description = description; self.children = children
    }
}
