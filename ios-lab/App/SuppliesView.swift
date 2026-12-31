import SukoonCore
import SwiftUI
import UserNotifications

/// Tracks pen stock and the next insurance pickup.
struct SuppliesView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.scenePhase) private var phase
    @State private var editing: Editor?
    @State private var date = Date()
    @State private var problem: String?

    /// The sheet for the current change.
    private enum Editor: Hashable, Identifiable {
        case stock(PenKind), date, pickedUp

        var id: Self { self }
    }

    /// The inputs for the pickup notification.
    private struct PickupSchedule: Equatable {
        let pickup: Pickup
        let sample: Bool
        let active: Bool
    }

    private var logAvailable: Bool { app.own && !app.logbookBroken && !app.source.isMadeUp }
    private var events: [LogEntry] { logAvailable ? app.mine.filter { $0.at <= app.now } : [] }
    private var pickup: Pickup { app.prefs.pickup }

    var body: some View {
        let schedule = PickupSchedule(pickup: pickup, sample: app.source.isMadeUp, active: phase == .active)
        Page(title: t("Supplies", "المستلزمات", "المستلزمات"), bar: false) {
            if app.source.isMadeUp { Notice(t("Sample data", "بيانات للتجربة", "بيانات تجريبية")) }
            if app.logbookBroken {
                Notice(t("Couldn’t read the logbook.", "السجل ما اتقراش.", "تعذّرت قراءة السجل."))
            }
            if let problem { Notice(problem) }
            ForEach(PenKind.allCases, id: \.rawValue) { kind in
                if let stock = app.prefs.stock[kind.rawValue] {
                    penCard(kind, stock)
                } else {
                    setupRow(kind)
                }
            }
            pickupCard
        }
        .sheet(item: $editing, content: editor)
        .task(id: schedule) {
            if schedule.active { await schedulePickup(schedule) }
        }
    }

    private func setupRow(_ kind: PenKind) -> some View {
        Rows {
            Button { editing = .stock(kind) } label: {
                Row(title: penName(kind), sub: S("supply_set_up_body")) {
                    Text(S("supply_set_up")).font(.subheadline.weight(.semibold)).foregroundStyle(Look.green)
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func penCard(_ kind: PenKind, _ stock: Stock) -> some View {
        let doses = events
        let remaining = Supply.remaining(stock, events: doses, kind: kind)
        let perDay = logAvailable ? Supply.perDay(doses, kind: kind, now: app.now) : nil
        let days = Supply.daysLeft(remaining, perDay: perDay)
        let low = days.map { $0 <= Supply.lowDays } ?? false
        let units = max(stock.penUnits, 1)
        let open = min(max(remaining - Double(stock.pens) * Double(units), 0), Double(units))
        let filled = remaining >= Double(stock.pens) * Double(units)
            ? stock.pens : Int(max(remaining / Double(units), 0))
        let lastDay = days.flatMap { addDays($0, to: app.now) }
        let left = S("supply_left_line", stock.pens, Int(open))
        let line = lastDay.map { left + " · " + S("supply_until", day($0)) } ?? left
        return Card(fill: low ? Look.notice : Look.card) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 16) {
                    dayFigure(days, low: low)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(penName(kind)).font(.body.weight(.semibold)).foregroundStyle(low ? Look.noticeInk : Look.ink)
                        penIcons(stock.pens, filled: filled, open: open / Double(units), low: low)
                        Text(line).font(.subheadline).foregroundStyle(Look.sub)
                        if perDay == nil && logAvailable { Text(S("supply_need_doses")).font(.footnote).foregroundStyle(Look.sub) }
                    }
                }
                Flow {
                    action(S("supply_opened_pen")) {
                        app.prefs.stock[kind.rawValue] = Supply.openPen(stock, now: app.now)
                    }
                    action(S("supply_edit")) { editing = .stock(kind) }
                }
            }
        }
    }

    private func dayFigure(_ days: Int?, low: Bool) -> some View {
        VStack(spacing: 0) {
            Text(days.map { grouped(Double($0)) } ?? "–").font(Look.figure(28)).monospacedDigit()
            Text(S("supply_days")).font(.footnote)
        }
        .foregroundStyle(low ? Look.noticeInk : Look.green)
        .padding(10).frame(minWidth: 68, minHeight: 68)
        .background(low ? Look.sand : Look.mist, in: .capsule)
        .accessibilityElement(children: .combine)
    }

    private func penIcons(_ pens: Int, filled: Int, open: Double, low: Bool) -> some View {
        let ink = low ? Look.noticeInk : Look.green
        return Flow(gap: 3) {
            Icon("ic_insulin", 14).foregroundStyle(ink.opacity(0.25 + 0.75 * open))
            ForEach(0..<min(max(pens, 0), 12), id: \.self) { index in
                Icon("ic_insulin", 14).foregroundStyle(index < filled ? ink : Look.sub.opacity(0.35))
            }
        }
        .accessibilityHidden(true)
    }

    private var pickupCard: some View {
        let soon = Supply.daysToPickup(pickup, today: app.now).map { $0 <= pickup.remindDays } ?? false
        let next = pickup.next.map { S("pickup_next", day($0)) } ?? S("pickup_none")
        return Card(fill: soon ? Look.notice : Look.card) {
            VStack(alignment: .leading, spacing: 8) {
                Text(S("pickup_title")).font(.body.weight(.semibold)).foregroundStyle(soon ? Look.noticeInk : Look.ink)
                Button {
                    date = pickup.next ?? addDays(pickup.everyDays, to: app.now) ?? app.now
                    editing = .date
                } label: {
                    HStack(spacing: 8) {
                        Text(next).font(.body.weight(.semibold))
                        Spacer(minLength: 0)
                        Icon("ic_chevron", 16)
                    }
                    .frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain)
                Text(S("pickup_every")).font(.subheadline).foregroundStyle(Look.sub)
                Pills(options: dayChoices([28, 30, 60, 90]), chosen: $app.prefs.pickup.everyDays)
                Text(S("pickup_remind")).font(.subheadline).foregroundStyle(Look.sub)
                Pills(options: dayChoices([1, 2, 3, 5, 7]), chosen: $app.prefs.pickup.remindDays)
                if pickup.next != nil {
                    Button(S("pickup_done")) { editing = .pickedUp }
                        .buttonStyle(BigButton()).padding(.top, 4)
                }
            }
        }
    }

    private func dayChoices(_ choices: [Int]) -> [(Int, String)] {
        choices.map { ($0, S("pickup_days", $0)) }
    }

    private func action(_ title: String, run: @escaping () -> Void) -> some View {
        Button(title, action: run)
            .font(.subheadline.weight(.semibold)).foregroundStyle(Look.green)
            .padding(.horizontal, 4).frame(minHeight: 44).contentShape(.rect)
            .buttonStyle(.plain)
    }

    @ViewBuilder private func editor(_ editor: Editor) -> some View {
        switch editor {
        case .stock(let kind):
            StockEditor(name: penName(kind), kind: kind, stock: app.prefs.stock[kind.rawValue], save: { stock in
                app.prefs.stock[kind.rawValue] = stock
                editing = nil
            })
        case .date:
            Sheet(title: S("pickup_title")) {
                Card {
                    DatePicker(S("pickup_title"), selection: $date, displayedComponents: .date)
                        .datePickerStyle(.graphical).labelsHidden().accessibilityLabel(S("pickup_title"))
                }
                Button(S("entry_save")) {
                    app.prefs.pickup.next = Calendar.current.startOfDay(for: date)
                    editing = nil
                }
                .buttonStyle(BigButton())
            }
        case .pickedUp:
            let kinds = PenKind.allCases.filter { app.prefs.stock[$0.rawValue] != nil }
            PickupEditor(kinds: kinds, name: penName, canCount: !app.logbookBroken && app.own, save: countPickup)
        }
    }

    private func countPickup(_ additions: [String: Int]) -> Bool {
        let now = app.now
        guard let next = addDays(pickup.everyDays, to: now) else { return false }
        var prefs = app.prefs
        let doses = events
        for kind in PenKind.allCases {
            let key = kind.rawValue
            guard let count = additions[key], count > 0, let stock = prefs.stock[key] else { continue }
            guard !app.logbookBroken, app.own, count <= Int32.max - stock.pens else { return false }
            let remaining = Supply.remaining(stock, events: doses, kind: kind)
            prefs.stock[key] = Supply.addPens(stock, remainingNow: remaining, added: count, now: now)
        }
        prefs.pickup.next = next
        app.prefs = prefs
        editing = nil
        return true
    }

    private func addDays(_ days: Int, to date: Date) -> Date? {
        let calendar = Calendar.current
        return calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: date))
    }

    private func penName(_ kind: PenKind) -> String {
        kind == .rapid ? S("supply_rapid") : S("supply_long")
    }

    private func schedulePickup(_ schedule: PickupSchedule) async {
        let center = UNUserNotificationCenter.current()
        let id = "settings-supplies-pickup"
        let calendar = Calendar.current
        guard !schedule.sample, let next = schedule.pickup.next,
              let days = Supply.daysToPickup(schedule.pickup, today: app.now), days >= 0,
              let first = addDays(-min(max(schedule.pickup.remindDays, 0), 365), to: next) else {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            problem = nil
            return
        }
        let date = max(first, calendar.startOfDay(for: app.now))
        guard let at = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: date), at > app.now else {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            problem = nil
            return
        }
        let allowed = await Reminders.ask()
        guard !Task.isCancelled else { return }
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard allowed else {
            problem = t("iPhone notifications are off for Sukoon.", "إشعارات سكون مقفولة على الآيفون.", "إشعارات سكون متوقفة على الآيفون.")
            return
        }
        let content = UNMutableNotificationContent()
        content.title = S("pickup_title")
        content.body = S("pickup_next", day(next))
        content.sound = .default
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: at)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        do {
            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            if !Task.isCancelled { problem = nil }
        } catch {
            if !Task.isCancelled {
                problem = t("Couldn’t set the pickup reminder.", "تنبيه الاستلام ما اتظبطش.", "تعذّر ضبط تذكير الاستلام.")
            }
        }
    }
}

