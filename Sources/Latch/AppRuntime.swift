import Foundation
import LatchCore

/// E2E uses the same UI and enforcement code, but a separate compile target, bundle ID,
/// vault, socket, and setup marker. Production never recognizes test launch arguments.
struct AppRuntime {
    let directory: URL
    let storage: VaultStorage
    let initialApps: [ProtectedApp]

    init() {
        #if LATCH_E2E
        let arguments = ProcessInfo.processInfo.arguments
        guard Bundle.main.bundleIdentifier == "com.ronintechnologies.LatchForAgents.E2E",
              let flag = arguments.firstIndex(of: "--e2e-run"), arguments.indices.contains(flag + 1),
              let run = UUID(uuidString: arguments[flag + 1]) else {
            fatalError("The E2E target requires its isolated bundle and a test run UUID.")
        }
        directory = URL(fileURLWithPath: "/tmp/latch-agents-e2e-\(getuid())/\(run.uuidString)", isDirectory: true)
        storage = E2EStorage(url: directory.appendingPathComponent("test-vault.json"))
        initialApps = []
        #else
        directory = LatchPaths.directory
        storage = KeychainStorage()
        initialApps = [.messages]
        #endif
    }
}

#if LATCH_E2E
/// Test credentials only. No code in the production binary can instantiate this type.
private final class E2EStorage: VaultStorage {
    let url: URL
    init(url: URL) { self.url = url }
    func load() throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }
    func save(_ data: Data) throws {
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
#endif
