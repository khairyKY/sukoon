import SukoonCore
import SwiftUI

struct NowView: View {
    @EnvironmentObject private var app: AppModel
    @State private var answered: Bool?

    private var last: Reading? { app.feed.readings.last }
    private var fresh: Bool { app.feed.isFresh(now: app.now) }
    private var level: Level? { fresh ? last.map { Level($0.mgDl) } : nil }
    private var trend: Int? { app.feed.trend(now: app.now) }
    private var sample: Bool { app.source.isMadeUp }

    var body: some View {
        Page(title: app.own ? t("Now", "دلوقتي", "الآن") : app.person?.name ?? "") {
            if app.people.count > 1, !sample {
                Chips(options: app.people.map { ($0.id, $0.own ? t("Me", "أنا") : $0.name) }, chosen: Binding(get: { app.person?.id ?? UUID() }, set: { id in app.people.first { $0.id == id }.map(app.choose) }))
            }
            if sample { Notice(t("Sample data. Not your glucose.", "بيانات تجريبية. دي مش قرايات سكرك.", "بيانات تجريبية. ليست قراءات سكرك."), fill: Look.sampleFill, ink: .white) }
            else if app.own { a23Notice() }
            if app.offline { Notice(t("Can't reach Sukoon. Check the internet.", "مش قادر أوصل لسكون. اتأكد من النت.", "تعذّر الوصول إلى سكون. تحقّق من الإنترنت."), fill: Look.lowCard, ink: Look.red) }
            hero.padding(.vertical, 12)
            if let level, level.isLow { app.own ? AnyView(LowCard(level: level)) : AnyView(theirLow(level)) }
            else if fresh, app.alarmState.activeSince[.goingLow] != nil {
                Notice(app.own ? t("You're heading low. Have fast carbs close by.", "السكر نازل. خلّي سكريات سريعة جنبك.", "سكرك يتجه نحو الهبوط. أبقِ سكريات سريعة بقربك.") : t("Heading low.", "نازل ناحية الهبوط.", "يتجه نحو الهبوط."), fill: Look.notice, ink: Look.noticeInk)
            }
            others
            Card(title: sample ? t("Last 3 hours, sample", "آخر ٣ ساعات، تجريبي") : t("Last 3 hours", "آخر ٣ ساعات")) {
                GlucoseChart(readings: app.feed.readings, from: app.now.addingTimeInterval(-3 * 3600), to: app.now, pricks: sample ? [] : app.pricks).frame(height: 120)
            }
            if app.own { mine } else {
                Text(t("Sounds only while Sukoon is open here. Keep their emergency contacts set for when it isn't.", "بيرن بس وسكون مفتوح هنا. خلّي جهات الطوارئ عندهم متظبطة للباقي.", "يرنّ فقط وسكون مفتوح هنا. أبقِ جهات الطوارئ مضبوطة لديهم لما عدا ذلك.")).font(.footnote).foregroundStyle(Look.sub)
            }
        }
        .refreshable { await app.reload() }
        .onChange(of: app.person?.id) { answered = nil }
        .onChange(of: level?.isLow) { answered = nil }
    }

