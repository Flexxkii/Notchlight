import AppKit
import CodexIntegration
import Foundation
import Observation
import Diagnostics
import WidgetShared

@MainActor
@Observable
final class CodexMonitor {
    private(set) var usage: CodexUsageSnapshot?
    private(set) var usageError: String?
    private(set) var usageFailure: CodexUsageError?
    private(set) var activity: CodexActivitySnapshot?
    private(set) var isRefreshing = false
    private(set) var isMonitoring = false
    private(set) var usageExpired = false

    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var onWidgetChange: (() -> Void)?
    @ObservationIgnored private(set) var widgetActivity: CodexActivitySnapshot?
    @ObservationIgnored private let accountObserver: CodexAccountChangeObserver
    @ObservationIgnored private let readUsage: @Sendable () async -> CodexUsageReadResult
    @ObservationIgnored private let activityObservation: CodexActivityObservation
    @ObservationIgnored private let diagnostics: DiagnosticRecorder
    @ObservationIgnored private var usageTask: Task<Void, Never>?
    @ObservationIgnored private var activityTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var expiryTask: Task<Void, Never>?
    @ObservationIgnored private var healthyUncertainReads = 0
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var usageGeneration = 0
    @ObservationIgnored private var sleeping = false
    @ObservationIgnored private let workspaceNotificationCenter: NotificationCenter
    @ObservationIgnored private var systemObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var accountFingerprint: String?
    @ObservationIgnored private var nextUsageRefresh = Date.distantPast

    var isWorking: Bool { activity?.isAvailable == true && activity?.isWorking == true }
    var usageIsStale: Bool { usage != nil && (usageError != nil || usageExpired) }

