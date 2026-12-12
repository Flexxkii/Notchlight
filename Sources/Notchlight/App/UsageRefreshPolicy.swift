import Foundation

enum UsageRefreshPolicy {
    enum Reason: String, Sendable {
        case startup, accountChange, manual, wake, working, idle, recovery, reset, expired
    }

    static let idleInterval: TimeInterval = 300
    static let activeInterval: TimeInterval = 60

    static func delay(working: Bool, activityAvailable: Bool, hasUsage: Bool, failed: Bool,
                      healthyUncertainReads: Int = 0) -> TimeInterval {
        // A usage RPC cannot repair an unresolved local activity lifecycle.
        if working || failed || !hasUsage { return activeInterval }
        return activityAvailable || healthyUncertainReads >= 2 ? idleInterval : activeInterval
    }
}
