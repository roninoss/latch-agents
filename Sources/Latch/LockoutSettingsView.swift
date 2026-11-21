import SwiftUI
import LatchCore

struct LockoutSettingsView: View {
    @ObservedObject var model: AppModel
    @State private var guesses: String
    @State private var seconds: String
    @State private var increases: Bool
    @State private var saved = false

    init(model: AppModel) {
        self.model = model
        _guesses = State(initialValue: String(model.lockoutPolicy.maximumFailures))
        _seconds = State(initialValue: String(model.lockoutPolicy.pauseSeconds))
        _increases = State(initialValue: model.lockoutPolicy.increasesPause)
    }

    private var draft: LockoutPolicy? {
        guard let count = Int(guesses), let duration = Int(seconds) else { return nil }
        let policy = LockoutPolicy(maximumFailures: count, pauseSeconds: duration, increasesPause: increases)
        guard (try? policy.validate()) != nil else { return nil }
        return policy
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Failed attempt limits").font(.headline)
            HStack {
                Text("Pause after failed attempts")
                Spacer()
                TextField("1 to 20", text: $guesses)
                    .frame(width: 80).accessibilityIdentifier("lockout-guesses")
            }
            HStack {
                Text(increases ? "Initial pause in seconds" : "Pause in seconds")
                Spacer()
                TextField("5 to 900", text: $seconds)
                    .frame(width: 80).accessibilityIdentifier("lockout-seconds")
            }
            Toggle("Double the pause after each further failure", isOn: $increases)
                .accessibilityIdentifier("lockout-increases")
            Text("Choose 1 to 20 attempts and 5 to 900 seconds. Increasing pauses are capped at 15 minutes. Turn this off to use the same pause after every further failure.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Save attempt limits") {
                if let policy = draft { saved = model.saveLockoutPolicy(policy) }
            }
            .accessibilityIdentifier("save-lockout-policy")
            .disabled(draft == nil || draft == model.lockoutPolicy)
            if saved {
                Label("Attempt limits saved", systemImage: "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(.green).accessibilityIdentifier("lockout-saved")
            }
            Text("Changes apply to future failures, including remote requests and biometric failures. Existing pauses and failed attempt counts are kept. Saving locks apps and revokes remote tokens. macOS also enforces its own biometric limits.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .textFieldStyle(.roundedBorder)
        .onChange(of: guesses) { _, _ in saved = false }
        .onChange(of: seconds) { _, _ in saved = false }
        .onChange(of: increases) { _, _ in saved = false }
    }
}
