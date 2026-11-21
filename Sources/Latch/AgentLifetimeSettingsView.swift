import SwiftUI
import LatchCore

struct AgentLifetimeSettingsView: View {
    @ObservedObject var model: AppModel
    @State private var minutes: String
    @State private var saved = false

    init(model: AppModel) {
        self.model = model
        _minutes = State(initialValue: String(model.agentLifetimeSeconds / 60))
    }

    private var seconds: Int? {
        guard let minutes = Int(minutes), (1...AgentTokenLifetime.maximumMinutes).contains(minutes) else { return nil }
        return minutes * 60
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Token lifetime in minutes").font(.headline)
                Spacer()
                TextField("1 to \(AgentTokenLifetime.maximumMinutes)", text: $minutes)
                    .textFieldStyle(.roundedBorder).frame(width: 110)
                    .accessibilityIdentifier("token-lifetime-minutes")
            }
            Text("Choose 1 minute to 90 days. This controls how long a token can be reused, not how long an app stays unlocked.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Save token lifetime") {
                    if let seconds { saved = model.saveAgentLifetime(seconds) }
                }
                .accessibilityIdentifier("save-token-lifetime")
                .disabled(seconds == nil || seconds == model.agentLifetimeSeconds)
                Spacer()
                Button("Use 90 days") { minutes = String(AgentTokenLifetime.maximumMinutes) }
                    .accessibilityIdentifier("token-lifetime-90-days")
            }
            if let seconds {
                Text("Selected lifetime: \(AgentTokenLifetime.description(for: seconds))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if saved {
                Text("Token lifetime saved").font(.caption).foregroundStyle(.green)
            }
            Text("Saving revokes the current token and locks app grants. Create a new token afterward. Your app inactivity setting is unchanged.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: minutes) { _, _ in saved = false }
    }
}
