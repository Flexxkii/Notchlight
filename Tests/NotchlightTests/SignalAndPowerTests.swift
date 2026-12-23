import Foundation
import Testing
import StatusSignals
import CodexIntegration
@testable import Notchlight

@MainActor struct SignalAndPowerTests {
    @Test func signalsRespectOptInConnectionAndMasterVisibility() throws {
        let suite = "signals-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = BorderModel(defaults: defaults, startIntegration: false, startOverlay: false)
        defer { model.stopServices() }
        #expect(!model.codexLinked && model.attentionEnabled)
        model.isEnabled = true
        model.showOnlyWhileWorking = true
        let signal = try StatusSignal(source: "build", state: .working, message: "Building")
        model.signals.record([signal])
        #expect(model.activeSignal == nil)
        model.customSignalsEnabled = true
        #expect(model.activeSignal == signal)
        #expect(model.effectiveIsEnabled)
        #expect(model.effectiveEndPercentage == 100)
        #expect(model.hoverContent.resetText == "Building")
        #expect(model.effectivePulse)
        model.power.record(onBattery: true, lowPowerMode: false)
        #expect(model.effectiveGlow && !model.effectivePulse)
        #expect(model.activeSignal == signal)
        model.power.record(onBattery: false, lowPowerMode: false)
        #expect(model.effectiveGlow && model.effectivePulse)
        model.isEnabled = false
        #expect(!model.effectiveIsEnabled)
        model.isEnabled = true
        let attention = try StatusSignal(source: "codex-fixture", state: .attention, message: "Codex requested approval",
                                         codexSession: "session", codexTurn: "turn")
        model.signals.record([attention, signal])
        #expect(model.activeSignal == signal)
        model.codexLinked = true
        #expect(model.activeSignal == attention)
        #expect(!model.effectivePulse)
        model.codexLinked = false
        #expect(model.activeSignal == signal)
        model.customSignalsEnabled = false
        model.codexLinked = true
        #expect(model.activeSignal == attention)
        model.codexLinked = false
        #expect(model.activeSignal == nil)
        #expect(!model.effectiveIsEnabled)
    }

    @Test func workingGlowFollowsPowerWithoutChangingActivityOrPreferences() {
        let suite = "working-glow-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = BorderModel(defaults: defaults, startIntegration: false, startOverlay: false)
        defer { model.stopServices() }
        model.power.record(onBattery: true, lowPowerMode: false)
        model.codexLinked = true
        model.codex.recordUsage(CodexUsageSnapshot(windows: [
            CodexUsageValue(usedPercent: 48, windowDurationMins: 300, resetsAt: .now.addingTimeInterval(3600))
        ], sampledAt: .now))
        model.codex.recordActivity(CodexActivitySnapshot(isWorking: true, activeTaskCount: 1,
                                                        isAvailable: true, detail: "Working", sampledAt: .now))
        let progress = model.effectiveEndPercentage
        let color = model.effectiveBorderColor
        #expect(progress > 0)
        #expect(!model.effectsReduced)
        #expect(model.effectiveGlow && !model.effectivePulse)

        model.power.record(onBattery: false, lowPowerMode: false)
        #expect(model.effectiveGlow && model.effectivePulse)
        model.power.record(onBattery: true, lowPowerMode: true)
        #expect(model.effectiveGlow && !model.effectivePulse)
        #expect(model.effectiveBorderColor == color)
        #expect(model.effectiveEndPercentage == progress)
        #expect(model.codex.isWorking)
        #expect(!model.glow && !model.batteryAwareEffects)

        model.codex.recordActivity(CodexActivitySnapshot(isWorking: false, activeTaskCount: 0,
                                                        isAvailable: true, detail: "Idle", sampledAt: .now))
        model.power.record(onBattery: false, lowPowerMode: false)
        #expect(!model.effectiveGlow && !model.effectivePulse)
    }

    @Test func powerTransitionsPreserveAppearanceAndStatus() {
        let suite = "power-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = BorderModel(defaults: defaults, startIntegration: false, startOverlay: false)
        defer { model.stopServices() }
        model.codexLinked = true
        model.codex.recordActivity(CodexActivitySnapshot(isWorking: true, activeTaskCount: 1,
                                                        isAvailable: true, detail: "Working", sampledAt: .now))
        model.glow = true
        model.power.record(onBattery: true, lowPowerMode: false)
        #expect(model.effectiveGlow && !model.effectivePulse)
        model.batteryAwareEffects = true
        #expect(model.effectsReduced)
        #expect(!model.effectiveGlow && !model.effectivePulse)
        #expect(model.codex.isWorking)
        model.power.record(onBattery: false, lowPowerMode: true)
        #expect(model.effectsReduced)
        model.power.record(onBattery: false, lowPowerMode: false)
        #expect(model.effectiveGlow && model.effectivePulse)
        model.codexLinked = false
        model.power.record(onBattery: true, lowPowerMode: false)
        #expect(!model.effectiveGlow)
        #expect(model.glow)
        model.batteryAwareEffects = false
        #expect(model.effectiveGlow && !model.effectivePulse)
        model.power.record(onBattery: false, lowPowerMode: false)
        #expect(model.effectiveGlow && !model.effectivePulse)
        let restored = BorderModel(defaults: defaults, startIntegration: false, startOverlay: false)
        #expect(!restored.batteryAwareEffects)
        #expect(restored.glow)
    }

    @Test func stoppingAfterMailboxFailureClearsRetryState() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("failed-signals-\(UUID())")
        try Data().write(to: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let monitor = SignalMonitor(store: SignalStore(directory: directory))
        monitor.start()
        #expect(monitor.error != nil)
        monitor.stop()
        #expect(monitor.error == nil)
    }

    @Test func monitorWatchesAtomicWritesAndExpiresWithoutPolling() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("signal-watch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SignalStore(directory: directory)
        let monitor = SignalMonitor(store: store)
        monitor.start()
        defer { monitor.stop() }
        try store.write(StatusSignal(source: "test", state: .success, message: "Finished", lifetime: 1))
        for _ in 0..<40 where monitor.signals.isEmpty { try await Task.sleep(for: .milliseconds(25)) }
        #expect(monitor.signals.count == 1)
        try await Task.sleep(for: .milliseconds(1_100))
        #expect(monitor.signals.isEmpty)
    }
}
