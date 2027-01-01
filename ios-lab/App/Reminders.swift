import Foundation
import SukoonCore
import UIKit
import UserNotifications

/// Local reminders. Planned reminders use only information available when Sukoon plans them.
enum Reminders {
    private static let prefix = "plan-"
    /// The first start has its own page for notifications: nothing asks before it, or before someone signs in.
    @MainActor static var welcoming = false
    private static let askedKey = "reminders.authorizationAsked"
    private static let bookedKey = "reminders.plannedDates"
    private static let horizon: TimeInterval = 48 * 3600
    private static let clock = ContinuousClock()

    @MainActor private static var requestedAt: ContinuousClock.Instant?
    @MainActor private static var refreshTask: Task<Void, Never>?
    @MainActor private static var failurePending = false

    static func ask() async -> Bool {
        UserDefaults.standard.set(true, forKey: askedKey)
        do {
            return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        } catch {
            await reportFailure()
            return false
        }
    }

    static func refused() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus == .denied
    }

    /// 15 minutes after "I've treated it".
    static func checkAgain() {
        Task {
            guard await ask() else { return }
            do {
                try await add(
                    "check",
                    t("Check your glucose again", "افحص السكر تاني", "افحص سكرك مجددًا"),
                    t("It's been 15 minutes since you treated a low.", "عدّى ١٥ دقيقة من ساعة ما اتصرّفت.", "مرّت ١٥ دقيقة منذ أن عالجتَ الهبوط."),
                    at: Date().addingTimeInterval(15 * 60)
                )
            } catch {
                await reportFailure()
            }
        }
    }

    static func forgetCheck() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["check"])
    }

    /// A free signature lasts seven days. A changed expiry replaces the old reminders.
    static func renewal(_ ends: Date) async {
        guard await ask() else { return }
        let warnings = [
            ("renew-72", 72, t("3 days", "٣ أيام")),
            ("renew-48", 48, t("2 days", "يومين", "يومان")),
            ("renew-24", 24, t("1 day", "يوم", "يوم واحد")),
            ("renew-12", 12, t("12 hours", "١٢ ساعة")),
        ]
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: warnings.map { $0.0 })
        var failed = false
        for (id, hours, left) in warnings {
            let title = t("Sukoon stops opening in \(left)", "سكون هيبطّل يفتح خلال \(left)", "سيتوقف سكون عن الفتح خلال \(left)")
            let body = t("Open SideStore and tap Refresh All.", "افتح SideStore ودوس Refresh All.", "افتح SideStore واضغط Refresh All.")
            do {
                try await add(id, title, body, at: ends.addingTimeInterval(Double(-hours * 3600)))
            } catch {
                failed = true
            }
        }
        if failed { await reportFailure() }
    }

    /// Waits for edits to settle and keeps notification replacements serial.
    @MainActor
    static func refresh(_ app: AppModel) async {
        requestedAt = clock.now
        if refreshTask == nil {
            refreshTask = Task { @MainActor in
                defer { refreshTask = nil }
                while let stamp = requestedAt {
                    try? await clock.sleep(until: stamp.advanced(by: .seconds(1)))
                    guard requestedAt == stamp else { continue }
                    requestedAt = nil
                    await replacePlans(app)
                }
            }
        }
        await refreshTask?.value
    }

    @MainActor
    private static func replacePlans(_ app: AppModel) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        guard requestedAt == nil else { return }

        let oldIDs = Set(pending.map(\.identifier).filter { $0.hasPrefix(prefix) })
        if !oldIDs.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: Array(oldIDs))
        }

        let defaults = UserDefaults.standard
        let dates = defaults.dictionary(forKey: bookedKey) as? [String: Double] ?? [:]
        let now = Date().timeIntervalSince1970
        // Keep elapsed bookings for deduplication and the daily finger-prick cap.
        var booked = dates.filter { $0.value <= now && $0.value > now - horizon }
        let waiting = dates.filter { $0.value > now && oldIDs.contains($0.key) }
        defer {
            if booked != dates { defaults.set(booked, forKey: bookedKey) }
            showFailure()
        }

        let room = min(40, max(0, 64 - (pending.count - oldIDs.count)))
        guard room > 0, canPlan(app) else { return }
        let settings = await center.notificationSettings()
        guard requestedAt == nil, canPlan(app) else { return }

        var plans = makePlans(app, sent: booked, waiting: waiting)
        guard !plans.isEmpty else { return }
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            break
        case .notDetermined:
            guard !defaults.bool(forKey: askedKey), await ask() else { return }
            guard requestedAt == nil, canPlan(app) else { return }
            plans = makePlans(app, sent: booked, waiting: waiting)
        case .denied:
            return
        @unknown default:
            return
        }

        for plan in plans.prefix(room) {
            guard requestedAt == nil, canPlan(app) else { return }
            do {
                if try await add(plan.id, plan.title, plan.body, at: plan.at, quiet: plan.id.hasPrefix(prefix + "morning") || plan.id.hasPrefix(prefix + "supplies")) {
                    booked[plan.id] = plan.at.timeIntervalSince1970
                }
            } catch {
                failurePending = true
            }
        }
    }

    @MainActor
    private static func canPlan(_ app: AppModel) -> Bool {
        #if DEBUG
        if Demo.on { return false }
        #endif
        return app.signedIn == true && !welcoming && app.own && !app.source.isMadeUp && !app.logbookBroken
    }

    @MainActor
    private static func makePlans(_ app: AppModel, sent: [String: Double], waiting: [String: Double]) -> [Plan] {
        let now = max(app.now, Date())
        let events = app.mine.filter { $0.at <= now }
        let readings = app.feed.readings.filter { $0.at <= now }
        var planner = Planner(now: now, prefs: app.prefs, events: events, readings: readings, sent: sent, waiting: waiting)
        return planner.make()
    }

    @discardableResult
    private static func add(_ id: String, _ title: String, _ body: String, at date: Date, quiet: Bool = false) async throws -> Bool {
        let delay = date.timeIntervalSinceNow
        guard delay > 1 else { return false }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if quiet {
            content.interruptionLevel = .passive
        } else {
            content.sound = .default
        }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
        try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        return true
    }

    @MainActor
    private static func reportFailure() {
        failurePending = true
        showFailure()
    }

    @MainActor
    private static func showFailure() {
        guard failurePending else { return }
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard var top = scene?.windows.first(where: \.isKeyWindow)?.rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }
        guard top.viewIfLoaded?.window != nil, !top.isBeingDismissed, !(top is UIAlertController) else { return }

        let alert = UIAlertController(
            title: S("reminder_channel"),
            message: t("Couldn't set all reminders.", "مقدرناش نضبط كل التذكيرات.", "تعذّر ضبط جميع التذكيرات."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: t("OK", "تمام", "حسنًا"), style: .default))
        failurePending = false
        top.present(alert, animated: true)
    }

    /// The words and fire time of one pending notification.
    private struct Plan {
        let id: String
        let at: Date
        let title: String
        let body: String
    }

    /// Builds a bounded plan from one snapshot of the logbook and settings.
    @MainActor
    private struct Planner {
        let now: Date
        let prefs: Prefs
        let events: [LogEntry]
        let readings: [Reading]
        let sent: [String: Double]
        let waiting: [String: Double]
        private var plans: [Plan] = []
        private let calendar: Calendar = {
            var value = Calendar(identifier: .gregorian)
            value.timeZone = .current
            return value
        }()

        init(now: Date, prefs: Prefs, events: [LogEntry], readings: [Reading], sent: [String: Double], waiting: [String: Double]) {
            self.now = now
            self.prefs = prefs
            self.events = events
            self.readings = readings
            self.sent = sent
            self.waiting = waiting
        }

        private var end: Date { now.addingTimeInterval(Reminders.horizon) }

        mutating func make() -> [Plan] {
            basal()
            morning()
            mealsAndDoses()
            checks()
            workouts()
            mealWatch()
            ketones()
            supplies()
            return plans.sorted { $0.at == $1.at ? $0.id < $1.id : $0.at < $1.at }
        }

        private func fire(_ key: String, at due: Date, grace: TimeInterval = 0, delay: TimeInterval = 5) -> Date? {
            let id = Reminders.prefix + key
            guard sent[id] == nil, due <= end else { return nil }
            if now.timeIntervalSince(due) < -1 { return due }
            guard grace > 0, now.timeIntervalSince(due) < grace else { return nil }
            if let stamp = waiting[id], stamp > now.timeIntervalSince1970 + 1 {
                let kept = Date(timeIntervalSince1970: stamp)
                return kept <= end ? kept : nil
            }
            return now.addingTimeInterval(delay)
        }

        private mutating func append(_ key: String, at: Date, _ title: String, _ body: String) {
            plans.append(Plan(id: Reminders.prefix + key, at: at, title: title, body: body))
        }

        private mutating func book(_ key: String, at due: Date, _ title: String, _ body: String,
                                   grace: TimeInterval = 0, delay: TimeInterval = 5) {
            guard let at = fire(key, at: due, grace: grace, delay: delay) else { return }
            append(key, at: at, title, body)
        }

        private func minute(_ value: Int) -> Int { min(max(value, 0), 1439) }

        private var days: [Date] {
            let today = calendar.startOfDay(for: now)
            return (0...3).compactMap { offset in
                guard let date = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
                let start = calendar.startOfDay(for: date)
                return start <= end ? start : nil
            }
        }

        private func daily(_ value: Int) -> [Date] {
            let minute = minute(value)
            return days.map { start in
                if minute == 0 { return start }
                return BasalReminder.nextAt(now: start, minuteOfDay: minute, timeZone: calendar.timeZone)
            }.filter { $0 > now && $0 <= end }
        }

        private func dateID(_ date: Date) -> String {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
        }

        private mutating func basal() {
            guard prefs.basalOn else { return }
            let settings = BasalReminderSettings(enabled: true, minuteOfDay: minute(prefs.basalMinute))
            let body = S("reminder_basal_body")
            let title = withoutSyringe(S("reminder_basal_title"))
            let later = withoutSyringe(S("reminder_basal_title_again"))
            var dueTimes = daily(settings.minuteOfDay)
            if let overdue = BasalReminder.overdue(events, settings: settings, now: now, timeZone: calendar.timeZone),
               overdue.late < BasalReminder.late {
                dueTimes.insert(overdue.due, at: 0)
            }
            for due in dueTimes where !BasalReminder.taken(events, now: due) {
                let key = "basal-\(dateID(due))"
                book(key, at: due, title, body)
                let late = due.addingTimeInterval(BasalReminder.late)
                if !BasalReminder.taken(events, now: late) {
                    book("\(key)-late", at: late, later, body)
                }
            }
        }

        private func withoutSyringe(_ title: String) -> String {
            title.replacingOccurrences(of: "\u{1F489}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        }

        /// The watch after a smaller meal: a word at 30 and 60 minutes. Android reads your glucose then; a booked reminder can't.
        private mutating func mealWatch() {
            guard let start = prefs.mealWatchStart, let until = Modes.mealWatch(until: prefs.mealWatchUntil, start: start, events: events, now: now) else { return }
            for minutes in [30, 60] where start.addingTimeInterval(Double(minutes * 60)) < until {
                book("mealwatch-\(Int(start.timeIntervalSince1970))-\(minutes)", at: start.addingTimeInterval(Double(minutes * 60)), t("After your smaller meal: check your glucose", "بعد الوجبة الأصغر: بُص على السكر", "بعد الوجبة الأصغر: افحص سكرك"), S("meal_watch_check_falling"))
            }
        }

        private mutating func morning() {
            guard prefs.morningOn else { return }
            let fallback = t("Open Sukoon to see yesterday’s summary.", "افتح سكون عشان تشوف ملخّص امبارح.", "افتح سكون لعرض ملخّص الأمس.")
            for at in daily(prefs.morningMinute) {
                let key = "morning-\(dateID(at))"
                let midnight = calendar.startOfDay(for: at)
                guard midnight <= now,
                      let yesterday = calendar.date(byAdding: .day, value: -1, to: midnight),
                      let summary = MorningSummary.yesterday(readings, from: calendar.startOfDay(for: yesterday), to: midnight)
                else {
                    book(key, at: at, S("morning_channel"), fallback)
                    continue
                }
                let words = MorningSummary.words(summary)
                let body = words.compactMap(morningLine).joined(separator: " · ")
                book(key, at: at, S("morning_title", summary.inRange), body)
            }
        }

        private func morningLine(_ word: MorningSummary.Word) -> String? {
            switch word {
            case .noLows: return S("morning_no_lows")
            case .lows(let count, let lowest): return S("morning_lows", count, lowest)
            case .noHighs: return S("morning_no_highs")
            case .highs(let minutes): return S("morning_highs", length(minutes))
            case .title, .insight: return nil
            }
        }

        private mutating func mealsAndDoses() {
            guard prefs.mealReminder || prefs.doseCheckIns else { return }
            let cutoff = now.addingTimeInterval(-3 * 3600)
            let recent = Array(events.filter { $0.at >= cutoff })
            for entry in recent {
                if prefs.mealReminder, MealTimes.isMeal(entry) {
                    let key = "meal-insulin-\(entry.id.uuidString)"
                    let due = entry.at.addingTimeInterval(MealReminder.wait)
                    let grace = 3 * 3600 - MealReminder.wait
                    guard let at = fire(key, at: due, grace: grace, delay: 60),
                          MealReminder.needsInsulin(entry, events: recentWithLeadIn(cutoff), now: at)
                    else { continue }
                    let note = entry.note ?? S("meal_reminder_meal")
                    let body = S("meal_reminder_body", note, grouped(entry.value ?? 0), time(entry.at))
                    append(key, at: at, S("meal_reminder_title"), body)
                } else if prefs.doseCheckIns, entry.kind == .insulin {
                    let due = entry.at.addingTimeInterval(DoseCheck.noFoodAfter)
                    guard due > now, DoseCheck.noFood(entry, events: recent, readings: readings, now: now) else { continue }
                    let title = t("Did you eat?", "أكلت؟", "هل أكلت؟")
                    let body = t(
                        "You logged rapid insulin at \(time(entry.at)). Open Sukoon to check your log.",
                        "سجّلت أنسولين سريع الساعة \(time(entry.at)). افتح سكون وبصّ على السجل.",
                        "سجّلت أنسولين سريع المفعول عند \(time(entry.at)). افتح سكون لمراجعة السجل."
                    )
                    book("dose-food-\(entry.id.uuidString)", at: due, title, body)
                }
            }
        }

        private func recentWithLeadIn(_ cutoff: Date) -> [LogEntry] {
            let start = cutoff.addingTimeInterval(-3600)
            return Array(events.filter { $0.at >= start })
        }

        private mutating func checks() {
            var settings = prefs.checks
            settings.bedtimeMinute = minute(settings.bedtimeMinute)
            settings.fixed = settings.fixed.filter { (0..<1440).contains($0.value) }
            let fingerPrickMode = readings.last.map { now.timeIntervalSince($0.at) >= 30 * 60 } ?? true
            guard settings.mealMissing || (fingerPrickMode && (settings.beforeMeals || settings.afterMeals || settings.bedtime || settings.afterLow)) else { return }

            let learned = MealTimes.learned(events, now: now, timeZone: calendar.timeZone)
            let cutoff = now.addingTimeInterval(-30 * 3600)
            let recent = Array(events.filter { $0.at >= cutoff }).filter(\.isValid)
            let checkPrefix = Reminders.prefix + "check-"
            var sentChecks: [String: Date] = [:]
            for (id, seconds) in sent where id.hasPrefix(checkPrefix) {
                sentChecks[String(id.dropFirst(checkPrefix.count))] = Date(timeIntervalSince1970: seconds)
            }

            var dueByKey: [String: Due] = [:]
            for start in days {
                let due = CheckPlan.plan(now: max(start, now), timeZone: calendar.timeZone, events: recent,
                                         fingerPrickMode: fingerPrickMode, settings: settings, learned: learned, sent: sentChecks)
                for check in due where check.kind != .afterLow && dueByKey[check.key] == nil {
                    dueByKey[check.key] = check
                }
            }
            if fingerPrickMode && settings.afterLow {
                for check in lowChecks(recent, sent: sentChecks) { dueByKey[check.key] = check }
            }

            let cap = min(max(settings.cap, CheckSettings.capRange.lowerBound), CheckSettings.capRange.upperBound)
            var used: [Date: Int] = [:]
            for (key, at) in sentChecks where key.hasPrefix("pre:") || key.hasPrefix("post:") || key.hasPrefix("bed:") {
                used[calendar.startOfDay(for: at), default: 0] += 1
            }
            let last = recent.last { $0.kind == .fingerstick }
            let ordered = dueByKey.values.sorted { $0.at == $1.at ? $0.key < $1.key : $0.at < $1.at }
            for check in ordered {
                let key = "check-\(check.key)"
                let grace = check.kind == .afterLow ? 0 : CheckPlan.grace
                guard let at = fire(key, at: check.at, grace: grace) else { continue }
                let start = calendar.startOfDay(for: at)
                if check.kind.capped {
                    guard used[start, default: 0] < cap else { continue }
                    used[start, default: 0] += 1
                }
                let (title, body) = checkWords(check, lastPrick: last)
                append(key, at: at, title, body)
            }
        }

        private func lowChecks(_ events: [LogEntry], sent: [String: Date]) -> [Due] {
            let settings = CheckSettings(beforeMeals: false, afterMeals: false, bedtime: false, mealMissing: false)
            var counted = sent
            var result: [Due] = []
            while let check = CheckPlan.plan(now: now, timeZone: calendar.timeZone, events: events,
                                              fingerPrickMode: true, settings: settings, learned: [:], sent: counted).first {
                counted[check.key] = check.at
                if check.at > now { result.append(check) }
            }
            return result
        }

        private func slotName(_ slot: MealSlot?) -> String {
            switch slot {
            case .breakfast?: return S("checks_breakfast")
            case .lunch?: return S("checks_lunch")
            default: return S("checks_dinner")
            }
        }

        private func checkWords(_ due: Due, lastPrick: LogEntry?) -> (String, String) {
            let last = lastPrick.flatMap { entry in
                entry.value.map { S("checks_last_prick", Int($0.rounded()), time(entry.at)) }
            } ?? ""
            switch due.kind {
            case .beforeMeal:
                return (S("checks_before_title", slotName(due.slot)), last)
            case .afterMeal:
                return (S("checks_after_title"), S("checks_after_body", time(due.since ?? due.at)))
            case .bedtime:
                return (S("checks_bed_title"), last)
            case .afterLow:
                let since = due.since ?? due.at
                let first = due.at.timeIntervalSince(since) == CheckPlan.lowRecheck
                let title = first ? S("checks_low_title") : t("Finger-prick reminder", "تذكير بقياس السكر من الصباع", "تذكير بفحص السكر بوخز الإصبع")
                return (title, S("checks_low_body", due.mgDl ?? 0, time(since)))
            case .mealMissing:
                let meal = due.at.addingTimeInterval(-CheckPlan.mealWait)
                return (S("checks_meal_title", slotName(due.slot)), S("checks_meal_body", time(meal)))
            case .dayGaps:
                let gaps = due.gaps.map { slotName($0) }.joined(separator: S("checks_list_sep"))
                return (S("checks_gaps_title"), S("checks_gaps_body", gaps))
            }
        }

        private mutating func workouts() {
            guard prefs.afterWorkoutCheck else { return }
            let cutoff = now.addingTimeInterval(-26 * 3600)
            let logged = events.filter { $0.at >= cutoff }.filter { $0.kind == .activity && $0.isValid }
            let overdue = Set(AfterWorkoutCheck.dueWorkouts(logged, now: now, done: []).map(\.id))
            let title = t("After-workout check", "تذكير بعد التمرين", "تذكير بعد التمرين")
            let body = t("Open Sukoon and check your glucose.", "افتح سكون وبصّ على السكر.", "افتح سكون وتفقّد مستوى السكر.")
            for (entry, workout) in zip(logged, Modes.workouts(logged)) {
                let due = workout.end.addingTimeInterval(30 * 60)
                book("workout-\(entry.id.uuidString)", at: due, title, body, grace: overdue.contains(entry.id) ? 60 * 60 : 0)
            }
        }

        private mutating func ketones() {
            guard let sick = prefs.sickSince, sick <= now else { return }
            let last = events.last { $0.kind == .ketone }?.at ?? sick
            let interval = Modes.KETONES_EVERY
            let anchor = max(sick, last)
            let intervals = max(1, floor(now.timeIntervalSince(anchor) / interval))
            var due = anchor.addingTimeInterval(intervals * interval)
            let title = S("home_brief_ketones_due_title")
            let body = S("home_brief_ketones_due_body")
            while due <= end {
                let key = "ketones-\(due.timeIntervalSince1970.rounded(.down))"
                let nearNext = due <= now && due.addingTimeInterval(interval).timeIntervalSince(now) < 15 * 60
                if !nearNext { book(key, at: due, title, body, grace: interval) }
                due = due.addingTimeInterval(interval)
            }
        }

        private mutating func supplies() {
            guard !prefs.stock.isEmpty || prefs.pickup.next != nil else { return }
            var stockLines: [String] = []
            for kind in PenKind.allCases {
                guard let stock = prefs.stock[kind.rawValue] else { continue }
                let perDay = Supply.perDay(events, kind: kind, now: now, timeZone: calendar.timeZone)
                let remaining = Supply.remaining(stock, events: events, kind: kind)
                guard let left = Supply.daysLeft(remaining, perDay: perDay), left <= Supply.lowDays else { continue }
                stockLines.append(kind == .long ? S("supply_low_long", left) : S("supply_low_rapid", left))
            }
            for at in daily(10 * 60) {
                var lines = stockLines
                if let pickup = prefs.pickup.next,
                   let days = Supply.daysToPickup(prefs.pickup, today: at, timeZone: calendar.timeZone),
                   days <= prefs.pickup.remindDays {
                    let key = SuppliesReminder.pickupLine(daysTo: days)
                    if days > 0 {
                        let locale = wordsLocale
                        let weekday = pickup.formatted(.dateTime.weekday(.wide).locale(locale))
                        lines.insert(S(key, weekday), at: 0)
                    } else {
                        lines.insert(S(key), at: 0)
                    }
                }
                guard let title = lines.first else { continue }
                book("supplies-\(dateID(at))", at: at, title, lines.dropFirst().joined(separator: "\n"))
            }
        }
    }
}
