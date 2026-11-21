import AppKit
import ApplicationServices
import LatchAccessCore

/// Only native Accessibility operations. No scripting, screenshots, keystrokes, or database access.
final class NativeAccess {
    private let gate = AccessGate(sessionActive: NativeAccess.consoleActive)

    static func consoleActive() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              let uid = session["kCGSSessionUserIDKey"] as? NSNumber,
              uid.uint32Value == getuid(),
              session["kCGSSessionOnConsoleKey"] as? Bool == true else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool != true
    }

    func handle(_ request: AccessRequest) -> AccessResponse {
        do {
            try request.validate()
            if request.action == "permissions" {
                return AccessResponse(ok: true, message: "Accessibility: \(AXIsProcessTrusted() ? "granted" : "not granted"). Console session: \(Self.consoleActive() ? "active" : "locked or unavailable"). No Screen Recording or Full Disk Access needed.")
            }
            if request.action == "request-permission" {
                DispatchQueue.main.async {
                    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                    _ = AXIsProcessTrustedWithOptions(options)
                }
                return AccessResponse(ok: true, message: "Permission request scheduled on this Mac. Approve Latch for Agents Access only in System Settings. No app unlocked.")
            }
            guard let app = request.app else { throw AccessError.denied("Missing app.") }
            try gate.check(app) // Must precede both app discovery and AX permission checks.
            guard AXIsProcessTrusted() else { throw AccessError.denied("Grant Device Control and Data Access to Latch for Agents Access on this Mac first.") }
            let running = try gate.perform(app) {
                let matches = NSRunningApplication.runningApplications(withBundleIdentifier: app)
                guard matches.count == 1, let match = matches.first,
                      match.bundleURL?.path == AccessGate.appPaths[app] else {
                    throw AccessError.denied("Open the genuine system app first, after any required Latch for Agents grant.")
                }
                return match
            }
            let root = AXUIElementCreateApplication(running.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.25)
            let deadline = ProcessInfo.processInfo.systemUptime + 2
            func checked<T>(_ element: AXUIElement = root, _ body: () throws -> T) throws -> T {
                guard ProcessInfo.processInfo.systemUptime < deadline, !running.isTerminated else {
                    throw AccessError.denied("Inspection exceeded its time limit or the app exited. Use a smaller subtree.")
                }
                return try gate.perform(app) {
                    var pid: pid_t = 0
                    guard AXUIElementGetPid(element, &pid) == .success, pid == running.processIdentifier else {
                        throw AccessError.denied("Element no longer belongs to the requested app.")
                    }
                    return try body()
                }
            }
            func attribute(_ element: AXUIElement, _ name: String) throws -> CFTypeRef? {
                try checked(element) {
                    var value: CFTypeRef?
                    let result = AXUIElementCopyAttributeValue(element, name as CFString, &value)
                    if result == .noValue || result == .attributeUnsupported { return nil }
                    guard result == .success else { throw AccessError.denied("Accessibility read failed. No partial data returned.") }
                    return value
                }
            }
            func children(_ element: AXUIElement) throws -> (count: Int, elements: [AXUIElement]) {
                try checked(element) {
                    var count: CFIndex = 0
                    let result = AXUIElementGetAttributeValueCount(element, kAXChildrenAttribute as CFString, &count)
                    if result == .noValue || result == .attributeUnsupported { return (0, []) }
                    guard result == .success, count >= 0 else { throw AccessError.denied("Cannot inspect element children.") }
                    guard count > 0 else { return (0, []) }
                    var values: CFArray?
                    guard AXUIElementCopyAttributeValues(element, kAXChildrenAttribute as CFString, 0, min(256, count), &values) == .success,
                          let elements = values as? [AXUIElement] else { throw AccessError.denied("Cannot read bounded element children.") }
                    return (count, elements)
                }
            }
            if request.action == "focus" {
                let activated = try checked { running.activate(options: []) }
                guard activated else { throw AccessError.denied("Could not activate the requested app.") }
                return AccessResponse(ok: true, message: "Requested app activated after checking Latch for Agents.")
            }
            var target = root
            let basePath = request.path ?? []
            for index in basePath {
                let items = try children(target).elements
                guard items.indices.contains(index) else { throw AccessError.denied("Stale element path. Inspect again.") }
                target = items[index]
            }
            if request.action == "search" {
                let role = try attribute(target, kAXRoleAttribute) as? String
                let subrole = try attribute(target, kAXSubroleAttribute) as? String
                guard role == kAXTextFieldRole, subrole == kAXSearchFieldSubrole else {
                    throw AccessError.denied("Search can only set a native search field, never a message composer.")
                }
                try checked(target) {
                    guard AXUIElementSetAttributeValue(target, kAXValueAttribute as CFString, request.value! as CFString) == .success else {
                        throw AccessError.denied("The native search field did not accept the value.")
                    }
                }
                return AccessResponse(ok: true, message: "Search field updated. No message sent.")
            }
            if request.action == "select" {
                let role = try attribute(target, kAXRoleAttribute) as? String
                guard role == kAXRowRole else { throw AccessError.denied("Only native rows can be selected; buttons and send actions are prohibited.") }
                try checked(target) {
                    guard AXUIElementSetAttributeValue(target, kAXSelectedAttribute as CFString, kCFBooleanTrue) == .success else {
                        throw AccessError.denied("The row does not support native selection.")
                    }
                }
                return AccessResponse(ok: true, message: "Row selected under the existing Latch for Agents grant.")
            }
            var nodes: [AccessNode] = []
            var queue: [(AXUIElement, [Int])] = [(target, basePath)]
            var cursor = 0
            while cursor < queue.count, nodes.count < 64 {
                let (element, path) = queue[cursor]
                cursor += 1
                let role = try attribute(element, kAXRoleAttribute) as? String ?? "unknown"
                let subrole = try attribute(element, kAXSubroleAttribute) as? String
                // Secure text is never read, even if an app mislabels it elsewhere.
                let readable = request.action == "inspect" && subrole != kAXSecureTextFieldSubrole
                func text(_ name: String) throws -> String? {
                    guard readable, let value = try attribute(element, name) else { return nil }
                    if let string = value as? String { return String(string.prefix(512)) }
                    if name == kAXValueAttribute, let number = value as? NSNumber { return number.stringValue }
                    return nil
                }
                let title = try text(kAXTitleAttribute)
                let value = try text(kAXValueAttribute)
                let description = try text(kAXDescriptionAttribute)
                let childInfo = try children(element)
                nodes.append(AccessNode(path: path, role: role, subrole: subrole, title: title, value: value,
                                        description: description, children: childInfo.count))
                if path.count < AccessGate.pathLimit {
                    for (index, child) in childInfo.elements.enumerated() where queue.count < 256 {
                        queue.append((child, path + [index]))
                    }
                }
            }
            try gate.check(app) // Never release a partial tree after revocation or Latch for Agents failure.
            let truncated = cursor < queue.count || nodes.contains(where: { $0.children > 256 || ($0.path.count == AccessGate.pathLimit && $0.children > 0) })
            return AccessResponse(ok: true, message: truncated ? "Bounded subtree; inspect a child path for more. Text capped at 512 characters per field." : "Subtree inspected. Text capped at 512 characters per field.", nodes: nodes)
        } catch let error as AccessError {
            return AccessResponse(ok: false, message: error.localizedDescription)
        } catch {
            return AccessResponse(ok: false, message: "Native operation failed. No app data returned.")
        }
    }
}