    private var hero: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Text(verbatim: fresh ? "\(last!.mgDl)" : "–").font(Look.number(120)).kerning(-3).lineLimit(1).minimumScaleFactor(0.6)
                TrendArrow(trend: trend, size: 34)
            }
            .environment(\.layoutDirection, .leftToRight)
            if let last, let level {
                Text(last.trend == Reading.fingerPrick ? t("Finger-prick", "قياس صباع", "وخز الإصبع") : level.words(trend)).font(.body.weight(.semibold)).foregroundStyle(level.color)
                Text("\(sample ? t("sample", "تجريبي") : "mg/dL") · \(ago(last.at, app.now))").font(.subheadline).foregroundStyle(Look.sub)
            } else if let last {
                Text(t("No readings", "مفيش قرايات", "لا توجد قراءات")).font(.body.weight(.semibold)).foregroundStyle(Look.sub)
                Text(t("The last was \(last.mgDl), \(ago(last.at, app.now)).", "آخر قراية \(last.mgDl)، \(ago(last.at, app.now)).", "آخر قراءة \(last.mgDl)، \(ago(last.at, app.now)).")).font(.subheadline).foregroundStyle(Look.sub)
            } else {
                Text(app.loaded || sample ? t("No readings in the last day", "مفيش قرايات في آخر يوم", "لا توجد قراءات في آخر يوم") : t("Loading…", "بيحمّل…", "جارٍ التحميل…")).font(.body.weight(.semibold)).foregroundStyle(Look.sub)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var mine: some View {
        if sample {
            Rows(note: t("Your own logbook stays out of sample data, and sample data stays out of your logbook.", "سجلّك بعيد عن البيانات التجريبية، وهي بعيدة عن سجلّك.", "سجلك منفصل عن البيانات التجريبية، وهي منفصلة عن سجلك.")) {
                Row(t("Insulin still working", "أنسولين لسه شغّال", "أنسولين ما زال يعمل"), t("Hidden", "مخفي"))
                Row(t("Carbs today", "كارب النهارده", "كربوهيدرات اليوم"), t("Hidden", "مخفي"))
            }
        } else {
            let today = app.entries.filter { Calendar.current.isDate($0.at, inSameDayAs: app.now) && $0.at <= app.now }
            let insulin = app.entries.contains { $0.kind == .insulin && app.now.timeIntervalSince($0.at) < 86_400 }
            let carbs = today.filter { $0.kind == .carb }.reduce(0) { $0 + ($1.value ?? 0) }
            // Never "0 u" or "0 g": this iPhone doesn't know what was logged on the A23.
            Rows(note: t("Only what you logged on this iPhone. What you log on the A23 isn't counted here.", "ده اللي سجّلته على الأيفون ده بس. اللي بتسجّله على الـ A23 مش محسوب هنا.", "ما سجّلته على هذا الآيفون فقط. ما تسجّله على الـ A23 غير محسوب هنا.")) {
                Row(t("Insulin still working", "أنسولين لسه شغّال", "أنسولين ما زال يعمل"), insulin ? t("\(amount(app.insulinWorking)) u", "\(amount(app.insulinWorking)) وحدة") : t("None logged here", "مفيش متسجّل هنا", "لا شيء مسجّل هنا"))
                Row(t("Carbs today", "كارب النهارده", "كربوهيدرات اليوم"), carbs > 0 ? t("\(amount(carbs)) g", "\(amount(carbs)) جم", "\(amount(carbs)) غ") : t("None logged here", "مفيش متسجّل هنا", "لا شيء مسجّل هنا"))
            }
        }
    }

    // MARK: someone you follow

    private func theirLow(_ level: Level) -> some View {
        Card(fill: Look.lowCard) {
            Text(level == .veryLow ? t("Call them now", "اتصل دلوقتي", "اتصل الآن") : t("They're low", "السكر عندهم واطي", "سكرهم منخفض")).font(.title3.weight(.semibold)).padding(.bottom, 12)
            if answered == true { Text(t("Sent to \(app.person?.name ?? "")", "اتبعت لـ\(app.person?.name ?? "")", "أُرسل إلى \(app.person?.name ?? "")")) }
            else {
                Button(t("I'm on it", "هتصرّف", "سأتولى الأمر")) { let id = app.person?.id; Task { let sent = await app.answerOnIt(urgent: level == .veryLow); if app.person?.id == id { answered = sent } } }.buttonStyle(BigButton(fill: Look.redFill))
                if answered == false { Text(t("Couldn't send it. Check your internet, or call.", "مبعتش. شوف النت عندك، أو اتصل.", "تعذّر الإرسال. تحقّق من الإنترنت لديك، أو اتصل.")).font(.subheadline).foregroundStyle(Look.red).padding(.top, 8) }
            }
        }
    }

    @ViewBuilder private var others: some View {
        let said = Dictionary(app.onIt.filter { $0.follower != app.me }.map { ($0.follower, $0) }, uniquingKeysWith: { a, _ in a }).values.sorted { $0.at > $1.at }
        if let newest = said.first, let at = CloudFeed.date(newest.at) {
            let names = said.map { $0.name ?? "…" }.joined(separator: t(", ", "، "))
            Notice(t("\(names) \(said.count > 1 ? "are" : "is") on it · \(ago(at, app.now))", "\(names): «هتصرّف» · \(ago(at, app.now))", "\(names): «سأتولى الأمر» · \(ago(at, app.now))"))
        }
    }
}

struct LowCard: View {
    @EnvironmentObject private var app: AppModel
    let level: Level

