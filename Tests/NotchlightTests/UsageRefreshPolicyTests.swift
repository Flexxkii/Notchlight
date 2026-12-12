import Foundation
import WidgetShared
import Testing
@testable import Notchlight

struct UsageRefreshPolicyTests {
    @Test func healthyIdleReducesHelperLaunches() {
        #expect(UsageRefreshPolicy.delay(working: false, activityAvailable: true, hasUsage: true, failed: false) == 300)
    }

    @Test func activeWorkAndRecoveryStayFresh() {
        #expect(UsageRefreshPolicy.delay(working: true, activityAvailable: true, hasUsage: true, failed: false) == 60)
        #expect(UsageRefreshPolicy.delay(working: false, activityAvailable: false, hasUsage: true, failed: false) == 60)
        #expect(UsageRefreshPolicy.delay(working: false, activityAvailable: true, hasUsage: false, failed: false) == 60)
        #expect(UsageRefreshPolicy.delay(working: false, activityAvailable: true, hasUsage: true, failed: true) == 60)
    }

    @Test("thirty minutes of healthy reads with unresolved activity keep usage and timelines current")
    func healthyUncertainty() {
        let origin = Date(timeIntervalSince1970: 10_000)
        var sampled = origin
        var next = 0, reads = 0, reloads = 0
        var timeline: WidgetSnapshot?
        for second in stride(from: 0, to: 1800, by: 60) {
            let now = origin.addingTimeInterval(Double(second))
            if second >= next {
                reads += 1
                sampled = now
                next = second + Int(UsageRefreshPolicy.delay(working: false, activityAvailable: false,
                    hasUsage: true, failed: false, healthyUncertainReads: reads))
            }
            let value = WidgetSnapshot(connection: .connected, allowances: [
                .init(usedPercent: 45, durationMinutes: 300, resetsAt: nil)
            ], sampledAt: sampled, activity: .unavailable, activitySampledAt: now, writtenAt: now)
            if WidgetReloadReason.change(from: timeline, to: value) != nil ||
                WidgetReloadReason.renewal(from: timeline, to: value) != nil {
                timeline = value
                reloads += 1
            }
            #expect(now.addingTimeInterval(59).timeIntervalSince(sampled) < 300)
            #expect(timeline?.state(at: now.addingTimeInterval(59)) == .connected)
        }
        #expect(reads == 7)
        #expect(reloads == 4)
        #expect(UsageRefreshPolicy.delay(working: true, activityAvailable: true, hasUsage: true,
                                         failed: false, healthyUncertainReads: 2) == 60)
        #expect(UsageRefreshPolicy.delay(working: false, activityAvailable: false, hasUsage: true,
                                         failed: true, healthyUncertainReads: 2) == 60)
    }

    @Test("timeline renewals extend activity and usage before their independent deadlines")
    func deadlines() {
        let date = Date()
        let usage = WidgetAllowance(usedPercent: 45, durationMinutes: 300, resetsAt: nil)
        let initial = WidgetSnapshot(connection: .connected, allowances: [usage], sampledAt: date,
                                     activity: .idle, activitySampledAt: date, writtenAt: date)
        #expect(initial.currentActivity(at: date.addingTimeInterval(299)) == .idle)
        #expect(initial.currentActivity(at: date.addingTimeInterval(300)) == .unavailable)
        #expect(initial.state(at: date.addingTimeInterval(899)) == .connected)
        #expect(initial.state(at: date.addingTimeInterval(900)) == .stale)
        var next = initial
        next.activitySampledAt = date.addingTimeInterval(230)
        next.writtenAt = date.addingTimeInterval(239)
        #expect(WidgetReloadReason.renewal(from: initial, to: next) == nil)
        next.writtenAt = date.addingTimeInterval(240)
        #expect(WidgetReloadReason.renewal(from: initial, to: next) == .renewal)
        next.activity = .working
        #expect(WidgetReloadReason.change(from: initial, to: next) == .activity)
        next.selectedWindow = "weekly"
        #expect(WidgetReloadReason.change(from: initial, to: next) == .selection)
        next.allowances = [.init(usedPercent: 46, durationMinutes: 300, resetsAt: nil)]
        #expect(WidgetReloadReason.change(from: initial, to: next) == .allowance)
        next.connection = .stale
        #expect(WidgetReloadReason.change(from: initial, to: next) == .connection)
    }

    @Test("both windows use the first reset even when a different window is selected")
    func firstReset() {
        let now = Date(), reset = now.addingTimeInterval(60)
        let snapshot = WidgetSnapshot(connection: .connected, allowances: [
            .init(usedPercent: 45, durationMinutes: 300, resetsAt: now.addingTimeInterval(3600)),
            .init(usedPercent: 28, durationMinutes: 10_080, resetsAt: reset)
        ], selectedWindow: "fiveHour", sampledAt: now)
        #expect(snapshot.timelineDates(from: now).contains(reset))
        for delta in [-1.0, 0, 1] {
            let at = reset.addingTimeInterval(delta)
            #expect(snapshot.state(at: at) == (delta < 0 ? .connected : .stale))
            #expect(UsageFreshness.isCurrent(sampledAt: now, firstReset: reset, at: at) == (delta < 0))
            #expect(snapshot.displayedAllowances(medium: false, at: at).first?.usedPercent == 45)
        }
    }
}
