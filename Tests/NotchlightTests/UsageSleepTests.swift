import AppKit
import CodexIntegration
import Testing
import Diagnostics
@testable import Notchlight

@MainActor
struct UsageSleepTests {
    @Test("sleep cancels a read, preserves usage, and rejects late results after wake")
    func inFlightSleepAndWake() async throws {
        let fixture = try SleepFixture()
        defer { fixture.close() }
        let monitor = fixture.monitor, probe = fixture.probe
        monitor.recordUsage(SleepFixture.snapshot(42))
        monitor.start()
        try await wait { await probe.calls == 1 }
        fixture.post(NSWorkspace.willSleepNotification)
        try await wait { await probe.cancelled.contains(1) }
        #expect(!monitor.isRefreshing)
        #expect(monitor.usage?.windows.first?.usedPercent == 42)
        #expect(monitor.usageError == nil)

        monitor.refresh()
        try await Task.sleep(for: .milliseconds(40))
        #expect(await probe.calls == 1)
        fixture.post(NSWorkspace.didWakeNotification)
        fixture.post(NSWorkspace.didWakeNotification)
        try await wait { await probe.calls == 2 }
        await probe.finish(1, percent: 99) // Intentionally ignores cancellation.
        try await Task.sleep(for: .milliseconds(40))
        #expect(monitor.isRefreshing)
        #expect(monitor.usage?.windows.first?.usedPercent == 42)
        #expect(monitor.usageError == nil)
        await probe.finish(2, percent: 43)
        try await wait { monitor.usage?.windows.first?.usedPercent == 43 && !monitor.isRefreshing }
        #expect(await probe.calls == 2)
    }

    @Test("start, account invalidation, and manual refresh cannot launch a helper while asleep")
    func asleepBeforeStart() async throws {
        let fixture = try SleepFixture()
        defer { fixture.close() }
        let monitor = fixture.monitor, probe = fixture.probe
        fixture.post(NSWorkspace.willSleepNotification)
        monitor.start()
        monitor.invalidateAccount()
        monitor.refresh()
        monitor.recordActivity(.init(isWorking: true, activeTaskCount: 1, isAvailable: true,
                                     detail: "Working", sampledAt: .now))
        try await Task.sleep(for: .milliseconds(80))
        #expect(await probe.calls == 0)
        fixture.post(NSWorkspace.didWakeNotification)
        try await wait { await probe.calls == 1 }
        await probe.finish(1, percent: 24)
        try await wait { monitor.usage != nil }
        monitor.stop()
        fixture.post(NSWorkspace.willSleepNotification)
        fixture.post(NSWorkspace.didWakeNotification)
        try await Task.sleep(for: .milliseconds(40))
        #expect(await probe.calls == 1)
    }

    @Test("sleep before a queued manual refresh starts suppresses that request")
    func queuedRefresh() async throws {
        let fixture = try SleepFixture()
        defer { fixture.close() }
        fixture.monitor.start()
        try await wait { await fixture.probe.calls == 1 }
        await fixture.probe.finish(1, percent: 31)
        try await wait { !fixture.monitor.isRefreshing }
        fixture.monitor.refresh()
        fixture.post(NSWorkspace.willSleepNotification)
        try await Task.sleep(for: .milliseconds(80))
        #expect(await fixture.probe.calls == 1)
        #expect(fixture.monitor.usage?.windows.first?.usedPercent == 31)
        fixture.post(NSWorkspace.didWakeNotification)
        try await wait { await fixture.probe.calls == 2 }
        await fixture.probe.finish(2, percent: 32)
        try await wait { fixture.monitor.usage?.windows.first?.usedPercent == 32 }
    }

    @Test("a reset marks usage stale during the refresh and an expired response cannot loop")
    func resetDeadline() async throws {
        let f = try SleepFixture()
        defer { f.close() }
        let monitor = f.monitor, probe = f.probe
        monitor.start()
        try await wait { await probe.calls == 1 }
        let reset = Date().addingTimeInterval(0.35)
        await probe.finish(1, percent: 45, reset: reset)
        try await wait { monitor.usage != nil }
        #expect(!monitor.usageIsStale)
        try await wait { await probe.calls == 2 }
        #expect(monitor.usageIsStale && monitor.isRefreshing)
        #expect(monitor.usage?.windows.first?.usedPercent == 45)
        await probe.finish(2, percent: 45, reset: reset)
        try await wait { !monitor.isRefreshing }
        try await Task.sleep(for: .milliseconds(100))
        #expect(await probe.calls == 2)
        #expect(monitor.usageIsStale)
        monitor.refresh()
        try await wait { await probe.calls == 3 }
        await probe.finish(3, percent: 1)
        try await wait { !monitor.usageIsStale }
        #expect(monitor.usage?.windows.first?.usedPercent == 1)
    }