    init(diagnostics: DiagnosticRecorder = .disabled, codexHome: URL? = nil,
         workspaceNotificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
         readUsage: (@Sendable () async -> CodexUsageReadResult)? = nil) {
        self.diagnostics = diagnostics
        self.workspaceNotificationCenter = workspaceNotificationCenter
        let reader = CodexUsageReader(diagnostics: diagnostics)
        self.readUsage = readUsage ?? { await reader.readAccountAware() }
        accountObserver = CodexAccountChangeObserver(root: codexHome)
        activityObservation = CodexActivityObservation(diagnostics: diagnostics, codexHome: codexHome)
        for (name, asleep) in [(NSWorkspace.willSleepNotification, true), (NSWorkspace.didWakeNotification, false)] {
            systemObservers.append(workspaceNotificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setSleeping(asleep) }
            })
        }
    }

    isolated deinit {
        stop()
        for observer in systemObservers { workspaceNotificationCenter.removeObserver(observer) }
    }

    private func setSleeping(_ value: Bool) {
        guard sleeping != value else { return }
        sleeping = value
        // A separate epoch invalidates usage work without interrupting the
        // activity subscription or discarding the last successful account data.
        usageGeneration &+= 1
        usageTask?.cancel(); usageTask = nil
        refreshTask?.cancel(); refreshTask = nil
        nextUsageRefresh = .distantPast
        isRefreshing = false
        diagnostics.updateContext(["usage_refreshing": .bool(false)])
        updateExpiry()
        if !sleeping, isMonitoring { scheduleUsageRefresh(after: 0, reason: .wake) }
        onChange?()
    }

    func start(reason: UsageRefreshPolicy.Reason = .startup) {
        guard !isMonitoring else { return }
        isMonitoring = true
        accountObserver.start { [weak self] in self?.invalidateAccount() }
        onChange?()
        diagnostics.updateContext(["codex_monitoring": .bool(true)])
        generation += 1
        let current = generation
        updateExpiry()
        scheduleUsageRefresh(after: 0, reason: reason)
        let activityStream = activityObservation.snapshots(includeFreshness: true)
        activityTask = Task { [weak self] in
            for await snapshot in activityStream {
                guard !Task.isCancelled, let self, self.generation == current else { return }
                self.recordActivity(snapshot)
            }
        }
    }

    func stop() {
        generation += 1
        usageGeneration &+= 1
        usageTask?.cancel()
        expiryTask?.cancel()
        expiryTask = nil
        usageExpired = false
        healthyUncertainReads = 0
        activityTask?.cancel()
        activityObservation.stop()
        accountObserver.stop()
        refreshTask?.cancel()
        usageTask = nil
        nextUsageRefresh = .distantPast
        activityTask = nil
        refreshTask = nil
        isMonitoring = false
        diagnostics.updateContext(["codex_monitoring": .bool(false), "usage_refreshing": .bool(false)])
        isRefreshing = false
        usage = nil
        usageError = nil
        usageFailure = nil
        activity = nil
        widgetActivity = nil
        accountFingerprint = nil
        onChange?()
    }

    func refresh() { refresh(reason: .manual) }

    private func refresh(reason: UsageRefreshPolicy.Reason) {
        guard isMonitoring, !sleeping, !isRefreshing else { return }
        let current = generation, usageEpoch = usageGeneration
        refreshTask = Task { [weak self] in
            await self?.refreshUsage(generation: current, usageEpoch: usageEpoch, reason: reason)
        }
    }

    func recordUsage(_ snapshot: CodexUsageSnapshot) {
        usage = snapshot
        usageError = nil
        usageFailure = nil
        updateExpiry()
        onChange?()
    }

    /// Keep a separate deadline so a read still in flight cannot leave old
    /// data looking current. An expired reply only gets the normal retry timer.
    private func updateExpiry() {
        expiryTask?.cancel()
        expiryTask = nil
        guard let usage else { usageExpired = false; return }
        let reset = usage.windows.compactMap(\.resetsAt).min()
        let now = Date()
        usageExpired = !UsageFreshness.isCurrent(sampledAt: usage.sampledAt, firstReset: reset, at: now)
        guard isMonitoring, !sleeping, !usageExpired else { return }
        let deadline = UsageFreshness.deadline(sampledAt: usage.sampledAt, firstReset: reset)
        let reason: UsageRefreshPolicy.Reason = deadline == reset ? .reset : .expired
        let wakeAt = ContinuousClock.now + .seconds(deadline.timeIntervalSince(now))
        expiryTask = Task { [weak self] in
            do { try await Task.sleep(until: wakeAt, clock: .continuous) } catch { return }
            guard let self, !Task.isCancelled, self.isMonitoring, !self.sleeping else { return }
            self.expiryTask = nil
            if Date() < deadline { self.updateExpiry(); return }
            self.usageExpired = true
            self.onChange?()
            self.refresh(reason: reason)
        }
    }

    func recordRead(_ result: CodexUsageReadResult) {
        if let previous = accountFingerprint, let next = result.accountFingerprint, previous != next {
            usage = nil
            activity = nil
            widgetActivity = nil
        }
        if let next = result.accountFingerprint { accountFingerprint = next }
        switch result.usage {
        case .success(let snapshot): recordUsage(snapshot)
        case .failure(let failure): recordFailure(failure)
        }
    }

    func recordFailure(_ failure: CodexUsageError) {
        usageFailure = failure
        if failure == .signInRequired || failure == .incompatibleAccount { usage = nil; widgetActivity = nil }
        if usage == nil { updateExpiry() }
        usageError = failure.localizedDescription
        onChange?()
    }

    func recordActivity(_ snapshot: CodexActivitySnapshot) {
        widgetActivity = snapshot
        onWidgetChange?()
        let changed = activity?.isWorking != snapshot.isWorking
            || activity?.isAvailable != snapshot.isAvailable
            || activity?.activeTaskCount != snapshot.activeTaskCount
            || activity?.detail != snapshot.detail
            || activity?.unavailability != snapshot.unavailability
        guard changed else { return }
        activity = snapshot
        if snapshot.isAvailable { healthyUncertainReads = 0 }
        if isMonitoring, !isRefreshing, isWorking,
           nextUsageRefresh.timeIntervalSinceNow > UsageRefreshPolicy.activeInterval {
            scheduleUsageRefresh(after: max(0, UsageRefreshPolicy.activeInterval - Date().timeIntervalSince(usage?.sampledAt ?? .distantPast)),
                                 reason: .working)
        }
        onChange?()
    }

    private func scheduleUsageRefresh(after delay: TimeInterval, reason: UsageRefreshPolicy.Reason) {
        usageTask?.cancel()
        guard isMonitoring, !sleeping else { usageTask = nil; return }
        nextUsageRefresh = Date().addingTimeInterval(delay)
        let current = generation, usageEpoch = usageGeneration
        usageTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, self.generation == current, !Task.isCancelled else { return }
            await self.refreshUsage(generation: current, usageEpoch: usageEpoch, reason: reason)
        }
    }

    private func refreshUsage(generation current: Int, usageEpoch: Int, reason: UsageRefreshPolicy.Reason) async {
        guard isMonitoring, !sleeping, !isRefreshing, !Task.isCancelled,
              generation == current, usageGeneration == usageEpoch else { return }
        isRefreshing = true
        let accountRevision = accountObserver.revision
        let interval = diagnostics.beginInterval(.usageRefresh)
        var outcome: DiagnosticOutcome = .success
        diagnostics.updateContext(["usage_refreshing": .bool(true)])
        defer {
            diagnostics.endInterval(interval, outcome: outcome, fields: ["reason": .string(reason.rawValue)])
            if generation == current, usageGeneration == usageEpoch {
                isRefreshing = false
                diagnostics.updateContext(["usage_refreshing": .bool(false)])
                let hasUsage = usage?.windows.isEmpty == false
                if activity?.isAvailable == false && hasUsage && !usageIsStale && outcome == .success {
                    healthyUncertainReads = min(2, healthyUncertainReads + 1)
                } else { healthyUncertainReads = 0 }
                let delay = UsageRefreshPolicy.delay(
                    working: isWorking, activityAvailable: activity?.isAvailable == true,
                    hasUsage: hasUsage, failed: usageIsStale || usageError != nil,
                    healthyUncertainReads: healthyUncertainReads)
                let nextReason: UsageRefreshPolicy.Reason = delay == UsageRefreshPolicy.idleInterval
                    ? .idle : (isWorking && hasUsage && !usageIsStale ? .working : .recovery)
                scheduleUsageRefresh(after: delay, reason: nextReason)
                // A failed or empty result can otherwise leave the overlay
                // displaying its in-flight label until another state change.
                if !hasUsage { onChange?() }
            }
        }
        let result = await readUsage()
        guard !Task.isCancelled, generation == current, usageGeneration == usageEpoch else { outcome = .cancelled; return }
        guard accountRevision == accountObserver.revision else { outcome = .cancelled; invalidateAccount(); return }
        if case .failure(let usageFailure) = result.usage {
            outcome = .failed
            diagnostics.record(.failure, fields: [
                "operation": .string("usageRefresh"),
                "category": .string(String(describing: usageFailure))
            ])
            if usageFailure == .timedOut { outcome = .timedOut }
            if usageFailure == .cancelled { outcome = .cancelled }
        }
        recordRead(result)
    }

    /// Drops cached values and in-flight reads from the previous account.
    func invalidateAccount() {
        let wasMonitoring = isMonitoring
        stop()
        if wasMonitoring { start(reason: .accountChange) }
    }
}
