import SwiftUI
import AppKit
import LatchCore

private let accent = Color(red: 0.40, green: 0.35, blue: 0.93)
private let ink = Color(red: 0.12, green: 0.15, blue: 0.23)

struct RootView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 26) {
                HStack(spacing: 10) {
                    Image(systemName: "lock.square.fill").font(.system(size: 30)).foregroundStyle(.white)
                    Text("Latch for Agents").font(.system(size: 26, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                }
                Text("A little privacy.\nA lot of peace of mind.")
                    .font(.system(size: 19, weight: .medium)).foregroundStyle(.white.opacity(0.8)).lineSpacing(5)
                Spacer()
                Label(model.configured ? "Lives on this Mac" : "Private by design", systemImage: "desktopcomputer")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                Text("No cloud. No account.\nYour credentials stay in Keychain.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.5)).lineSpacing(4)
            }
            .padding(28).frame(width: 232).frame(maxHeight: .infinity)
            .background(LinearGradient(colors: [ink, Color(red: 0.20, green: 0.17, blue: 0.37)], startPoint: .topLeading, endPoint: .bottomTrailing))
            VStack(spacing: 0) {
                if let fatal = model.fatalError {
                    VStack(alignment: .leading, spacing: 18) {
                        Image(systemName: "exclamationmark.shield.fill").font(.system(size: 40)).foregroundStyle(.orange)
                        Text("Protection could not start").font(.title2.bold())
                        Text(fatal).textSelection(.enabled)
                        Text("Do not rely on Latch for Agents until this is resolved. Use macOS Lock Screen to protect the whole session.").foregroundStyle(.secondary)
                    }.padding(36)
                } else if !model.configured { SetupView(model: model) }
                else if model.settingsOpen { SettingsView(model: model) }
                else { AuthenticationView(model: model) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .tint(accent)
        .frame(width: 860, height: 660)
        .preferredColorScheme(.light)
    }
}

private struct ErrorNote: View {
    @ObservedObject var model: AppModel
    var body: some View {
        ForEach(model.identityWarnings.keys.sorted(), id: \.self) { id in
            Label(model.identityWarnings[id] ?? "Protection unavailable", systemImage: "exclamationmark.shield.fill")
                .font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        }
        if model.cooldown > 0 {
            Label("Too many attempts. Try again in \(model.cooldown)s.", systemImage: "timer")
                .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        } else if !model.error.isEmpty {
            Text(model.error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct SetupView: View {
    @ObservedObject var model: AppModel
    @State private var passcode = ""
    @State private var confirmation = ""
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label("WELCOME HOME", systemImage: "sparkle").font(.system(size: 11, weight: .bold)).tracking(2).foregroundStyle(accent)
            Text("Your apps.\nYour permission.").font(.system(size: 36, weight: .semibold, design: .rounded))
            Text(model.initialApps.isEmpty ? "Create a passcode to protect your settings. Then choose the apps you want to lock." : "Create a passcode to protect Messages and your settings. You can add more apps anytime.")
                .foregroundStyle(.secondary).lineSpacing(4)
            VStack(spacing: 12) {
                SecureField("Passcode or phrase, at least 8 characters", text: $passcode).focused($focused).accessibilityIdentifier("setup-passcode")
                SecureField("Confirm passcode", text: $confirmation).onSubmit(create).accessibilityIdentifier("setup-confirmation")
            }.textFieldStyle(.roundedBorder).controlSize(.large)
            ErrorNote(model: model)
            Button(action: create) { Text(model.initialApps.isEmpty ? "Create passcode" : "Protect Messages").frame(maxWidth: .infinity) }
                .accessibilityIdentifier("setup-submit")
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(passcode.count < 8 || confirmation.isEmpty)
            Text("Keep your passcode somewhere safe. Latch for Agents cannot recover it. Touch ID is available only when this Mac has compatible hardware.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Latch for Agents hides app windows. It does not encrypt app data or block notification previews, automation, or an administrator. Use macOS Lock Screen for stronger protection.")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(40).onAppear { focused = true }
    }
    private func create() { model.setup(passcode, confirmation: confirmation); passcode = ""; confirmation = "" }
}

private struct AuthenticationView: View {
    @ObservedObject var model: AppModel
    @State private var passcode = ""
    @FocusState private var focused: Bool
    private var title: String {
        switch model.destination {
        case .settings: return "Your settings are locked."
        case .app(let id): return "\(model.apps.first(where: { $0.id == id })?.name ?? "This app") is locked."
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ZStack {
                RoundedRectangle(cornerRadius: 22).fill(accent.opacity(0.10)).frame(width: 78, height: 78)
                Image(systemName: "lock.fill").font(.system(size: 32, weight: .medium)).foregroundStyle(accent)
            }
            Text(title).font(.system(size: 30, weight: .semibold, design: .rounded)).accessibilityIdentifier("auth-title")
            Text("A moment for privacy. Authenticate to continue.").foregroundStyle(.secondary)
            SecureField("Enter your passcode", text: $passcode)
                .accessibilityIdentifier("auth-passcode")
                .textFieldStyle(.roundedBorder).controlSize(.large).focused($focused)
                .onSubmit(unlock).disabled(model.busy || model.cooldown > 0)
            ErrorNote(model: model)
            Button(action: unlock) { Text("Unlock").frame(maxWidth: .infinity) }
                .accessibilityIdentifier("auth-submit")
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(passcode.isEmpty || model.busy || model.cooldown > 0)
            if let name = model.biometricName {
                Button { passcode = ""; model.biometrics() } label: { Label("Use \(name)", systemImage: "touchid").frame(maxWidth: .infinity) }
                    .accessibilityIdentifier("auth-biometric")
                    .controlSize(.large).disabled(model.busy || model.cooldown > 0)
            }
            if model.busy { ProgressView().controlSize(.small) }
            Button("Not now") { model.hideWindow?() }.accessibilityIdentifier("auth-cancel").buttonStyle(.plain).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Label("Automatically locks after inactivity", systemImage: "clock.badge.checkmark")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(40).onAppear { focused = true }
            .onChange(of: model.destination) { _, _ in passcode = ""; focused = true }
            .onDisappear { passcode = "" }
    }
    private func unlock() {
        guard !passcode.isEmpty, !model.busy, model.cooldown == 0 else { return }
        let entered = passcode; passcode = ""; model.authenticate(entered)
    }
}

private struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var tab = 0
    @State private var newPasscode = ""
    @State private var confirmation = ""
    @State private var quitConfirmation = false
    @State private var remove: ProtectedApp?
    @State private var tokenConfirmation = false
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Make yourself private.").font(.system(size: 26, weight: .semibold, design: .rounded))
                    Text("Settings lock after 60 seconds idle or 2 minutes open.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { model.requestSettings() } label: { Image(systemName: "lock.fill") }.accessibilityIdentifier("lock-settings").help("Lock settings")
            }
            Picker("Settings section", selection: $tab) {
                Text("Apps").tag(0); Text("Security").tag(1); Text("Remote access").tag(2)
            }.pickerStyle(.segmented).accessibilityIdentifier("settings-tabs")
            ErrorNote(model: model)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if tab == 0 { appsSection }
                    if tab == 1 { securitySection }
                    if tab == 2 { remoteSection }
                }.padding(.vertical, 4)
            }
            HStack {
                Label("Protection is running", systemImage: "checkmark.shield.fill").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Lock everything") { model.lockAll() }.accessibilityIdentifier("lock-everything").controlSize(.small)
            }
        }.padding(28)
            .confirmationDialog("Quit Latch for Agents? Apps will no longer be protected until Latch for Agents starts again.", isPresented: $quitConfirmation) {
                Button("Quit and stop protection", role: .destructive) { model.quit() }
            }
            .confirmationDialog("Allow temporary remote access to all currently protected apps?", isPresented: $tokenConfirmation) {
                Button("Create token valid for \(AgentTokenLifetime.description(for: model.agentLifetimeSeconds))") { model.issueToken() }
                    .accessibilityIdentifier("confirm-create-token")
            } message: {
                Text("Anyone with this token and access to your Mac account can unlock those apps for up to 5 minutes per request. Only share it with a trusted agent. It cannot change settings.")
            }
            .confirmationDialog("Stop protecting \(remove?.name ?? "this app")?", isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } })) {
                if let app = remove { Button("Remove protection", role: .destructive) { model.removeApp(app.id); remove = nil } }
            }
            .onDisappear { newPasscode = ""; confirmation = "" }
    }
    private var appsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("PROTECTED APPS").font(.system(size: 11, weight: .bold)).tracking(1.4).foregroundStyle(.secondary)
                Spacer()
                Button { model.addApp() } label: { Label("Add app", systemImage: "plus") }.accessibilityIdentifier("add-app")
            }
            if model.apps.isEmpty { Text("Add an app to start protecting it.").foregroundStyle(.secondary) }
            ForEach(model.apps) { app in
                HStack(spacing: 12) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.name).font(.headline).accessibilityIdentifier("protected-app-\(app.id)")
                        Text(model.identityWarnings[app.id] != nil ? "Protection unavailable" : (model.unlocked.contains(app.id) ? "Unlocked until idle" : "Locked")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { model.unlocked.contains(app.id) ? model.lock(app.id) : model.requestUnlock(app) } label: {
                        Image(systemName: model.unlocked.contains(app.id) ? "lock.open" : "lock")
                    }.accessibilityIdentifier("toggle-app-\(app.id)").help(model.unlocked.contains(app.id) ? "Lock now" : "Authenticate to open")
                    Button { remove = app } label: { Image(systemName: "minus.circle") }.accessibilityIdentifier("remove-app-\(app.id)").buttonStyle(.plain).foregroundStyle(.secondary).help("Remove protection")
                }.padding(14).background(.background, in: RoundedRectangle(cornerRadius: 14))
            }
            Divider()
            Text("Lock after inactivity").font(.headline)
            Picker("Timeout", selection: Binding(get: { model.timeout }, set: { model.saveTimeout($0) })) {
                Text("15 seconds").tag(15.0); Text("30 seconds").tag(30.0)
                Text("1 minute").tag(60.0); Text("2 minutes").tag(120.0)
                Text("5 minutes").tag(300.0); Text("10 minutes").tag(600.0)
                Text("15 minutes").tag(900.0); Text("30 minutes").tag(1800.0)
                Text("60 minutes").tag(3600.0)
            }.accessibilityIdentifier("inactivity-timeout")
            Text("Each app has its own timer. Using another app does not keep it unlocked. Sleep, screen lock, and switching users lock everything immediately.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Changing protection settings revokes any remote token.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private var securitySection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Passcode & authentication", systemImage: "key.fill").font(.headline)
            Text(model.biometricName.map { "\($0) is available on this Mac." } ?? "Biometric authentication is not available in this session.")
                .font(.callout).foregroundStyle(.secondary)
            SecureField("New passcode or phrase", text: $newPasscode).accessibilityIdentifier("new-passcode")
            SecureField("Confirm new passcode", text: $confirmation).accessibilityIdentifier("new-confirmation")
            Button("Update passcode") {
                model.changePasscode(newPasscode, confirmation: confirmation); newPasscode = ""; confirmation = ""
            }.accessibilityIdentifier("change-passcode").disabled(newPasscode.count < 8 || confirmation.isEmpty)
            Divider()
            LockoutSettingsView(model: model)
            Text("Latch for Agents protects window access, not files, notifications, Spotlight, Dock previews, screen sharing, AppleScript, or other automation. It is not a security boundary against someone controlling your macOS account.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Quit Latch for Agents…", role: .destructive) { quitConfirmation = true }
        }.textFieldStyle(.roundedBorder)
    }
    private var remoteSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("A small key for a trusted agent.", systemImage: "terminal.fill").font(.headline)
            Text("Remote access is optional. Create a temporary token for an agent running on this Mac. No network port is opened.")
                .font(.callout).foregroundStyle(.secondary)
            AgentLifetimeSettingsView(model: model)
            if let expiry = model.agentExpiry, expiry > model.now {
                Label("Token expires \(expiry.formatted(date: .abbreviated, time: .shortened))", systemImage: "clock").foregroundStyle(accent)
                    .accessibilityIdentifier("token-expiry")
                Button("Revoke token & lock apps", role: .destructive) { model.revokeToken() }
            } else { Text("No active remote token").font(.callout).foregroundStyle(.secondary) }
            Button("Create temporary token…") { tokenConfirmation = true }
                .accessibilityIdentifier("create-token")
                .buttonStyle(.borderedProminent)
            if let token = model.issuedToken {
                Text("Shown only during this settings session. Store it securely.").font(.caption).foregroundStyle(.secondary)
                Text(token).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).accessibilityIdentifier("issued-token")
                    .padding(12).background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
            Divider()
            Text("How it works").font(.headline)
            Text("New tokens remain reusable for \(AgentTokenLifetime.description(for: model.agentLifetimeSeconds)). They only unlock apps protected at creation. Your app inactivity lock is \(AgentTokenLifetime.description(for: Int(model.timeout))). Each remote unlock is also capped at 5 minutes. Tokens never unlock settings. Revoking a token locks all apps.")
                .font(.callout).foregroundStyle(.secondary)
            Text("latchctl unlock \(ProtectedApp.messages.id) --token-stdin\n\nlatchctl lock\nlatchctl status")
                .font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
            Text("Passcodes can also be entered in a terminal without appearing in shell history. Never place passcodes or tokens in command arguments, chat, or logs.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