    @Test("waking across a reset with a failed read preserves last known usage")
    func asleepAcrossReset() async throws {
        let f = try SleepFixture()
        defer { f.close() }
        let monitor = f.monitor, probe = f.probe
        monitor.start()
        try await wait { await probe.calls == 1 }
        await probe.finish(1, percent: 45, reset: Date().addingTimeInterval(0.25))
        try await wait { !monitor.isRefreshing }
        f.post(NSWorkspace.willSleepNotification)
        try await Task.sleep(for: .milliseconds(320))
        #expect(await probe.calls == 1)
        f.post(NSWorkspace.didWakeNotification)
        #expect(monitor.usageIsStale)
        try await wait { await probe.calls == 2 }
        await probe.fail(2)
        try await wait { !monitor.isRefreshing }
        #expect(monitor.usageIsStale && monitor.usageFailure == .timedOut)
        #expect(monitor.usage?.windows.first?.usedPercent == 45)
    }

    @Test("account changes, manual refreshes, wake and resets retain independent reasons")
    func launchReasons() async throws {
        let f = try SleepFixture()
        defer { f.close() }
        let monitor = f.monitor, probe = f.probe
        monitor.start()
        try await wait { await probe.calls == 1 }
        await probe.finish(1, percent: 45)
        try await wait { !monitor.isRefreshing }
        monitor.invalidateAccount()
        try await wait { await probe.calls == 2 }
        #expect(monitor.usage == nil)
        await probe.finish(2, percent: 24)
        try await wait { !monitor.isRefreshing }
        monitor.refresh()
        try await wait { await probe.calls == 3 }
        await probe.finish(3, percent: 24)
        try await wait { !monitor.isRefreshing }
        f.post(NSWorkspace.willSleepNotification)
        f.post(NSWorkspace.didWakeNotification)
        try await wait { await probe.calls == 4 }
        await probe.finish(4, percent: 24, reset: .now.addingTimeInterval(0.1))
        try await wait { await probe.calls == 5 }
        await probe.finish(5, percent: 0)
        try await wait { !monitor.isRefreshing }
        #expect(try f.reasons() == ["startup", "accountChange", "manual", "wake", "reset"])
    }

    private func wait(_ condition: () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !(await condition()) {
            if ContinuousClock.now >= deadline { throw SleepError.timeout }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

private actor UsageProbe {
    private(set) var calls = 0
    private(set) var cancelled: Set<Int> = []
    private var continuations: [Int: CheckedContinuation<CodexUsageReadResult, Never>] = [:]

    func read() async -> CodexUsageReadResult {
        calls += 1
        let call = calls
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuations[call] = $0 }
        } onCancel: {
            Task { await self.markCancelled(call) }
        }
    }

    private func markCancelled(_ call: Int) { cancelled.insert(call) }
    func fail(_ call: Int) {
        continuations.removeValue(forKey: call)?.resume(returning:
            .init(accountFingerprint: "fixture", usage: .failure(.timedOut)))
    }
    func finish(_ call: Int, percent: Double, reset: Date? = nil) {
        continuations.removeValue(forKey: call)?.resume(returning:
            .init(accountFingerprint: "fixture", usage: .success(SleepFixture.snapshot(percent, reset: reset))))
    }
    func finishAll() {
        for continuation in continuations.values {
            continuation.resume(returning: .init(accountFingerprint: nil, usage: .failure(.cancelled)))
        }
        continuations.removeAll()
    }
}

@MainActor
private final class SleepFixture {
    let root: URL
    let center = NotificationCenter()
    let probe = UsageProbe()
    let monitor: CodexMonitor
    let recorder: DiagnosticRecorder

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("usage-sleep-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let probe = probe
        recorder = DiagnosticRecorder(directory: root.appendingPathComponent("diagnostics"))
        monitor = CodexMonitor(diagnostics: recorder, codexHome: root, workspaceNotificationCenter: center, readUsage: { await probe.read() })
    }
    func reasons() throws -> [String] {
        recorder.flush()
        let files = try FileManager.default.contentsOfDirectory(at: recorder.status.directory, includingPropertiesForKeys: nil)
        var reasons: [String] = []
        for url in files where url.pathExtension == "jsonl" {
            for line in try Data(contentsOf: url).split(separator: 10) {
                guard let event = try JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                      let fields = event["fields"] as? [String: Any], fields["operation"] as? String == "usageRefresh",
                      let reason = fields["reason"] as? String else { continue }
                reasons.append(reason)
            }
        }
        return reasons
    }
    func post(_ name: Notification.Name) { center.post(name: name, object: nil) }
    func close() {
        monitor.stop()
        recorder.shutdown()
        let probe = probe
        Task { await probe.finishAll() }
        try? FileManager.default.removeItem(at: root)
    }
    nonisolated static func snapshot(_ percent: Double, reset: Date? = nil) -> CodexUsageSnapshot {
        .init(windows: [.init(usedPercent: percent, windowDurationMins: 300, resetsAt: reset)], sampledAt: .now)
    }
}
private enum SleepError: Error { case timeout }
