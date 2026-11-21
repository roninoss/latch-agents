import Foundation
import LatchCore

public enum CredentialMode: Equatable {
    case passcodeTTY, passcodeStdin, tokenStdin, tokenKeychain

    public var isToken: Bool { self == .tokenStdin || self == .tokenKeychain }
}

/// Parse all arguments before any credential lookup or local request.
public enum ControlCommand {
    case help
    case tokenCheck(allowInteraction: Bool)
    case control(IPCRequest, credential: CredentialMode?)

    public static func resultMessage(_ response: IPCResponse, credential: CredentialMode?) -> String {
        // A server response must not echo a submitted credential into terminal output or logs.
        guard credential != nil else { return response.message }
        return response.ok ? "App access granted. Inactivity and the remote duration limit still apply." : "Unlock was rejected. Check the credential, token expiry and scope, revocation, and cooldown in Latch for Agents."
    }

    public static func parse(_ arguments: [String]) throws -> ControlCommand {
        var args = arguments
        guard !args.isEmpty else { return .help }
        let action = args.removeFirst()
        if ["help", "--help", "-h"].contains(action) { return .help }
        if action == "token-check" {
            guard args.isEmpty || args == ["--authorize"] else {
                throw LatchError.message("Use latchctl token-check [--authorize]. No token is printed and no apps are unlocked.")
            }
            return .tokenCheck(allowInteraction: !args.isEmpty)
        }
        var request = IPCRequest(action: action)
        var mode: CredentialMode?
        switch action {
        case "status":
            guard args.isEmpty else { throw LatchError.message("status takes no arguments.") }
        case "lock":
            guard args.count <= 1 else { throw LatchError.message("lock takes at most one bundle ID.") }
            request.app = args.first
        case "unlock":
            guard !args.isEmpty, !args[0].hasPrefix("--") else {
                throw LatchError.message("Specify the protected app's bundle ID.")
            }
            request.app = args.removeFirst()
            mode = .passcodeTTY
            while !args.isEmpty {
                let flag = args.removeFirst()
                switch flag {
                case "--seconds":
                    guard request.seconds == nil, !args.isEmpty,
                          let seconds = Int(args.removeFirst()), (1...300).contains(seconds) else {
                        throw LatchError.message("Duration must be specified once, from 1 to 300 seconds.")
                    }
                    request.seconds = seconds
                case "--token-stdin", "--passcode-stdin", "--token-keychain":
                    guard mode == .passcodeTTY else { throw LatchError.message("Choose one credential mode.") }
                    mode = flag == "--token-keychain" ? .tokenKeychain : (flag == "--token-stdin" ? .tokenStdin : .passcodeStdin)
                default:
                    throw LatchError.message("Unknown option. Run latchctl help.")
                }
            }
        default:
            throw LatchError.message("Unknown command. Run latchctl help.")
        }
        return .control(request, credential: mode)
    }
}