/// Enters a fresh count of unopened pens and the open pen.
private struct StockEditor: View {
    @EnvironmentObject private var app: AppModel
    let name: String
    let stock: Stock?
    let save: (Stock?) -> Void
    @State private var units: Int
    @State private var pens: Int
    @State private var open: String

    init(name: String, kind: PenKind, stock: Stock?, save: @escaping (Stock?) -> Void) {
        self.name = name
        self.stock = stock
        self.save = save
        let size = stock?.penUnits ?? (kind == .long ? 450 : 300)
        let openUnits = min(max(stock?.openLeft ?? Double(size), 0), 999)
        _units = State(initialValue: size)
        _pens = State(initialValue: max(stock?.pens ?? 0, 0))
        _open = State(initialValue: String(Int(openUnits)))
    }

    var body: some View {
        Sheet(title: name) {
            Card {
                Text(S("supply_pen_size")).font(.subheadline).foregroundStyle(Look.sub)
                Pills(options: [300, 450, 900].map { ($0, S("supply_units", $0)) }, chosen: $units)
                    .padding(.top, 6)
            }
            Rows {
                Stepped(title: S("supply_unopened"), value: grouped(Double(pens)),
                        less: { if pens > 0 { pens -= 1 } },
                        more: { if pens < Int32.max { pens += 1 } })
                TextField(S("supply_open_left"), text: $open)
                    .font(.body).keyboardType(.numberPad)
                    .padding(.horizontal, 16).frame(minHeight: 52)
                    .onChange(of: open) { _, text in
                        open = text.compactMap(\.wholeNumberValue).filter { $0 < 10 }.prefix(3).map { String($0) }.joined()
                    }
            }
            Button(S("entry_save")) {
                let count = min(max(Int(open) ?? 0, 0), units)
                save(Stock(penUnits: units, pens: pens, openLeft: Double(count), at: app.now))
            }
            .buttonStyle(BigButton())
            if stock != nil {
                Button(S("supply_remove"), role: .destructive) { save(nil) }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Look.red).frame(minHeight: 44)
            }
        }
    }
}

