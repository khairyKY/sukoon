import ActivityKit
import BackgroundTasks
import Foundation
import SukoonCore

/// Sukoon's look at the newest reading while it is closed. iOS alone decides when, and may not for hours:
/// nothing here is proven, and no screen may say it is.
enum ClosedLook {
    static let id = "com.sukoon.app.look"

    static func plan(_ on: Bool) {
        guard on else { return BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id) }
        let request = BGAppRefreshTaskRequest(identifier: id)
        request.earliestBeginDate = Date().addingTimeInterval(5 * 60) // the earliest iOS may, not a promise
        try? BGTaskScheduler.shared.submit(request)
    }
}

/// Your newest reading on the Lock Screen and in the Dynamic Island. It moves only while Sukoon runs, then greys out by itself.
@MainActor
enum LiveReading {
    private static var shown: LiveGlucose.ContentState?

    static func show(_ reading: Reading?, now: Date) {
        let live = Activity<LiveGlucose>.activities.filter { $0.activityState == .active || $0.activityState == .stale }
        guard let reading else {
            if shown != nil || !live.isEmpty { shown = nil; Task { for one in live { await one.end(nil, dismissalPolicy: .immediate) } } }
            return
        }
        guard (-120...LiveGlucose.fresh).contains(now.timeIntervalSince(reading.at)) else { return } // left to go grey
        let level = Level(reading.mgDl)
        let state = LiveGlucose.ContentState(
            value: reading.mgDl,
            arrow: reading.trend.flatMap { (-2...2).contains($0) ? ["arrow.down", "arrow.down.right", "arrow.right", "arrow.up.right", "arrow.up"][$0 + 2] : nil },
            state: level.isLow ? S("alarm_low_title") : level == .high ? S("alarm_high_title") : t("In range", "في المدى", "ضمن النطاق"),
            old: S("alarm_signal_title"), at: reading.at, tone: level.isLow ? .low : level == .high ? .high : .inRange)
        guard state != shown || live.isEmpty else { return }
        shown = state
        let content = ActivityContent(state: state, staleDate: reading.at.addingTimeInterval(LiveGlucose.fresh))
        if live.isEmpty {
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            _ = try? Activity.request(attributes: LiveGlucose(), content: content)
        } else {
            Task { for one in live { await one.update(content) } }
        }
    }
}
