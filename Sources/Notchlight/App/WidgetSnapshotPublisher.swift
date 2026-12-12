import CodexIntegration
import Foundation
import WidgetKit
import WidgetShared
import Diagnostics

@MainActor
final class WidgetSnapshotPublisher {
    private let writer: WidgetSnapshotWriter?
    private var pending: Task<Void, Never>?

    init(diagnostics: DiagnosticRecorder = .disabled) {
        // App-group resolution calls Security.framework. Resolve it on the
        // writer actor rather than blocking SwiftUI's main-actor initialization.
        writer = WidgetSnapshotWriter(store: nil, diagnostics: diagnostics, resolveAppGroup: true)
    }

    init(store: WidgetSnapshotStore?, diagnostics: DiagnosticRecorder = .disabled) {
        writer = store.map { WidgetSnapshotWriter(store: $0, diagnostics: diagnostics) }
    }

    func publish(linked: Bool, monitor: CodexMonitor, selected: CodexUsageWindow) {
        guard let writer else { return }
        let connection: WidgetConnection
        if !linked { connection = .disconnected }
        else if monitor.usageFailure == .signInRequired { connection = .signInRequired }
        else if monitor.usage != nil { connection = monitor.usageIsStale ? .stale : .connected }
        else if monitor.usageError != nil { connection = .unavailable }
        else { connection = .loading }
        let activity = monitor.widgetActivity
        let snapshot = WidgetSnapshot(
            connection: connection,
            allowances: linked ? (monitor.usage?.windows ?? []).map {
                WidgetAllowance(usedPercent: $0.usedPercent, durationMinutes: $0.windowDurationMins,
                                resetsAt: $0.resetsAt, isCalendarMonth: $0.isCalendarMonth)
            } : [],
            selectedWindow: selected.rawValue,
            sampledAt: linked ? monitor.usage?.sampledAt : nil,
            activity: linked && activity?.isAvailable == true ? (activity?.isWorking == true ? .working : .idle) : .unavailable,
            activitySampledAt: linked ? activity?.sampledAt : nil)
        let previous = pending
        pending = Task {
            await previous?.value
            if await writer.write(snapshot) { WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.kind) }
        }
    }

    func flush() async { await pending?.value }
}

enum WidgetReloadReason: String {
    case connection, allowance, selection, activity, renewal

    static func change(from prior: WidgetSnapshot?, to snapshot: WidgetSnapshot) -> Self? {
        if prior?.connection != snapshot.connection { return .connection }
        if prior?.allowances != snapshot.allowances { return .allowance }
        if prior?.selectedWindow != snapshot.selectedWindow { return .selection }
        if prior?.activity != snapshot.activity { return .activity }
        return nil
    }

    static func renewal(from prior: WidgetSnapshot?, to snapshot: WidgetSnapshot) -> Self? {
        guard let prior, snapshot.state(at: snapshot.writtenAt) == .connected else { return nil }
        let now = snapshot.writtenAt
        // Renew only if the new snapshot extends the timeline. Leave one
        // idle refresh (five minutes) of headroom before usage expires.
        if let sample = snapshot.sampledAt, sample > (prior.sampledAt ?? .distantPast),
           now.timeIntervalSince(prior.sampledAt ?? .distantPast) >= WidgetSnapshot.usageLifetime - UsageRefreshPolicy.idleInterval {
            return .renewal
        }
        if snapshot.currentActivity(at: now) != .unavailable,
           let sample = snapshot.activitySampledAt, sample > (prior.activitySampledAt ?? .distantPast),
           now.timeIntervalSince(prior.activitySampledAt ?? .distantPast) >= WidgetSnapshot.activityLifetime - UsageRefreshPolicy.activeInterval {
            return .renewal
        }
        return nil
    }
}

private actor WidgetSnapshotWriter {
    var store: WidgetSnapshotStore?
    let resolveAppGroup: Bool
    var resolvedStore = false
    let diagnostics: DiagnosticRecorder
    var previous: WidgetSnapshot?
    var lastReload: WidgetSnapshot?

    init(store: WidgetSnapshotStore?, diagnostics: DiagnosticRecorder, resolveAppGroup: Bool = false) {
        self.store = store
        self.diagnostics = diagnostics
        self.resolveAppGroup = resolveAppGroup
    }

    func write(_ snapshot: WidgetSnapshot) -> Bool {
        if !resolvedStore {
            if resolveAppGroup { store = .appGroup() }
            resolvedStore = true
        }
        guard let store else { return false }
        let change = WidgetReloadReason.change(from: previous, to: snapshot)
        let reload = change ?? WidgetReloadReason.renewal(from: lastReload, to: snapshot)
        guard reload != nil || previous?.sampledAt != snapshot.sampledAt
                || snapshot.writtenAt.timeIntervalSince(previous?.writtenAt ?? .distantPast) >= 60 else { return false }
        do { try store.write(snapshot) } catch {
            diagnostics.record(.failure, fields: ["operation": .string("widgetSnapshot"), "category": .string("storage")])
            return false
        }
        previous = snapshot
        guard let reload else { return false }
        diagnostics.record(.operation, fields: ["operation": .string("widgetReload"), "reason": .string(reload.rawValue)])
        lastReload = snapshot
        return true
    }
}