/// Counts the new pens received at a pickup.
private struct PickupEditor: View {
    let kinds: [PenKind]
    let name: (PenKind) -> String
    let canCount: Bool
    let save: ([String: Int]) -> Bool
    @State private var counts: [String: Int] = [:]
    @State private var failed = false

    var body: some View {
        Sheet(title: S("pickup_how_many")) {
            if failed {
                Notice(t("Couldn’t save the pickup.", "الاستلام ما اتحفظش.", "تعذّر حفظ الاستلام."))
            }
            if kinds.isEmpty {
                SmallNote(S("pickup_no_counts"))
            } else if !canCount {
                Notice(t("Your dose log isn’t available here.", "سجل جرعاتك مش متاح هنا.", "سجل جرعاتك غير متاح هنا."))
            } else {
                Rows {
                    ForEach(kinds, id: \.rawValue) { kind in
                        let key = kind.rawValue
                        let count = counts[key, default: 0]
                        Stepped(title: name(kind), value: grouped(Double(count)),
                                less: { if count > 0 { counts[key] = count - 1 } },
                                more: { if count < Int32.max { counts[key] = count + 1 } })
                    }
                }
            }
            Button(S("entry_save")) { failed = !save(counts) }
                .buttonStyle(BigButton())
        }
    }
}
