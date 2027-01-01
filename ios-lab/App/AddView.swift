import SukoonCore
import SwiftUI

extension LogEntry.Kind {
    var label: String {
        switch self {
        case .carb: S("logbook_type_carb")
        case .insulin: S("logbook_type_insulin")
        case .basal: S("logbook_type_basal")
        case .fingerstick: S("logbook_type_fingerstick")
        case .activity: S("logbook_type_activity")
        case .note: S("logbook_type_note")
        case .ketone: S("logbook_type_ketone")
        case .weight: S("logbook_type_weight")
        }
    }
    var icon: String {
        switch self {
        case .carb: "ic_food"
        case .insulin: "ic_insulin"
        case .basal: "ic_moon"
        case .fingerstick, .ketone: "ic_drop"
        case .activity: "ic_walk"
        case .note: "ic_note"
        case .weight: "ic_scale"
        }
    }
    var tint: Color {
        switch self {
        case .carb: Look.green
        case .insulin, .basal: Look.violet
        case .fingerstick: Look.berry
        case .activity: Look.leaf
        case .ketone: Look.amber
        case .note, .weight: Look.sub
        }
    }
    var unit: String {
        switch self {
        case .carb: S("logbook_unit_grams").trimmingCharacters(in: .whitespaces)
        case .insulin, .basal: S("logbook_unit_units").trimmingCharacters(in: .whitespaces)
        case .fingerstick: S("home_unit_mgdl")
        case .activity: S("logbook_unit_minutes").trimmingCharacters(in: .whitespaces)
        case .ketone: "mmol/L"
        case .weight: t("kg", "كجم", "كغ")
        case .note: ""
        }
    }
}

extension LogEntry {
    /// "64 g", "6.5 u".
    var valueText: String { value.map { "\(amount($0)) \(kind.unit)" } ?? "" }
}

