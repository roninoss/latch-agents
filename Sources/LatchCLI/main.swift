import Foundation
import Darwin
import LatchCore
import LatchAgent

func usage() -> Never {
    print("""
    Usage:
      latchctl status
      latchctl lock [bundle-id]
      latchctl unlock bundle-id [--seconds 1..300] [--token-keychain | --token-stdin | --passcode-stdin]
      latchctl token-check [--authorize]

    --token-keychain reads Latch for Agents Token from the current user's login Keychain.
    token-check verifies readability and format only, without printing the token or unlocking apps.
    --authorize permits a macOS Keychain approval prompt. Other Keychain reads fail if approval is needed.
    Unlock prompts for a hidden passcode by default. stdin modes read one line.
    Tokens must first be created in authenticated Latch for Agents settings.
    Credentials are never accepted as command arguments or environment variables.
    Remote unlocks do not open an app or unlock settings.
    """)
    exit(0)
}

func secretFromTTY() throws -> String {
    var buffer = [CChar](repeating: 0, count: 1025)
    defer { buffer.withUnsafeMutableBytes { _ = memset_s($0.baseAddress!, $0.count, 0, $0.count) } }
    guard readpassphrase("Latch for Agents passcode: ", &buffer, buffer.count, RPP_REQUIRE_TTY) != nil else {
        throw LatchError.message("No interactive terminal. Use --passcode-stdin or --token-stdin with a secure credential source.")
    }
    return String(cString: buffer)
}

func secretFromStdin() throws -> String {
    // Bound input without slurping a file or waiting for EOF on a pipe.
    var bytes: [UInt8] = []
    while bytes.count <= 1024 {
        var byte: UInt8 = 0
        let count = Darwin.read(STDIN_FILENO, &byte, 1)
        if count == 0 || byte == 10 { break }
        guard count > 0 else { throw LatchError.message("Cannot read the credential.") }
        bytes.append(byte)
    }
    guard !bytes.isEmpty, bytes.count <= 1024, let value = String(bytes: bytes, encoding: .utf8) else {
        throw LatchError.message("Expected one UTF-8 credential, at most 1024 bytes.")
    }
    return value
}

// Do not allow a core dump to persist credentials from this short lived process.
var coreLimit = rlimit(rlim_cur: 0, rlim_max: 0)
_ = setrlimit(RLIMIT_CORE, &coreLimit)

do {
    switch try ControlCommand.parse(Array(CommandLine.arguments.dropFirst())) {
    case .help:
        usage()
    case .tokenCheck(let allowInteraction):
        _ = try KeychainToken().read(allowInteraction: allowInteraction)
        print("Keychain token is readable and has the expected format. Expiry and app scope were not checked. No apps unlocked.")
    case .control(var request, let mode):
        if let mode {
            let secret: String
            switch mode {
            case .tokenKeychain: secret = try KeychainToken().read()
            case .passcodeTTY: secret = try secretFromTTY()
            case .tokenStdin, .passcodeStdin: secret = try secretFromStdin()
            }
            if mode.isToken { request.token = secret } else { request.passcode = secret }
        }
        let response = try LocalClient.send(request)
        print(ControlCommand.resultMessage(response, credential: mode))
        exit(response.ok ? 0 : 1)
    }
} catch {
    fputs("\(error.localizedDescription)\n", stderr)
    exit(1)
}
