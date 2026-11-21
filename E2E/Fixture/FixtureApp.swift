import SwiftUI

/// A disposable app containing no private data. Most UI tests use this rather than Messages.
@main
struct FixtureApp: App {
    var body: some Scene {
        WindowGroup("Latch for Agents Test Document") {
            FixtureView().frame(width: 480, height: 280).padding(24)
        }
    }
}

private struct FixtureView: View {
    @State private var text = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Public test document").font(.title).accessibilityIdentifier("fixture-title")
            Text("This app contains no personal messages or files.")
            TextField("Test text", text: $text).accessibilityIdentifier("fixture-editor")
            Text(text).accessibilityIdentifier("fixture-echo")
        }
    }
}
