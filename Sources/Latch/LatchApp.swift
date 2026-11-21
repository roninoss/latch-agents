import AppKit
import SwiftUI

@main
struct LatchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene { Settings { EmptyView() } }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = AppModel()
    private var status: NSStatusItem!
    private var window: NSWindow!
    private var curtains: [NSWindow] = []
    private var curtainsVisible = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "lock.shield", accessibilityDescription: "Latch for Agents app protection")
        let menu = NSMenu()
        menu.addItem(withTitle: "Latch for Agents", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        let settings = menu.addItem(withTitle: "Unlock settings…", action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        let lock = menu.addItem(withTitle: "Lock all apps", action: #selector(lockAll), keyEquivalent: "")
        lock.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit is available in authenticated settings", action: nil, keyEquivalent: "")
        status.menu = menu

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 660), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Latch for Agents"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.level = .floating
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: RootView(model: model))
        window.center()
        model.showWindow = { [weak self] in self?.present() }
        model.hideWindow = { [weak self] in self?.window.close() }
        model.setCurtain = { [weak self] visible in self?.setCurtains(visible) }
        model.start()
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if model.permitsTermination || !model.configured || model.fatalError != nil { return .terminateNow }
        model.requestQuitAuthentication()
        return .terminateCancel
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        model.requestSettings(); return false
    }
    private func present() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    @objc private func openSettings() { model.requestSettings() }
    @objc private func lockAll() { model.lockAll() }
    func windowWillClose(_ notification: Notification) { model.closedWindow() }

    private func setCurtains(_ visible: Bool) {
        guard visible != curtainsVisible else { return }
        curtainsVisible = visible
        if !visible {
            for curtain in curtains { curtain.orderOut(nil) }
            curtains.removeAll()
            window.level = .floating
            return
        }
        for screen in NSScreen.screens {
            let curtain = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            curtain.backgroundColor = NSColor(calibratedRed: 0.09, green: 0.11, blue: 0.17, alpha: 1)
            curtain.isOpaque = true
            curtain.hasShadow = false
            curtain.level = .screenSaver
            curtain.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            curtain.contentView = NSHostingView(rootView:
                VStack(spacing: 18) {
                    Image(systemName: "lock.shield.fill").font(.system(size: 48))
                    Text("Protected by Latch for Agents").font(.system(size: 24, weight: .medium, design: .rounded))
                }.foregroundStyle(.white.opacity(0.8)).frame(maxWidth: .infinity, maxHeight: .infinity)
            )
            curtain.orderFrontRegardless()
            curtains.append(curtain)
        }
        window.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
    }
}
