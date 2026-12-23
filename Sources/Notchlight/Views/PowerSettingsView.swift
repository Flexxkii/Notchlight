import SwiftUI

struct PowerSettingsView: View {
    @Bindable var model: BorderModel

    var body: some View {
        GroupBox("Battery-aware effects") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Reduce effects on battery or in Low Power Mode", isOn: $model.batteryAwareEffects)
                    .accessibilityIdentifier("batteryAwareToggle")
                Text("The working glow stays steady on battery and pulses when plugged in. Reducing effects turns off the glow and simplifies notch transitions.")
                    .font(.caption).foregroundStyle(.secondary)
                if model.batteryAwareEffects {
                    Label(model.effectsReduced ? "Reduced effects are active" : "Full effects are active",
                          systemImage: model.effectsReduced ? "leaf" : "powerplug")
                        .font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 6)
        }
    }
}
