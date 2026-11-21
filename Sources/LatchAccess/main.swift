import AppKit
import Darwin
import LatchAccessCore

// App mode owns the permission. CLI mode only talks to its local socket.
final class SetupDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var server: AccessSocket.Server?
    private let native = NativeAccess()

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let server = AccessSocket.Server()
            try server.start { [native] request in native.handle(request) }
            self.server = server
            showSetup()
        } catch {
            fputs("Latch for Agents Access could not start. Another instance may already be running.\n", stderr)
            NSApp.terminate(nil)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSetup()
        return true
    }

    private func showSetup() {
        if let window { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 355),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Latch for Agents Access Setup"
        window.isReleasedWhenClosed = false
        let text = NSTextField(wrappingLabelWithString: "1. Click Request Access below.\n\n2. In System Settings → Privacy & Security → Device Control and Data Access, enable Latch for Agents Access only. On older macOS versions, this is called Accessibility.\n\n3. Grant Accessibility only to the Latch for Agents Access app. Screen Recording, Full Disk Access, and Automation permissions are not needed.\n\n4. Grant temporary access to Messages in Latch for Agents before using the helper.\n\nThis helper checks Latch for Agents before and after native operations. It is not a sandbox against other programs under your account.")
        text.frame = NSRect(x: 24, y: 70, width: 512, height: 265)
        text.font = .systemFont(ofSize: 14)
        window.contentView?.addSubview(text)
        let request = NSButton(title: "Request Access", target: self, action: #selector(requestPermission))
        request.frame = NSRect(x: 24, y: 22, width: 150, height: 32)
        window.contentView?.addSubview(request)
        let settings = NSButton(title: "Open Settings", target: self, action: #selector(openSettings))
        settings.frame = NSRect(x: 190, y: 22, width: 150, height: 32)
        window.contentView?.addSubview(settings)
        self.window = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func requestPermission() { _ = native.handle(AccessRequest(action: "request-permission")) }
    @objc private func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

func usage() {
    print("""
    Usage:
      latch-access permissions
      latch-access request-permission
      latch-access focus com.apple.MobileSMS
      latch-access structure com.apple.MobileSMS [path]
      latch-access inspect com.apple.MobileSMS [path]
      latch-access search com.apple.MobileSMS path text
      latch-access select com.apple.MobileSMS path

    Paths are dot-separated child indices from a fresh structured inspection (example: 0.1.2).
    structure omits titles, values, and descriptions; use it before inspecting private content.
    Open ~/Applications/Latch for Agents Access.app first. It owns the native Accessibility permission.
    Messages operations require an existing Latch for Agents grant. This tool never unlocks an app.
    No screenshots, databases, arbitrary scripts, keystrokes, message sending, or settings changes.
    """)
}

var coreLimit = rlimit(rlim_cur: 0, rlim_max: 0)
_ = setrlimit(RLIMIT_CORE, &coreLimit)
let args = Array(CommandLine.arguments.dropFirst())
if args == ["--serve"] || (args.isEmpty && Bundle.main.bundleIdentifier == "com.ronintechnologies.LatchForAgents.Access") {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = SetupDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
} else {
    do {
        if args.isEmpty || args == ["--help"] { usage(); exit(0) }
        let action = args[0]
        var request = AccessRequest(action: action)
        switch action {
        case "permissions", "request-permission":
            guard args.count == 1 else { throw AccessError.denied("Unexpected arguments.") }
        case "focus":
            guard args.count == 2 else { throw AccessError.denied("Expected one app ID.") }
            request.app = args[1]
        case "structure", "inspect", "select", "search":
            let validCount = action == "search" ? args.count == 4 : action == "select" ? args.count == 3 : (2...3).contains(args.count)
            guard validCount else { throw AccessError.denied("Unexpected arguments. Use --help.") }
            request.app = args[1]
            if args.count >= 3 {
                let components = args[2] == "." ? [] : args[2].components(separatedBy: ".")
                let path = components.compactMap(Int.init)
                guard path.count == components.count else { throw AccessError.denied("Invalid element path.") }
                request.path = path
            }
            if action == "search" { request.value = args[3] }
        default: throw AccessError.denied("Unknown command. Use --help.")
        }
        let response = try AccessSocket.call(request)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(response)
        FileHandle.standardOutput.write(data)
        print()
        exit(response.ok ? 0 : 1)
    } catch {
        fputs("\(error.localizedDescription)\n", stderr)
        exit(1)
    }
}
