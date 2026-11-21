import AppKit
import SwiftUI
import LocalAuthentication
import LatchCore

@MainActor
final class AppModel: ObservableObject {
    enum Destination: Equatable { case settings, app(String) }
    @Published var configured = false
    @Published var fatalError: String?
    @Published var error = ""
    @Published var busy = false
    @Published var cooldown = 0
    @Published var apps: [ProtectedApp] = []
    @Published var identityWarnings: [String: String] = [:]
    @Published var timeout: Double = 300
    @Published var lockoutPolicy = LockoutPolicy.default
    @Published var unlocked: Set<String> = []
    @Published var settingsOpen = false
    @Published var destination: Destination = .settings
    @Published var biometricName: String?
    @Published var agentExpiry: Date?
    @Published var agentLifetimeSeconds = AgentTokenLifetime.defaultSeconds
    @Published var issuedToken: String?
    @Published var now = Date()

    var showWindow: (() -> Void)?
    var hideWindow: (() -> Void)?
    var setCurtain: ((Bool) -> Void)?
    private(set) var permitsTermination = false
    private var vault: Vault?
    private var engine = LockEngine()
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var settingsGrant = SettingsGrant()
    private var curtainDeadline: TimeInterval = 0
    private var authContext: LAContext?
    private var authGeneration = 0
    private var agentDeadline: TimeInterval?
    private let runtime = AppRuntime()
    private lazy var server = LocalServer(directory: runtime.directory)
    private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var inputIdle: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: UInt32.max)!)
    }
    private var marker: URL { runtime.directory.appendingPathComponent("configured") }
    var initialApps: [ProtectedApp] { runtime.initialApps }

    func start() {
        do {
            try server.start { [weak self] request, reply in
                Task { @MainActor in
                    guard let self else { reply(IPCResponse(ok: false, message: "Latch for Agents is stopping.")); return }
                    reply(self.handle(request))
                }
            }
            vault = try Vault(storage: runtime.storage)
            if vault?.state == nil && FileManager.default.fileExists(atPath: marker.path) {
                throw LatchError.message("Latch for Agents was previously configured but its Keychain item is missing. Setup is disabled to prevent an accidental reset. Restore the Keychain item before continuing.")
            }
            try vault?.migrateMessagesIdentity()
            configured = vault?.state != nil
            if configured { try writeMarker() }
            refresh()
            let context = LAContext()
            if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) {
                biometricName = context.biometryType == .touchID ? "Touch ID" : "Biometrics"
            }
            let center = NSWorkspace.shared.notificationCenter
            for event in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didLaunchApplicationNotification] {
                observers.append(center.addObserver(forName: event, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.tick() }
                })
            }
            for event in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.didWakeNotification] {
                observers.append(center.addObserver(forName: event, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.lockAll() }
                })
            }
            observers.append(center.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.permitsTermination = true; self?.lockAll() }
            })
            observers.append(DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.lockAll() }
            })
            timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
            RunLoop.main.add(timer!, forMode: .common)
            if !configured || !identityWarnings.isEmpty { showWindow?() }
            tick()
        } catch {
            if error.localizedDescription.contains("Another Latch for Agents instance") { permitsTermination = true; NSApp.terminate(nil); return }
            fatalError = error.localizedDescription
            showWindow?()
        }
    }

    private func writeMarker() throws {
        try Data("Latch for Agents configured. Security state is in Keychain.\n".utf8).write(to: marker, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: marker.path)
    }
    private func refresh() {
        guard let state = vault?.state else { return }
        apps = state.apps; timeout = state.inactivitySeconds; agentExpiry = state.agent?.expires
        lockoutPolicy = state.lockoutPolicy
        agentLifetimeSeconds = state.agentLifetimeSeconds
        identityWarnings = Dictionary(uniqueKeysWithValues: apps.compactMap { app in
            let installedID = Bundle(path: app.path)?.bundleIdentifier
            let resolved = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.id)
            guard installedID != app.id && resolved.flatMap({ Bundle(url: $0)?.bundleIdentifier }) != app.id else { return nil }
            return (app.id, "\(app.name) is not protected: its saved app identity cannot be found. Remove it and add the installed app again.")
        })
        if let expiry = agentExpiry, agentDeadline == nil {
            agentDeadline = uptime + AgentTokenLifetime.remaining(expires: expiry, issuedLifetime: state.agent?.lifetimeSeconds)
        }
        if agentExpiry == nil { agentDeadline = nil }
        unlocked = Set(engine.grants.keys)
    }

    func setup(_ passcode: String, confirmation: String) {
        guard passcode == confirmation else { error = "The passcodes do not match."; return }
        perform {
            try vault!.setup(passcode: passcode, initialApps: runtime.initialApps)
            // Mark configured before disk IO: a marker error must never expose setup again.
            configured = true
            try writeMarker()
            refresh()
            openSettingsGrant()
            tick()
        }
    }

    private func refreshAppGrants() {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        engine.tick(now: uptime, foreground: front, inputIdle: inputIdle, timeout: timeout)
        let active = Set(engine.grants.keys)
        if active != unlocked { unlocked = active }
    }

    private func tick() {
        guard configured, fatalError == nil else { return }
        now = Date()
        cooldown = Int(ceil(vault?.remaining() ?? 0))
        refreshAppGrants()
        if settingsOpen && !settingsGrant.isValid(now: uptime, idle: inputIdle) { sealSettings() }
        var frontLocked: NSRunningApplication?
        for app in apps where !engine.isUnlocked(app.id) {
            for running in NSRunningApplication.runningApplications(withBundleIdentifier: app.id) where !running.isTerminated {
                if running.isActive { frontLocked = running }
                if !running.isHidden {
                    // Cover the transition before asking macOS to hide the application's windows.
                    if running.isActive { curtainDeadline = uptime + 0.3; setCurtain?(true) }
                    running.hide()
                }
            }
        }
        if let running = frontLocked, let id = running.bundleIdentifier {
            if destination != .app(id) || settingsOpen { cancelAuthentication(); destination = .app(id); sealSettings(); error = "" }
            showWindow?()
        }
        // Keep the curtain if a protected app refuses to hide, even behind Latch for Agents itself.
        // Window metadata needs no Screen Recording permission; no pixels or titles are read.
        let visibleWindows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let visibleOwners = Set(visibleWindows.compactMap { entry -> pid_t? in
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { return nil }
            return (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
        })
        let stillVisible = apps.contains { app in
            !engine.isUnlocked(app.id) && NSRunningApplication.runningApplications(withBundleIdentifier: app.id).contains {
                !$0.isHidden && ($0.isActive || visibleOwners.contains($0.processIdentifier))
            }
        }
        setCurtain?(stillVisible || uptime < curtainDeadline)
        if stillVisible { showWindow?() }
    }

    func requestSettings() {
        cancelAuthentication(); sealSettings(); destination = .settings; error = ""; showWindow?()
    }
    func requestUnlock(_ app: ProtectedApp) {
        cancelAuthentication(); sealSettings(); destination = .app(app.id); error = ""; showWindow?()
    }
    func closedWindow() { cancelAuthentication(); sealSettings(); issuedToken = nil; error = "" }
    private func cancelAuthentication() { authGeneration += 1; authContext?.invalidate(); authContext = nil; busy = false }
    private func sealSettings() { settingsOpen = false; settingsGrant.revoke(); issuedToken = nil }
    private func openSettingsGrant() { settingsOpen = true; settingsGrant.issue(now: uptime); destination = .settings }
    private func requireSettings() throws {
        guard settingsOpen, settingsGrant.isValid(now: uptime, idle: inputIdle) else {
            sealSettings(); throw LatchError.message("Authenticate again to change settings.")
        }
    }
    func authenticate(_ passcode: String) {
        guard !busy, let vault else { return }
        perform {
            guard try vault.verify(passcode: passcode) else { throw LatchError.message("That passcode was not correct.") }
            authenticated()
        }
    }
    func biometrics() {
        guard !busy, let vault else { return }
        do { try vault.requireReady() } catch { self.error = error.localizedDescription; return }
        let context = LAContext()
        context.localizedFallbackTitle = ""
        context.touchIDAuthenticationAllowableReuseDuration = 0
        authContext = context
        busy = true; error = ""
        let generation = authGeneration
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Unlock access in Latch for Agents") { [weak self] success, failure in
            Task { @MainActor in
                guard let self, self.authGeneration == generation, let vault = self.vault else { return }
                self.busy = false; self.authContext = nil
                self.perform {
                    // An IPC attempt may have started a cooldown while the system sheet was open.
                    try vault.requireReady()
                    if success { try vault.authenticationSucceeded(); self.authenticated() }
                    else {
                        let code = (failure as? LAError)?.code
                        if code == .authenticationFailed || code == .biometryLockout { try vault.biometricFailed() }
                        if code != .userCancel && code != .appCancel && code != .systemCancel {
                            throw LatchError.message(failure?.localizedDescription ?? "Biometric authentication failed.")
                        }
                    }
                }
            }
        }
    }
    private func authenticated() {
        error = ""
        switch destination {
        case .settings: openSettingsGrant()
        case .app(let id):
            engine.unlock(id, now: uptime); refresh(); hideWindow?(); launchApp(id)
        }
    }
    private func launchApp(_ id: String) {
        guard let app = apps.first(where: { $0.id == id }) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        // Resolve by bundle ID rather than trusting a stale path saved in settings.
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id), Bundle(url: url)?.bundleIdentifier == id else {
            engine.lock(id); refresh(); error = "\(app.name) could not be found."; showWindow?(); return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] _, failure in
            if let failure { Task { @MainActor in self?.engine.lock(id); self?.refresh(); self?.error = failure.localizedDescription; self?.showWindow?() } }
        }
    }
    func lockAll() {
        cancelAuthentication(); sealSettings(); engine.lockAll(); refresh()
        for app in apps { for running in NSRunningApplication.runningApplications(withBundleIdentifier: app.id) { running.hide() } }
        tick()
    }
    func lock(_ id: String) { engine.lock(id); refresh(); tick() }
    func saveTimeout(_ value: Double) {
        perform { try requireSettings(); try vault!.update(apps: apps, inactivity: value); engine.lockAll(); refresh(); tick() }
    }
    @discardableResult
    func saveLockoutPolicy(_ policy: LockoutPolicy) -> Bool {
        perform {
            try requireSettings()
            try vault!.updateLockoutPolicy(policy)
            issuedToken = nil
            engine.lockAll()
            refresh()
            tick()
        }
        return error.isEmpty
    }
    func addApp() {
        perform { try requireSettings() }
        guard settingsOpen else { return }
        let picker = NSOpenPanel()
        picker.title = "Choose an app to protect"
        picker.prompt = "Protect app"
        picker.allowedContentTypes = [.applicationBundle]
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        picker.allowsMultipleSelection = false
        guard let parent = NSApp.keyWindow else { error = "Open Latch for Agents settings before choosing an app."; return }
        // A standalone normal-level panel could sit behind Latch for Agents's floating window.
        // Attach it as a sheet so its controls are genuinely reachable.
        picker.beginSheetModal(for: parent) { [weak self] result in
            Task { @MainActor in
                guard let self, result == .OK, let url = picker.url else { return }
                self.perform {
                    try self.requireSettings()
                    guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { throw LatchError.message("Choose a macOS application.") }
                    let excluded = [Bundle.main.bundleIdentifier ?? "com.ronintechnologies.LatchForAgents", "com.ronintechnologies.LatchForAgents", "com.apple.finder", "com.apple.systempreferences", "com.apple.loginwindow", "com.apple.dock"]
                    guard !excluded.contains(id) else { throw LatchError.message("This system or recovery app cannot be protected.") }
                    guard !self.apps.contains(where: { $0.id == id }) else { throw LatchError.message("This app is already protected.") }
                    let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? url.deletingPathExtension().lastPathComponent
                    try self.vault!.update(apps: self.apps + [ProtectedApp(id: id, name: name, path: url.path)], inactivity: self.timeout)
                    self.refresh(); self.tick()
                }
            }
        }
    }
    func removeApp(_ id: String) {
        perform { try requireSettings(); try vault!.update(apps: apps.filter { $0.id != id }, inactivity: timeout); engine.lock(id); refresh() }
    }
    func changePasscode(_ value: String, confirmation: String) {
        perform {
            try requireSettings()
            guard value == confirmation else { throw LatchError.message("The passcodes do not match.") }
            try vault!.changePasscode(value); engine.lockAll(); refresh(); sealSettings(); error = "Passcode changed. Authenticate with your new passcode."
        }
    }
    @discardableResult
    func saveAgentLifetime(_ seconds: Int) -> Bool {
        perform {
            try requireSettings()
            try vault!.updateAgentLifetime(seconds)
            issuedToken = nil
            engine.lockAll()
            refresh()
            tick()
        }
        return error.isEmpty
    }
    func issueToken() {
        perform { try requireSettings()
            issuedToken = try vault!.issueAgent()
            agentDeadline = nil
            engine.lockAll()
            refresh()
            tick() }
    }
    func revokeToken() {
        perform { try requireSettings(); try vault!.revokeAgent(); issuedToken = nil; engine.lockAll(); refresh(); tick() }
    }
    func quit() {
        perform { try requireSettings(); lockAll(); permitsTermination = true; NSApp.terminate(nil) }
    }
    func requestQuitAuthentication() {
        requestSettings()
        error = "Authenticate, then use Quit Latch for Agents in Security settings."
    }
    private func perform(_ action: () throws -> Void) {
        error = ""
        do { try action() } catch { self.error = error.localizedDescription }
        cooldown = Int(ceil(vault?.remaining() ?? 0))
    }

    private func handle(_ request: IPCRequest) -> IPCResponse {
        do {
            guard fatalError == nil, configured, let vault else { throw LatchError.message("Finish setup in Latch for Agents first.") }
            switch request.action {
            case "status":
                refresh()
                refreshAppGrants()
                return IPCResponse(ok: identityWarnings.isEmpty, message: apps.map {
                    if let warning = identityWarnings[$0.id] { return "\($0.id): \(warning)" }
                    return "\($0.id): \(engine.isUnlocked($0.id) ? "unlocked" : "locked")"
                }.joined(separator: "\n"))
            case "lock":
                if let id = request.app {
                    guard apps.contains(where: { $0.id == id }) else { throw LatchError.message("This app is not protected.") }
                    lock(id)
                } else { lockAll() }
                guard identityWarnings.isEmpty else { throw LatchError.message(identityWarnings.values.sorted().joined(separator: "\n")) }
                return IPCResponse(ok: true, message: "Access revoked. App windows are being hidden.")
            case "unlock":
                guard !busy else { throw LatchError.message("An authentication request is already in progress.") }
                guard let id = request.app, apps.contains(where: { $0.id == id }) else { throw LatchError.message("Specify a protected app's bundle ID.") }
                refresh()
                guard identityWarnings[id] == nil else { throw LatchError.message("The protected app identity could not be verified.") }
                guard (request.passcode == nil) != (request.token == nil) else { throw LatchError.message("Provide exactly one credential.") }
                let seconds = min(300, max(1, request.seconds ?? 300))
                let accepted: Bool
                if let token = request.token {
                    guard let deadline = agentDeadline, uptime < deadline else { throw LatchError.message("No active agent token. Create one in authenticated settings.") }
                    accepted = try vault.verifyAgent(token, app: id)
                } else { accepted = try vault.verify(passcode: request.passcode!) }
                guard accepted else { throw LatchError.message("Authentication failed.") }
                engine.unlock(id, now: uptime, maximumDuration: Double(seconds)); refresh()
                if !settingsOpen && destination == .app(id) { hideWindow?() }
                // CLI grants access without activating the app or revealing it on the desktop.
                return IPCResponse(ok: true, message: "Unlocked \(id) for at most \(seconds) seconds. Inactivity can lock it sooner.")
            default: throw LatchError.message("Unknown command. Remote settings changes are not supported.")
            }
        } catch { return IPCResponse(ok: false, message: error.localizedDescription) }
    }
}