    var body: some View {
        // Sample data gets the card's look, without buttons that quiet a real alarm.
        let again = app.treatedAt.map { $0.addingTimeInterval(15 * 60) }
        Card(fill: Look.lowCard) {
            if let again, again > app.now {
                Text(t("Check again at \(time(again))", "افحص تاني الساعة \(time(again))", "افحص مجددًا الساعة \(time(again))")).font(.title3.weight(.semibold))
                Text(t("You treated it at \(time(app.treatedAt!)). If you're still low then, have 15 g more.", "اتصرّفت الساعة \(time(app.treatedAt!)). لو لسه واطي وقتها، خد ١٥ جرام كمان.", "عالجتَ الهبوط الساعة \(time(app.treatedAt!)). إذا كنت ما زلت منخفضًا حينها، فتناول ١٥ غرامًا أخرى.")).font(.subheadline).padding(.top, 4)
            } else {
                Text(t("Have 15 g of fast carbs now", "كُل ١٥ جرام سكريات سريعة", "تناول ١٥ غرامًا من السكريات السريعة الآن")).font(.title3.weight(.semibold))
                Text(t("Juice, glucose tablets or sugar. Then check again in 15 minutes.", "كام تمرة، أو نص كوباية عصير. هنطمن عليك تاني بعد ١٥ دقيقة.", "عصير أو أقراص غلوكوز أو سكر. ثم افحص مجددًا بعد ١٥ دقيقة.")).font(.subheadline).padding(.top, 4).padding(.bottom, 14)
                if !app.source.isMadeUp {
                    Button(t("I've treated it", "تصرّفت خلاص", "عالجتُ الهبوط"), action: app.treated).buttonStyle(BigButton(fill: Look.redFill))
                    Button(level == .veryLow ? t("Snooze 5 min", "فكّرني بعد ٥ دقايق", "ذكّرني بعد ٥ دقائق") : t("Snooze 15 min", "فكّرني بعد ١٥ دقيقة", "ذكّرني بعد ١٥ دقيقة"), action: app.snooze).buttonStyle(BigButton(fill: Look.card, ink: Look.ink, height: 46)).padding(.top, 8)
                }
            }
        }
    }
}

/// Over everything while the app is open and you're under 55.
struct UrgentView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        VStack {
            Spacer()
            Text(t("Urgent low", "السكر واطي جدًا", "هبوط خطير")).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader).padding(.bottom, 24)
            if let last = app.feed.readings.last {
                HStack(spacing: 10) {
                    Text(verbatim: "\(last.mgDl)").font(Look.number(168)).kerning(-4).lineLimit(1).minimumScaleFactor(0.6)
                    TrendArrow(trend: app.feed.trend(now: app.now), size: 42)
                }
                .environment(\.layoutDirection, .leftToRight)
                Text("mg/dL · \(ago(last.at, app.now))")
            }
            Text(t("Have 15 g of fast carbs now, then check again in 15 minutes.", "خد ١٥ جرام سكريات سريعة دلوقتي، وافحص تاني بعد ١٥ دقيقة.", "تناول ١٥ غرامًا من السكريات السريعة الآن، ثم افحص مجددًا بعد ١٥ دقيقة.")).font(.title2.weight(.semibold)).padding(.top, 28)
            Spacer()
            Button(t("I'm treating it", "بتصرّف دلوقتي", "أعالجه الآن"), action: app.treated).buttonStyle(BigButton(fill: .white, ink: Look.redFill, height: 62))
            Button(action: app.snooze) {
                Text(t("Snooze 5 min", "فكّرني بعد ٥ دقايق", "ذكّرني بعد ٥ دقائق")).font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 54).overlay(Capsule().stroke(.white, lineWidth: 2)).contentShape(.capsule)
            }
            .buttonStyle(.plain).padding(.top, 6)
            Text(t("Comes back in 5 minutes if you're still under 55 and Sukoon is open.", "هيرجع بعد ٥ دقايق لو لسه تحت ٥٥ وسكون مفتوح.", "سيعود بعد ٥ دقائق إذا كنت ما زلت تحت ٥٥ وكان سكون مفتوحًا.")).font(.subheadline).padding(.top, 6)
        }
        .multilineTextAlignment(.center).foregroundStyle(.white).padding(.horizontal, 28).padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.redFill)
    }
}