/// Add, step one: what's going on now, something to log again, and a tile per kind of entry.
struct AddSheet: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        Sheet(title: S("logbook_sheet_title_new")) {
            ContextPills(insulin: true)
            if app.source.isMadeUp { SampleLogbook() }
            if !usual.isEmpty {
                Eyebrow(S("entry_usual"))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(usual, id: \.name) { meal in usualChip(meal) } }
                }
            }
            if !repeats.isEmpty {
                Eyebrow(S("entry_again"))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(repeats) { entry in again(entry, "\(entry.kind.label) \(entry.valueText)") } }
                }
            }
            Eyebrow(S("entry_new"))
            if !GeminiKey.value.isEmpty {
                Rows {
                    Button { app.sheet = .say } label: { IconRow(icon: "ic_mic", title: S("voice_title"), sub: S("voice_hint")) { Icon("ic_chevron", 16).foregroundStyle(Look.sub).scaleEffect(x: arabic ? -1 : 1) } }.buttonStyle(.plain)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(spacing: 10), count: 3), spacing: 10) {
                ForEach([LogEntry.Kind.carb, .insulin, .fingerstick, .basal, .activity, .note, .ketone, .weight], id: \.self, content: tile)
            }
        }
        .presentationDetents([.large])
    }

    private var usual: [UsualMeal] { usualMeals(app.mine.reversed(), now: app.now) }
    private var repeats: [LogEntry] { recentRepeats(app.mine.reversed()) }

    /// Opens filled in; one more tap saves it.
    private func again(_ entry: LogEntry, _ label: String) -> some View {
        Button { app.sheet = .again(entry) } label: {
            HStack(spacing: 7) { Icon(entry.kind.icon, 16).foregroundStyle(entry.kind.tint); Text(label).font(.subheadline.weight(.semibold)).lineLimit(1) }
                .padding(.horizontal, 14).frame(minHeight: 44).background(Look.card, in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }

    /// "Koshari · 85 g" and, under it, what happened last time.
    private func usualChip(_ meal: UsualMeal) -> some View {
        var entry = meal.last
        entry.value = meal.carbs
        let after = History.nearest(app.feed.readings, to: meal.last.at.addingTimeInterval(2 * 3600), within: 15 * 60)
        let last = [meal.lastDose.map { "\(amount($0)) \(LogEntry.Kind.insulin.unit)" }, after.map { S("entry_usual_after", "\($0.mgDl)") }].compactMap { $0 }
        return Button { app.sheet = .again(entry) } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(meal.name) · \(entry.valueText)").font(.subheadline.weight(.semibold))
                if !last.isEmpty { Text(S("entry_usual_last", last.joined(separator: ", "))).font(.caption).foregroundStyle(Look.sub) }
            }
            .lineLimit(1).padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 48).background(Look.card, in: .rect(cornerRadius: 18)).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func tile(_ kind: LogEntry.Kind) -> some View {
        let main = kind == .carb
        return Button { app.sheet = .add(kind) } label: {
            VStack(spacing: 10) {
                Icon(kind.icon, 28).foregroundStyle(main ? .white : kind.tint)
                Text(kind.label).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 6).padding(.vertical, 14).frame(maxWidth: .infinity, minHeight: 100).background(main ? Look.greenFill : Look.card, in: .rect(cornerRadius: 20)).foregroundStyle(main ? .white : Look.ink).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

struct SampleLogbook: View {
    var body: some View { Notice(t("Sample data. This goes in the sample logbook.", "بيانات تجريبية. ده هيتسجّل في السجل التجريبي.", "بيانات تجريبية. سيُسجَّل هذا في السجل التجريبي."), fill: Look.sampleFill, ink: .white) }
}

/// The glucose now and, before a dose, the insulin still working.
struct ContextPills: View {
    @EnvironmentObject private var app: AppModel
    var insulin = false
    var body: some View {
        let reading = app.own && !app.source.isMadeUp && app.feed.isFresh(now: app.now) ? app.feed.readings.last : nil
        let working = insulin && !app.source.isMadeUp ? app.insulinWorking : 0
        if reading != nil || working >= 0.05 {
            Flow {
                if let reading {
                    HStack(spacing: 5) { Text("\(reading.mgDl)").bold(); TrendArrow(trend: app.feed.trend(now: app.now), size: 14); Text(S("entry_now_suffix")) }
                        .font(.footnote.weight(.semibold)).foregroundStyle(Level(reading.mgDl).color).padding(.horizontal, 12).frame(minHeight: 28).background(Look.card, in: .capsule).accessibilityElement(children: .combine)
                }
                if working >= 0.05 { Tag(S("entry_iob_pill", String(format: "%.1f", working)), fill: Look.notice, ink: Look.noticeInk) }
            }
        }
    }
}

/// One amount box: decimals or whole numbers, how many digits, and its one-tap amounts.
enum AmountField: Hashable {
    case main(LogEntry.Kind), rapid, fiber, protein, fat, kcal

    var decimals: Bool { switch self { case .rapid, .main(.insulin), .main(.basal), .main(.ketone), .main(.weight): true; default: false } }
    var digits: Int { switch self { case .rapid, .main(.insulin): 2; case .main(.ketone): 1; case .kcal: 4; default: 3 } }
    var quick: [Int] {
        switch self {
        case .main(.carb): [15, 30, 45, 60, 75]
        case .rapid, .main(.insulin): [1, 2, 3, 4, 6]
        case .main(.basal): [10, 14, 18, 22]
        case .main(.activity): [15, 30, 45, 60]
        default: []
        }
    }
    var isDose: Bool { self == .rapid || self == .main(.insulin) || self == .main(.basal) }
}

/// Add or edit, step two: the amount on a big pad. A meal takes its rapid insulin on the same screen.
/// A dose is typed, or taken over from the beta's dose line with its own tap. Nothing fills one in by itself.
struct EntryView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss

    private let kind: LogEntry.Kind
    private let old: LogEntry?
    private let meal: LogEntry?
    @State private var values: [AmountField: String] = [:]
    @State private var active: AmountField?
    @State private var note = ""
    @State private var site: String?
    @State private var siteOpen = false
    @State private var treatment = false
    @State private var before = 0
    @State private var at = Date()
    @State private var ago: Int? = 0
    @State private var more = false
    @State private var sure = false
    @State private var failed = false
    @State private var lowPrick = false
    @State private var askDelete = false
    @State private var tookInsulin: LogEntry?
    /// The suggested dose that was taken over, as typed.
    @State private var used: String?
    @State private var plate: [PlateItem] = []
    /// The food picker: false opens on search, true on the barcode.
    @State private var picking: Bool?
    @State private var plateNote = ""
    /// An estimate waits here, apart from the meal, until you say its carbs will do.
    @State private var guess: [EstimatedFood] = []
    @State private var doubt: String?
    @State private var said: [VoiceEntry] = []
    @State private var asking: EstimateWay?
    @State private var photo: UIImage?
    @State private var asked = EstimateWay.words
    @FocusState private var typing: Bool
    /// Insulin you already took, being added: nothing is suggested for it.
    private var taken = false
    private var unchecked: Double?

    /// A rapid dose that was missing from the logbook.
    init(takenAt: Date) {
        self.init(.insulin)
        taken = true
        _at = State(initialValue: takenAt)
        _ago = State(initialValue: nil)
    }

    /// A new entry of one kind.
    init(_ kind: LogEntry.Kind) {
        self.kind = kind; old = nil; meal = nil
        // A meal starts from its foods: no pad until you want one.
        _active = State(initialValue: kind == .note || kind == .carb ? nil : .main(kind))
    }

    /// A meal from what you said, its foods still to be checked.
    init(estimate: Estimate) {
        self.init(.carb)
        _guess = State(initialValue: estimate.foods)
        _doubt = State(initialValue: estimate.doubt)
        _said = State(initialValue: estimate.said)
    }

    /// The same again, filled in, at the time now.
    /// `heard`: its carbs are AI's own estimate of what you said.
    init(again entry: LogEntry, heard: Bool = false) {
        unchecked = heard ? entry.value : nil
        kind = entry.kind; old = nil; meal = nil
        _values = State(initialValue: Self.values(entry))
        _note = State(initialValue: entry.note ?? "")
        _treatment = State(initialValue: entry.treatment)
        // A repeated dose already has its amount: straight to where it goes.
        let dose = entry.kind == .insulin || entry.kind == .basal
        _active = State(initialValue: dose ? nil : .main(entry.kind))
        _siteOpen = State(initialValue: dose)
    }

    /// Rapid insulin for a meal that's already in the logbook.
    init(insulinFor meal: LogEntry) {
        kind = .insulin; old = nil; self.meal = meal
        _active = State(initialValue: .main(.insulin))
    }
    /// A top-up you asked for, filled in to check.
    init(insulinFor meal: LogEntry, units: Double) {
        self.init(insulinFor: meal)
        taken = true
        _values = State(initialValue: [.main(.insulin): amount(units)])
        _used = State(initialValue: amount(units))
    }

    init(changing entry: LogEntry) {
        kind = entry.kind; old = entry; meal = nil
        _values = State(initialValue: Self.values(entry))
        _note = State(initialValue: entry.note ?? "")
        _site = State(initialValue: entry.site)
        _treatment = State(initialValue: entry.treatment)
        _at = State(initialValue: entry.at)
        _ago = State(initialValue: nil)
        _more = State(initialValue: entry.fiber != nil || entry.protein != nil || entry.fat != nil || entry.kcal != nil || entry.note != nil)
        _active = State(initialValue: entry.kind == .note ? nil : .main(entry.kind))
    }

    private static func values(_ entry: LogEntry) -> [AmountField: String] {
        let all: [(AmountField, Double?)] = [(.main(entry.kind), entry.value), (.fiber, entry.fiber), (.protein, entry.protein), (.fat, entry.fat), (.kcal, entry.kcal)]
        // Plain digits, whatever the app's language: this is what the pad edits.
        return Dictionary(uniqueKeysWithValues: all.compactMap { field, x in x.map { (field, $0 == $0.rounded() ? "\(Int($0))" : "\(($0 * 100).rounded() / 100)") } })
    }

    var body: some View {
        VStack(spacing: 0) {
            top
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if app.source.isMadeUp { SampleLogbook() }
                    if old == nil { ContextPills(insulin: kind == .insulin || kind == .carb) }
                    if kind == .carb {
                        Switch(S("entry_treating_low"), sub: S("entry_treating_low_body"), on: $treatment)
                            .background(treatment ? Look.lowCard : Look.card, in: .rect(cornerRadius: 20))
                    }
                    if kind == .basal, old == nil { alreadyTaken }
                    if let meal { mealCard(meal) }
                    if !guess.isEmpty {
                        EstimateCard(foods: $guess, doubt: doubt) { picking = false }
                    } else if starting {
                        if !GeminiKey.value.isEmpty { estimateWays }
                        MealStart(onSearch: { picking = false }, onScan: { picking = true }, onUsual: add)
                        Button(S("food_just_carbs")) { active = .main(.carb) }.buttonStyle(BigButton(fill: Look.card, ink: Look.ink))
                    } else { boxes }
                    if !plate.isEmpty, guess.isEmpty { PlateCard(plate: plate, onRemove: { item in plate.removeAll { $0 == item }; count() }, onAdd: { picking = false }) }
                    SaidRows(said: said, inMeal: kind == .carb)
                    if kind == .activity { ActivityPanel(note: $note) }
                    if kind == .carb, old == nil, value(.rapid) != nil || active == .rapid { whenTaken }
                    if let active, !active.quick.isEmpty { quick(active) }
                    if suggesting {
                        DoseLine(carbs: kind == .carb ? value(.main(.carb)) : meal?.value, meal: kind == .carb ? entries.first : meal, why: noDose) { units in
                            values[kind == .carb ? .rapid : .main(.insulin)] = amount(units)
                            before = 0; active = nil; siteOpen = true
                            used = amount(units)
                        }
                    }
                    if changedSince {
                        Notice(t("Something changed since this dose was suggested. If you haven't taken it yet, clear it and check again. If you have, save what you took.",
                                 "في حاجة اتغيّرت من ساعة ما الجرعة دي اتقترحت. لو لسه ماخدتهاش، امسحها وراجع تاني. لو خدتها، سجّل اللي خدته.",
                                 "تغيّر شيء منذ اقتراح هذه الجرعة. إن لم تأخذها بعد فامسحها وتحقق مجددًا، وإن أخذتها فاحفظ ما أخذت."), fill: Look.notice, ink: Look.noticeInk)
                    }
                    if dosing { WherePanel(kind: .injection, site: $site, open: $siteOpen, suggested: suggestedSite, lastUsed: lastUsed) }
                    if kind == .fingerstick { WherePanel(kind: .finger, site: $site, open: $siteOpen, suggested: suggestedSite, lastUsed: lastUsed) }
                    if kind == .carb, guess.isEmpty { details }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 10) {
                if let active, !typing { pad(active).transition(Motion.reduced ? .opacity : .move(edge: .bottom).combined(with: .opacity)) }
                if !guess.isEmpty { accept } else { HStack(spacing: 8) {
                    if old != nil { Button(S("logbook_delete")) { askDelete = true }.font(.body.weight(.semibold)).foregroundStyle(Look.red).padding(.horizontal, 12).frame(minHeight: 54) }
                    Button(saveLabel) { bigDose ? (sure = true) : save() }.buttonStyle(BigButton()).disabled(!valid)
                } }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .animation(Motion.option, value: [active, plate.count, guess.count, treatment, siteOpen, starting] as [AnyHashable])
        .foregroundStyle(Look.ink).background(Look.paper).tint(Look.green).presentationDetents([.large])
        .sheet(isPresented: Binding(get: { picking != nil }, set: { if !$0 { picking = nil } })) {
            FoodPicker(scanFirst: picking == true, onAdd: { add($0); picking = nil }, onDismiss: { picking = nil }).environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
        }
        .sheet(item: $asking) { way in
            EstimateInput(way: way) { found, shot in
                photo = shot
                guess = found.foods; doubt = found.doubt; said = found.said; asked = way; asking = nil
            }
            .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
        }
        .onAppear { if old == nil, kind == .carb, app.own, !app.source.isMadeUp, app.feed.isFresh(now: app.now), let now = app.feed.readings.last?.mgDl, now < 70 { treatment = true } }
        .onChange(of: siteOpen) { if siteOpen, mainDose != nil || kind == .fingerstick && valid { active = nil } }
        .alert(t("Is \(amount(biggest)) u right?", "\(amount(biggest)) وحدة صح؟", "هل \(amount(biggest)) وحدة صحيحة؟"), isPresented: $sure) {
            Button(t("Yes, save it", "أيوه، احفظ", "نعم، احفظ"), action: save)
            Button(t("Change it", "عدّلها"), role: .cancel) {}
        }
        .alert(t("It wasn't saved", "متحفظش", "لم يُحفظ"), isPresented: $failed) { Button(t("OK", "تمام", "حسنًا")) {} } message: { Text(t("Nothing in the logbook changed. Try again.", "مفيش حاجة اتغيرت في السجل. جرّب تاني.", "لم يتغير شيء في السجل. حاول مجددًا.")) }
        .alert(t("Saved. You're under 70.", "اتحفظ. إنت تحت ٧٠.", "حُفظ. سكرك تحت ٧٠."), isPresented: $lowPrick) { Button(t("OK", "تمام", "حسنًا")) { dismiss() } } message: {
            Text(t("Have 15 g of fast carbs now, then check again in 15 minutes.", "خد ١٥ جرام سكريات سريعة دلوقتي، وافحص تاني بعد ١٥ دقيقة.", "تناول ١٥ غرامًا من السكريات السريعة الآن، ثم افحص مجددًا بعد ١٥ دقيقة."))
        }
        .confirmationDialog(t("Delete this from the logbook?", "تمسح ده من السجل؟", "حذف هذا من السجل؟"), isPresented: $askDelete, titleVisibility: .visible) {
            Button(S("logbook_delete"), role: .destructive) { if let old { if app.hadInsulin(old) != nil { tookInsulin = old } else if app.delete(old) { dismiss() } else { failed = true } } }
        }
        .tookInsulin($tookInsulin) { ok in if !ok { failed = true } else if app.sheet.map({ if case .mealChanged = $0 { false } else { true } }) ?? true { dismiss() } }
    }

    // MARK: the plate

    private var starting: Bool { kind == .carb && old == nil && plate.isEmpty && active == nil && guess.isEmpty && (values[.main(.carb)] ?? "").isEmpty }

    /// Android's Photo and Say it, side by side.
    private var estimateWays: some View {
        HStack(spacing: 10) {
            way(.camera, "ic_camera", S("entry_photo"))
            way(.words, "ic_mic", S("voice_title"))
        }
    }
    private func way(_ way: EstimateWay, _ icon: String, _ name: String) -> some View {
        Button { asking = way } label: {
            HStack(spacing: 8) { Icon(icon, 22).foregroundStyle(Look.green); Text(name).font(.body.weight(.semibold)) }
                .frame(maxWidth: .infinity, minHeight: 60).background(Look.card, in: .rect(cornerRadius: 20)).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// Only this turns an estimate into the meal's carbs, and only then is there a box for insulin.
    private var accept: some View {
        let total = guess.reduce(0) { $0 + $1.carbs }.rounded(), about = guess.contains(where: \.guessed)
        return VStack(spacing: 6) {
            HStack(spacing: 8) {
                Button(asked == .words ? S("voice_again") : t("Retake", "صوّر تاني", "إعادة التصوير")) { asking = asked }.font(.body.weight(.semibold)).padding(.horizontal, 12).frame(minHeight: 54)
                Button(about ? t("Use about \(grouped(total)) g", "استخدم حوالي \(grouped(total)) جم", "استخدم نحو \(grouped(total)) غ") : t("Use \(grouped(total)) g", "استخدم \(grouped(total)) جم", "استخدم \(grouped(total)) غ")) {
                    plate += guess.map(\.item)
                    guess = []
                    count()
                }
                .buttonStyle(BigButton())
            }
            Text(t("Nothing is saved yet.", "لسه مفيش حاجة اتحفظت.", "لم يُحفظ شيء بعد.")).font(.footnote).foregroundStyle(Look.sub)
        }
    }

    private func add(_ item: PlateItem) {
        if !guess.isEmpty { guess.append(EstimatedFood(item: item, guessed: false)); return } // a food you looked up joins the estimate as it is
        plate.append(item)
        count()
    }

    /// The plate's sums into the boxes, and its foods as the meal's name unless you named it. Carbs only: insulin is always typed.
    private func count() {
        let sums = plateSums(plate)
        func put(_ field: AmountField, _ x: Double) { values[field] = x > 0 ? "\(Int(x.rounded()))" : "" }
        put(.main(.carb), sums[Food.CARBS])
        put(.fiber, sums[1]); put(.protein, sums[3]); put(.fat, sums[4]); put(.kcal, sums[Food.KCAL])
        let names = plate.map(\.food.name).joined(separator: arabic ? "، " : ", ")
        if note.isEmpty || note == plateNote { note = names }
        plateNote = names
    }

    // MARK: parts

    private var top: some View {
        HStack(spacing: 10) {
            RoundButton(icon: "ic_close", label: S("entry_close")) { dismiss() }
            Text(meal.map { S("entry_insulin_for", $0.note ?? S("logbook_type_carb")) } ?? kind.label).font(Look.serif(26, .title2)).lineLimit(2).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Menu {
                ForEach([0, 15, 30, 60], id: \.self) { m in Button(m == 0 ? S("logbook_when_now") : SP("logbook_when_ago", m)) { ago = m } }
                Button(S("logbook_when_pick")) { at = when; ago = nil }
            } label: {
                HStack(spacing: 6) { Icon("ic_clock", 16); Text(ago.map { $0 == 0 ? S("logbook_when_now") : SP("logbook_when_ago", $0) } ?? time(at)).font(.subheadline.weight(.semibold)).lineLimit(1) }
                    .padding(.horizontal, 14).frame(minHeight: 44).background(Look.card, in: .capsule)
            }
            .foregroundStyle(Look.ink)
        }
        .padding(.horizontal, 16).padding(.top, 18)
    }

    @ViewBuilder private var boxes: some View {
        if ago == nil {
            // From a week back (or the entry's own day) up to now.
            DatePicker(S("logbook_when_pick"), selection: $at, in: min(old?.at ?? .distantFuture, Date().addingTimeInterval(-7 * 86_400))...max(old?.at ?? .distantPast, Date()))
                .padding(.horizontal, 16).padding(.vertical, 6).background(Look.card, in: .rect(cornerRadius: 20))
        }
        if kind == .note { words(S("logbook_note_hint"), lines: 4...10) }
        else {
            HStack(spacing: 10) {
                box(.main(kind), kind == .carb ? S("entry_carbs") : kind == .fingerstick ? S("entry_meter") : kind == .activity ? S("entry_minutes") : kind.label, kind.unit)
                if kind == .carb, old == nil { box(.rapid, S("logbook_type_insulin"), LogEntry.Kind.insulin.unit) }
            }
        }
        if kind == .fingerstick, old == nil, !app.source.isMadeUp, app.own, app.feed.isFresh(now: app.now), let now = app.feed.readings.last, now.trend != Reading.fingerPrick {
            SmallNote(S("entry_sensor_now", "\(now.mgDl)"))
        }
    }

    private func box(_ field: AmountField, _ title: String, _ unit: String, small: Bool = false) -> some View {
        let text = values[field] ?? ""
        return Button { typing = false; active = field } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(Look.sub).lineLimit(1).minimumScaleFactor(0.7)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(text.isEmpty ? "0" : text).font(small ? Look.figure(24) : Look.number(46)).lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(text.isEmpty ? Look.sub.opacity(0.5) : Look.ink)
                    Text(unit).font(small ? .caption : .body).foregroundStyle(Look.sub).lineLimit(1)
                }
            }
            .padding(small ? 10 : 14).frame(maxWidth: .infinity, alignment: .leading).background(Look.card, in: .rect(cornerRadius: small ? 16 : 22))
            .overlay(RoundedRectangle(cornerRadius: small ? 16 : 22).stroke(active == field ? Look.plusFill : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(active == field ? .isSelected : [])
    }

    private func words(_ hint: String, lines: ClosedRange<Int>) -> some View {
        TextField(hint, text: $note, axis: .vertical).lineLimit(lines).focused($typing).padding(16).background(Look.card, in: .rect(cornerRadius: 20))
    }

    /// Under 8 hours since the last long-acting: the double-dose guard.
    @ViewBuilder private var alreadyTaken: some View {
        if let last = app.mine.last(where: { $0.kind == .basal }), app.now.timeIntervalSince(last.at) < 8 * 3600, let units = last.value {
            VStack(alignment: .leading, spacing: 4) {
                Text(S("basal_already_title", amount(units), time(last.at))).font(.subheadline.weight(.semibold)).foregroundStyle(Look.noticeInk)
                Text(S("basal_already_body")).font(.footnote)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Look.notice, in: .rect(cornerRadius: 18))
        }
    }

    private func mealCard(_ meal: LogEntry) -> some View {
        Card {
            Text(meal.note ?? S("logbook_type_carb")).font(.body.weight(.semibold))
            Text("\(meal.valueText) · \(time(meal.at))").font(.subheadline).foregroundStyle(Look.sub)
            if InsightEngine.richMeal(fat: meal.fat, protein: meal.protein) { Text(S("entry_slow_meal")).font(.footnote).foregroundStyle(Look.sub).padding(.top, 6) }
        }
    }

    /// Before the meal, with it, or after it when it was forgotten.
    private var whenTaken: some View {
        Flow {
            ForEach([20, 10, 0, -15, -30, -60], id: \.self) { m in
                Button { before = m } label: { Pill(m > 0 ? S("logbook_prebolus_min", m) : m == 0 ? S("logbook_prebolus_with") : S("entry_dose_after", -m), on: before == m) }.buttonStyle(.plain)
            }
        }
    }

    private func quick(_ field: AmountField) -> some View {
        HStack(spacing: 8) {
            ForEach(field.quick, id: \.self) { n in
                Button {
                    values[field] = "\(n)"
                    // A one-tap dose is a whole dose: on to where it goes.
                    if field.isDose { active = nil; siteOpen = true }
                } label: { Text("\(n)").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44).background(Look.card, in: .capsule).contentShape(.capsule) }
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var details: some View {
        Button { withAnimation(Motion.option) { more.toggle() } } label: {
            HStack { Text(S("entry_more")).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading); Spacer(); Image(systemName: more ? "chevron.up" : "chevron.down").font(.footnote.weight(.semibold)) }
                .foregroundStyle(Look.green).padding(.horizontal, 4).frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        if more {
            words(S("entry_name"), lines: 1...3)
            HStack(spacing: 8) {
                box(.fiber, S("entry_fiber"), LogEntry.Kind.carb.unit, small: true)
                box(.protein, S("entry_protein"), LogEntry.Kind.carb.unit, small: true)
                box(.fat, S("entry_fat"), LogEntry.Kind.carb.unit, small: true)
                box(.kcal, S("entry_energy"), S("entry_unit_kcal"), small: true)
            }
        }
    }

    private func pad(_ field: AmountField) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(spacing: 8), count: 3), spacing: 8) {
            ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "x"], id: \.self) { key in
                Button { press(key, field) } label: {
                    Group { if key == "x" { Icon("ic_backspace", 24) } else { Text(key).font(Look.figure(25)) } }
                        .frame(maxWidth: .infinity, minHeight: 50).background(Look.card, in: .rect(cornerRadius: 16)).contentShape(.rect)
                }
                .disabled(key == "." && !field.decimals).opacity(key == "." && !field.decimals ? 0.35 : 1)
                .accessibilityLabel(key == "x" ? S("logbook_delete") : key)
                .simultaneousGesture(LongPressGesture().onEnded { _ in if key == "x" { values[field] = "" } })
            }
        }
        .buttonStyle(.plain).environment(\.layoutDirection, .leftToRight).dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func press(_ key: String, _ field: AmountField) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        var text = values[field] ?? ""
        if key == "x" { _ = text.popLast() }
        else if key == "." { if !text.contains(".") { text += text.isEmpty ? "0." : "." } }
        else {
            if text == "0" { text = "" }
            let parts = text.split(separator: ".", omittingEmptySubsequences: false)
            if parts.count == 2 ? parts[1].isEmpty : text.count < field.digits { text += key }
        }
        values[field] = text
    }

    // MARK: where it went

    private var mainDose: Double? { kind == .carb ? value(.rapid) : kind == .insulin || kind == .basal ? value(.main(kind)) : nil }
    private var dosing: Bool { kind == .insulin || kind == .basal || kind == .carb && old == nil && value(.rapid) != nil }
    private var siteKind: LogEntry.Kind { kind == .carb ? .insulin : kind }
    private var siteHistory: [LogEntry] { app.mine.filter { $0.id != old?.id } }
    private func lastUsed(_ site: String) -> Date? { siteHistory.last { $0.kind == siteKind && $0.site == site }?.at }
    /// The spot that has rested longest.
    private var suggestedSite: String? { kind == .fingerstick ? FingerSites.next(siteHistory)?.rawValue : InjectionSites.next(siteHistory, type: siteKind)?.rawValue }

    // MARK: the beta's dose line

    private var suggesting: Bool {
        guard app.prefs.dose.enabled, old == nil, !taken, !app.source.isMadeUp else { return false }
        return kind == .insulin || kind == .carb && (!guess.isEmpty || value(.main(.carb)) != nil)
    }
    /// The dose you took over no longer follows from what's here. It stays: you may have injected it already.
    private var changedSince: Bool {
        guard let used, values[kind == .carb ? .rapid : .main(.insulin)] == used else { return false }
        if taken { return app.doseHold != nil }
        return noDose != nil || app.doseAnswer(carbs: kind == .carb ? value(.main(.carb)) : meal?.value, meal: kind == .carb ? entries.first : meal)?.suggestion.map { amount($0.units) } != used
    }
    /// What this entry itself still has to settle before anything is worked out from it.
    private var noDose: String? {
        if !guess.isEmpty { return t("Check the carbs and tap Use first. No dose comes from an estimate you haven't accepted.", "راجع الكارب ودوس استخدم الأول. مفيش جرعة بتتحسب من تقدير إنت لسه ماوافقتش عليه.", "راجع الكربوهيدرات واضغط «استخدم» أولًا. لا تُحسب جرعة من تقدير لم توافق عليه.") }
        if treatment { return t("These carbs treat a low, so no insulin is suggested for them.", "الكارب ده علاج لهبوط، فمفيش أنسولين مقترح ليه.", "هذه الكربوهيدرات لعلاج هبوط، فلا يُقترح لها أنسولين.") }
        if let unchecked, value(.main(.carb)) == unchecked { return t("These carbs are only an estimate. Type them yourself to get a suggestion.", "الكارب ده تقدير بس. اكتبه بنفسك عشان يطلعلك اقتراح.", "هذه الكربوهيدرات تقدير فقط. اكتبها بنفسك ليظهر اقتراح.") }
        if said.contains(where: { $0.type == .insulin }) { return t("You said you took rapid insulin. Log it first, so it isn't taken twice.", "إنت قلت إنك خدت أنسولين سريع. سجّله الأول عشان مايتاخدش مرتين.", "ذكرتَ أنك أخذت أنسولينًا سريعًا. سجّله أولًا حتى لا يؤخذ مرتين.") }
        if kind == .insulin, when.timeIntervalSinceNow < -90 { return t("A dose is only suggested for now. This one is set to an earlier time.", "الجرعة بتتقترح لدلوقتي بس. دي وقتها بدري عن كده.", "تُقترح الجرعة للحظة الحالية فقط. هذه بوقت سابق.") }
        return nil
    }

    // MARK: saving

    private func value(_ field: AmountField) -> Double? { values[field].flatMap(Double.init).flatMap { $0 > 0 ? $0 : nil } }
    private var when: Date { ago.map { Date().addingTimeInterval(Double(-$0 * 60)) } ?? min(at, max(Date(), old?.at ?? .distantPast)) }

    private var entries: [LogEntry] {
        let moment = when
        var entry = old ?? LogEntry(at: moment, kind: kind)
        entry.at = moment
        entry.value = kind == .note ? nil : value(.main(kind))
        let said = note.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.note = said.isEmpty ? nil : said
        if kind != .carb { entry.site = site }
        if let meal { entry.mealId = meal.id }
        guard kind == .carb else { return [entry] }
        entry.treatment = treatment
        entry.fiber = value(.fiber); entry.protein = value(.protein); entry.fat = value(.fat); entry.kcal = value(.kcal)
        guard old == nil, let units = value(.rapid) else { return [entry] }
        return [entry, LogEntry(at: min(moment.addingTimeInterval(Double(-before * 60)), Date()), kind: .insulin, value: units, site: site, mealId: entry.id)]
    }
    private var valid: Bool { entries.allSatisfy(\.isValid) }
    private var biggest: Double { entries.filter { $0.kind == .insulin || $0.kind == .basal }.compactMap(\.value).max() ?? 0 }
    /// 45 typed for 4.5: ask once.
    private var bigDose: Bool { entries.contains { $0.kind == .insulin && ($0.value ?? 0) >= 20 || $0.kind == .basal && ($0.value ?? 0) >= 50 } }

    private var saveLabel: String {
        if kind == .note { return S("entry_save") }
        guard valid else { return S("entry_type_amount") }
        if old != nil { return S("entry_save_changes") }
        let main = value(.main(kind)) ?? 0
        if let meal { return S("entry_add_to_meal", amount(main), meal.note ?? S("logbook_type_carb")) }
        if kind == .carb, let units = value(.rapid) { return S("entry_save_meal_insulin", amount(main), amount(units)) }
        return S("entry_save_amount", "\(amount(main)) \(kind.unit)")
    }

    private func save() {
        let new = entries
        let said = new.map { $0.kind == .note ? $0.kind.label : $0.valueText }.joined(separator: " + ")
        guard old == nil ? app.logged(new, said) : app.log(new) else { failed = true; return }
        if let photo, let eaten = new.first(where: { $0.kind == .carb }) { MealPhotos.save(photo, eaten.id) }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        // The carbs of a meal that had its insulin changed: does it still fit?
        if let old, kind == .carb, !treatment, let meal = new.first, let planned = old.value, planned != meal.value, app.mealGap(meal, planned: planned) != nil {
            app.sheet = .mealChanged(meal, planned: planned)
            return
        }
        if !app.source.isMadeUp, let prick = new.first(where: { $0.kind == .fingerstick }), (prick.value ?? 100) < 70, prick.at.timeIntervalSinceNow > -15 * 60 { lowPrick = true } else { dismiss() }
    }
}

/// An activity: what and how hard, kept in its note as "Walk · Easy", and a word before starting.
struct ActivityPanel: View {
    @EnvironmentObject private var app: AppModel
    @Binding var note: String

    private let kinds = [S("workout_strength"), S("workout_walk"), S("workout_run"), S("workout_bike"), S("workout_swim"), S("workout_hiit"), S("workout_football"), S("workout_yoga"), S("workout_hike"), S("workout_other")]
    private let efforts = [S("effort_easy"), S("effort_moderate"), S("effort_hard")]
    private var parts: [String] { note.components(separatedBy: " · ") }
    private var kind: String? { parts.first { kinds.contains($0) } }
    private var effort: String? { parts.first { efforts.contains($0) } }
    private func set(_ kind: String?, _ effort: String?) { note = [kind, effort].compactMap { $0 }.joined(separator: " · ") }

    var body: some View {
        Card(title: S("activity_what")) { choices(kinds, kind) { set($0, effort) } }
        Card(title: S("activity_effort")) { choices(efforts, effort) { set(kind ?? kinds.last, $0) } }
        if let advice { Notice(advice, fill: Look.notice, ink: Look.noticeInk) }
    }

    private func choices(_ all: [String], _ on: String?, _ pick: @escaping (String) -> Void) -> some View {
        Flow { ForEach(all, id: \.self) { one in Button { pick(one) } label: { Pill(one, on: one == on) }.buttonStyle(.plain) } }
    }

    private var advice: String? {
        guard app.own, !app.source.isMadeUp, app.feed.isFresh(now: app.now), let now = app.feed.readings.last?.mgDl else { return nil }
        switch Modes.beforeWorkout(now, trend: app.feed.trend(now: app.now).flatMap(TrendDirection.init(code:))) {
        case .carbsAndWait?: return S("before_carbs_wait", now)
        case .smallCarbs?: return S("before_small_carbs", now)
        case .ketonesFirst?: return S("before_ketones", now)
        case nil: return nil
        }
    }
}
