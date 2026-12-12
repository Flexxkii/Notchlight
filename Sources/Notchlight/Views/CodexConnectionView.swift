import CodexIntegration
import SwiftUI

struct CodexConnectionView: View {
    @Bindable var model: BorderModel
    private let connectionExplanation: LocalizedStringKey = "Reads usage through your signed-in Codex CLI and checks local session files for activity."

    private var activityLabel: String {
        if let signal = model.activeSignal {
            if signal.isCodex { return signal.message }
            return model.codex.isWorking ? "Codex is working · custom signal active" : "Custom signal active"
        }
        guard let activity = model.codex.activity else { return "Checking Codex activity…" }
        if !activity.isAvailable {
            switch activity.unavailability {
            case .unresolvedLifecycle: return "Waiting for a task start or completion."
            case .expiredHeartbeat: return "No recent task update. Waiting for new activity."
            case .unreadableFile: return "A local session could not be read. Retrying automatically."
            case .catalogUnavailable: return "The local task list is unavailable. Retrying automatically."
            case nil: return "Activity unavailable"
            }
        }
        guard model.codex.isWorking else { return "Codex is idle" }
        return model.effectsReduced ? "Codex is working · reduced effects" : "Codex is working"
    }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 14) {
                Toggle(isOn: $model.codexLinked) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Connect to Codex").font(.headline)
                        Text(connectionExplanation)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .accessibilityLabel("Connect to Codex")
                .accessibilityHint(Text(connectionExplanation))
                .accessibilityIdentifier("codexConnectionToggle")

                if model.codexLinked {
                    HStack(alignment: .firstTextBaseline) {
                        if let usage = model.selectedUsage {
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text(model.codexUsageDisplay.formattedPercentage(for: usage))
                                    .font(.title2.weight(.semibold).monospacedDigit())
                                Text("\(model.codexUsageDisplay.description) · \(usage.title) limit")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(model.codex.usageIsStale
                                ? "Last known \(usage.title) usage, \(model.codexUsageDisplay.summary(for: usage))"
                                : "\(usage.title) usage, \(model.codexUsageDisplay.summary(for: usage))")
                        } else {
                            Text(model.codex.isRefreshing ? "Reading usage…" : "Usage unavailable")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Refresh", systemImage: "arrow.clockwise", action: model.codex.refresh)
                            .labelStyle(.iconOnly)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(model.codex.isRefreshing)
                            .help("Refresh Codex usage")
                    }

                    Picker("Usage window", selection: Binding(
                        get: { model.codexWindow },
                        set: { if model.supports($0) { model.codexWindow = $0 } }
                    )) {
                        ForEach(CodexUsageWindow.allCases) { window in
                            Text(model.supports(window) ? window.title : "\(window.title) (unavailable)")
                                .tag(window)
                                .disabled(!model.supports(window))
                        }
                    }
                    .accessibilityIdentifier("codexWindowPicker")
                    if !model.supports(model.codexWindow) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Codex isn’t reporting your saved window. Automatic follows the first available limit.")
                                .font(.caption).foregroundStyle(.secondary)
                            Button("Use Automatic") { model.codexWindow = .automatic }
                                .accessibilityIdentifier("useAutomaticWindow")
                        }
                    } else if model.codex.usage != nil && !model.supports(.monthly) {
                        Text("Choose a limit reported by Codex. Monthly requires a calendar-month limit.")
                            .font(.caption).foregroundStyle(.secondary)
                    }

                    Picker("Usage display", selection: $model.codexUsageDisplay) {
                        ForEach(CodexUsageDisplay.allCases) { display in
                            Text(display.title).tag(display)
                        }
                    }
                    .accessibilityIdentifier("codexUsageDisplayPicker")
                    .help("Show the percentage used or remaining in the border and usage details.")

                    HStack {
                        Label(
                            activityLabel,
                            systemImage: model.activeSignal?.state == .attention ? "exclamationmark.bubble" : (model.codex.isWorking ? "sparkles" : "circle.dashed")
                        )
                        .font(.caption)
                        .foregroundStyle(model.codex.isWorking ? Color.primary : Color.secondary)
                        Spacer(minLength: 0)
                    }

                    if let error = model.codex.usageError {
                        Text(model.selectedUsage == nil ? error : "Showing last known usage. \(error)")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else if model.codex.usageIsStale && model.selectedUsage != nil {
                        Label("Last known usage. Waiting for an updated reading.", systemImage: "clock")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if let reset = model.selectedUsage?.resetsAt {
                        (Text("Resets ") + Text(reset, style: .relative))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if model.codex.usage?.windows.isEmpty == true {
                        Text("Codex isn’t reporting usage limits for this account.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(12)
        }
    }
}
