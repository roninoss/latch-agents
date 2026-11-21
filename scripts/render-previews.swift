// Development only. Compiled separately; never included in Latch for Agents.app.
// Renders our own SwiftUI views off screen. Does not start monitoring or access Keychain.
import AppKit
import SwiftUI
import LatchCore

@main
struct RenderPreviews {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let output = URL(fileURLWithPath: CommandLine.arguments[1])
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for name in ["setup", "locked", "settings"] {
            let model = AppModel()
            if name != "setup" {
                model.configured = true
                model.apps = [.messages]
                model.destination = .app(ProtectedApp.messages.id)
            }
            if name == "settings" { model.settingsOpen = true }
            let renderer = ImageRenderer(content: RootView(model: model))
            renderer.scale = 2
            guard let image = renderer.cgImage else { throw LatchError.message("Could not render \(name).") }
            let bitmap = NSBitmapImageRep(cgImage: image)
            try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("\(name).png"))
            print("Rendered \(name)")
        }
    }
}
