import CoreLocation
import SukoonCore
import SwiftUI
import UIKit

/// Fitness and food goals, weigh-ins, gym days, supplements, and fasting times.
struct GoalsView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var location = RamadanLocation()
    @State private var maintenanceText = ""
    @State private var copiedWorkout: String?
    @State private var locating = false
    @State private var locationNote: String?
    @State private var editingPrayer: Prayer?
    @State private var pickedTime = Date()

    private var goal: GoalSettings { app.prefs.goal }
    private var profile: Profile {
        var profile = app.prefs.profile
        if let latest = weighIns.last { profile.weightKg = latest.1 }
        return profile
    }

    var body: some View {
        let targets = Goals.targets(profile, goal)
        Page(title: t("Fitness & food", "اللياقة والأكل", "اللياقة والغذاء"), bar: false) {
            if app.source.isMadeUp {
                Notice(t("Sample data. The sample entries are made up.", "دي بيانات للتجربة. السجل التجريبي مش حقيقي.", "هذه بيانات تجريبية. السجلات التجريبية غير حقيقية."))
            }
            goalChoices
            if let targets {
                targetCard(targets)
                targetChoices(targets)
                maintenanceField
                if let kcal = targets.kcal { gymDays(kcal) }
            }
            weightSection
            if let workout = workoutText { workoutSection(workout) }
            supplements
            ramadan
            whyLink
        }
        .onChange(of: goal.kind, initial: true) { _, _ in
            maintenanceText = goal.maintenance.map { String($0) } ?? ""
        }
        .onDisappear {
            location.cancel()
            locating = false
        }
        .sheet(item: $editingPrayer) { prayer in prayerEditor(prayer) }
    }

    private var goalChoices: some View {
        Titled(title: S("fitness_goal")) {
            Chips(options: GoalKind.allCases.map { ($0, goalName($0)) }, chosen: $app.prefs.goal.kind)
        }
    }

    private func goalName(_ kind: GoalKind) -> String {
        switch kind {
        case .none: S("goal_none")
        case .maintain: S("goal_maintain")
        case .bulk: S("goal_bulk")
        case .cut: S("goal_cut")
        }
    }

    private func targetCard(_ targets: GoalTargets) -> some View {
        Card {
            if let kcal = targets.kcal, let protein = targets.proteinGrams, let maintenance = targets.maintenance {
                VStack(alignment: .leading, spacing: 8) {
                    targetFigures(kcal, protein: protein, perMeal: targets.proteinPerMeal)
                    let key = targets.estimated ? "fitness_from_estimate" : "fitness_from_yours"
                    SmallNote(S(key, grouped(Double(maintenance))))
                    if let rate = Goals.weeklyRate(goal.kind, weightKg: profile.weightKg) {
                        let key = goal.kind == .cut ? "fitness_rate_lose" : "fitness_rate_gain"
                        SmallNote(S(key, decimal(rate.lowerBound), decimal(rate.upperBound)))
                    }
                }
            } else {
                Text(S("fitness_need_profile")).font(.subheadline)
                NavigationLink(value: Place.profile) { linkLabel(S("fitness_add_profile")) }
                    .buttonStyle(.plain)
            }
        }
    }

    private func targetFigures(_ kcal: Int, protein: Int, perMeal: ClosedRange<Int>?) -> some View {
        Flow(gap: 18) {
            figure(grouped(Double(kcal)), S("fitness_kcal"))
            figure(grouped(Double(protein)), S("fitness_protein"))
            if let perMeal {
                let low = grouped(Double(perMeal.lowerBound))
                let high = grouped(Double(perMeal.upperBound))
                figure("\(low)–\(high)", S("fitness_per_meal"))
            }
        }
    }

    private func targetChoices(_ targets: GoalTargets) -> some View {
        let kind = goal.kind
        let protein = Goals.proteinChoices(kind).map { ($0, S("fitness_per_kg", decimal($0))) }
        let changes = Goals.changeChoices(kind).map { ($0, S("fitness_kcal_change", signedKcal($0))) }
        return VStack(alignment: .leading, spacing: 12) {
            Titled(title: S("fitness_protein_label")) {
                Chips(options: protein, chosen: Binding(
                    get: { targets.proteinPerKg },
                    set: { app.prefs.goal.proteinPerKg = $0 }
                ))
            }
            if !changes.isEmpty {
                Titled(title: kind == .cut ? S("fitness_deficit") : S("fitness_surplus")) {
                    Chips(options: changes, chosen: Binding(
                        get: { targets.change },
                        set: { app.prefs.goal.change = $0 }
                    ))
                }
            }
        }
    }

    private var maintenanceField: some View {
        let title = S("fitness_maintenance_field")
        let hint = Goals.maintenance(profile).map { "~" + grouped(Double($0)) } ?? ""
        let text = Binding(get: { maintenanceText }, set: setMaintenance)
        return VStack(alignment: .leading, spacing: 6) {
            Card(title: title) {
                TextField(title, text: text, prompt: Text(hint))
                    .font(.body)
                    .keyboardType(.numberPad)
                    .frame(minHeight: 44)
            }
            if !maintenanceText.isEmpty && goal.maintenance == nil {
                SmallNote(t("Enter 1,200–6,000 kcal.", "اكتب من ١٢٠٠ لـ٦٠٠٠ سعر حراري.", "أدخل من ١٢٠٠ إلى ٦٠٠٠ سعرة حرارية."))
            }
        }
    }

    private func setMaintenance(_ text: String) {
        let digits = text.compactMap(\.wholeNumberValue).filter { (0...9).contains($0) }
        maintenanceText = digits.prefix(4).map { String($0) }.joined()
        let value = Int(maintenanceText)
        app.prefs.goal.maintenance = value.flatMap { (1200...6000).contains($0) ? $0 : nil }
    }

    private func gymDays(_ kcal: Int) -> some View {
        let days: [DayOfWeek] = [.saturday, .sunday, .monday, .tuesday, .wednesday, .thursday, .friday]
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = wordsLocale
        let short = calendar.shortWeekdaySymbols
        let full = calendar.weekdaySymbols
        let choices = days.enumerated().map { (day: $0.element, index: ($0.offset + 6) % 7) }
        return Titled(title: S("fitness_gym_days")) {
            Flow(gap: 6) {
                ForEach(choices, id: \.day) { choice in
                    let on = goal.gymDays.contains(choice.day)
                    Button {
                        if on { app.prefs.goal.gymDays.remove(choice.day) }
                        else { app.prefs.goal.gymDays.insert(choice.day) }
                    } label: {
                        Pill(short[choice.index], on: on)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(full[choice.index])
                }
            }
            if !goal.gymDays.isEmpty && goal.gymDays.count < days.count {
                gymTargets(kcal)
                SmallNote(S("fitness_gym_note", grouped(Double(kcal))))
            } else {
                SmallNote(S("fitness_gym_hint"))
            }
        }
    }

    private func gymTargets(_ kcal: Int) -> some View {
        let gym = Goals.dayKcal(kcal, goal, gym: true)
        let rest = Goals.dayKcal(kcal, goal, gym: false)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                dayCard(S("fitness_gym_day"), kcal: gym, change: gym - kcal, gym: true)
                dayCard(S("fitness_rest_day"), kcal: rest, change: rest - kcal, gym: false)
            }
            VStack(spacing: 8) {
                dayCard(S("fitness_gym_day"), kcal: gym, change: gym - kcal, gym: true)
                dayCard(S("fitness_rest_day"), kcal: rest, change: rest - kcal, gym: false)
            }
        }
    }

    private func dayCard(_ title: String, kcal: Int, change: Int, gym: Bool) -> some View {
        Card(fill: gym ? Look.mist : Look.card) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(gym ? Look.green : Look.sub)
            Text(grouped(Double(kcal))).font(Look.figure(30))
            Text(S("fitness_kcal_change", signedKcal(change))).font(.footnote).foregroundStyle(Look.sub)
        }
    }

    private var weighIns: [(Date, Double)] {
        app.mine.compactMap { entry in
            guard entry.kind == .weight, entry.at <= app.now, entry.isValid, let kg = entry.value else { return nil }
            return (entry.at, kg)
        }
    }

    private var weightSection: some View {
        let weight = profile.weightKg
        let trend = Goals.trend(weighIns, now: app.now)
        return Card(title: S("fitness_weight")) {
            VStack(alignment: .leading, spacing: 8) {
                if let weight { figure(amount(weight), S("profile_kg")) }
                if app.own && app.logbookBroken {
                    Notice(t("Couldn’t read the logbook.", "ماقدرناش نقرا السجل.", "تعذّرت قراءة السجل."))
                } else if let trend {
                    weightTrend(trend, weight: weight)
                } else {
                    SmallNote(S("fitness_weight_need"))
                }
            }
            Button { app.sheet = .add(.weight) } label: { linkLabel(S("fitness_log_weight")) }
                .buttonStyle(.plain)
        }
    }

    private func weightTrend(_ trend: WeightTrend, weight: Double?) -> some View {
        let sign = trend.kgPerWeek >= 0 ? "+" : "−"
        let rate = isolated(sign + decimal(abs(trend.kgPerWeek), digits: 1...2))
        let pace = Goals.pace(goal.kind, weightKg: weight, trend)
        return VStack(alignment: .leading, spacing: 4) {
            Text(S("fitness_weight_trend", rate, trend.days)).font(.subheadline)
            if let pace {
                Text(paceText(pace)).font(.subheadline.weight(.semibold))
                    .foregroundStyle(pace == .onTrack ? Look.green : Look.amber)
            }
        }
    }

    private func paceText(_ pace: Pace) -> String {
        switch pace {
        case .onTrack: S("fitness_pace_on")
        case .slow: goal.kind == .cut ? S("fitness_pace_cut_slow") : S("fitness_pace_bulk_slow")
        case .fast: goal.kind == .cut ? S("fitness_pace_cut_fast") : S("fitness_pace_bulk_fast")
        }
    }

    private var workoutText: String? {
        let cutoff = app.now.addingTimeInterval(-2 * 86_400)
        let recent = app.mine.filter { $0.at >= cutoff && $0.at <= app.now && $0.isValid }
        guard let line = GymLog.line(recent, glucose: []) else { return nil }
        var parts = [day(line.at), isolated(time(line.at)), length(line.minutes)]
        if let session = line.session { parts.append(session) }
        if let carbs = line.meal?.grams {
            parts.append("\(S("stat_carbs")) \(grouped(Double(carbs))) \(S("logbook_unit_grams"))")
        }
        return parts.joined(separator: " · ")
    }

    private func workoutSection(_ workout: String) -> some View {
        Card(title: S("fitness_training")) {
            Text(S("fitness_log_line")).font(.subheadline.weight(.semibold))
            Text(workout).font(.footnote.monospaced()).foregroundStyle(Look.sub).padding(.top, 4)
            Button {
                let sample = t("Sample data", "بيانات للتجربة", "بيانات تجريبية")
                UIPasteboard.general.string = app.source.isMadeUp ? "\(sample) · \(workout)" : workout
                copiedWorkout = workout
            } label: {
                linkLabel(copiedWorkout == workout ? S("fitness_log_copied") : S("fitness_log_copy"))
            }
            .buttonStyle(.plain)
        }
    }

    private var supplements: some View {
        let title = S("fitness_supplements")
        let prompt = S("fitness_supplements_hint")
        let text = Binding(get: { app.prefs.supplements }, set: { app.prefs.supplements = String($0.prefix(300)) })
        return VStack(alignment: .leading, spacing: 6) {
            Card(title: title) {
                TextField(title, text: text, prompt: Text(prompt), axis: .vertical)
                    .font(.body)
                    .frame(minHeight: 44)
            }
            if app.prefs.supplements.localizedCaseInsensitiveContains("creatin") || app.prefs.supplements.contains("كرياتين") {
                SmallNote(S("fitness_creatine_note"))
            }
            SmallNote(S("fitness_vitamin_c_note"))
        }
    }

    private var ramadan: some View {
        let place = app.prefs.place
        let times = prayerTimes(place)
        return Titled(title: S("fitness_ramadan")) {
            Rows {
                Switch(S("ramadan_auto"), sub: locationDescription, on: Binding(
                    get: { locating || app.prefs.place != nil },
                    set: { if $0 { findLocation() } else { useManualTimes() } }
                ))
                cityMenu
            }
            if let locationNote { SmallNote(locationNote) }
            if let place {
                if place.name == nil && selectedCity == nil && !locating {
                    SmallNote(S("ramadan_no_city_name"))
                }
                prayerMethods(place.method)
                if times == nil {
                    Notice(t("Couldn’t work out today’s fasting times. Enter them below.", "ماقدرناش نحسب مواعيد صيام النهارده. اكتبها تحت.", "تعذّر حساب أوقات صيام اليوم. أدخلها أدناه."))
                }
            }
            Rows {
                prayerRow(.fajr, calculated: times?.fajr)
                prayerRow(.maghrib, calculated: times?.maghrib)
            }
            SmallNote(S("fitness_ramadan_note"))
            if times != nil { SmallNote(S("ramadan_source")) }
        }
    }

    private var locationDescription: String {
        if app.prefs.place != nil { return S("ramadan_auto_on") }
        if locating { return t("Finding your location…", "بندور على مكانك…", "جارٍ تحديد موقعك…") }
        return t(
            "Uses your rough location to work out Fajr and Maghrib. Sukoon keeps it on this iPhone and asks Apple for the city name.",
            "الأبلكيشن بيستخدم مكانك التقريبي عشان يحسب الفجر والمغرب. بيحتفظ بيه على الآيفون وبيسأل آبل عن اسم المدينة.",
            "يستخدم موقعك التقريبي لحساب الفجر والمغرب. يحتفظ به على هذا الآيفون ويطلب من آبل اسم المدينة."
        )
    }

    private var selectedCity: PrayerTimes.City? {
        guard let place = app.prefs.place else { return nil }
        return PrayerTimes.City.allCases.first { $0.lat == place.lat && $0.lng == place.lng }
    }

    private var shownCity: String {
        guard let place = app.prefs.place else {
            return t("Pick a city", "اختار مدينة", "اختر مدينة")
        }
        if let name = place.name { return name }
        if let city = PrayerTimes.nearest(lat: place.lat, lng: place.lng) { return cityName(city) }
        let lat = decimal(place.lat, digits: 2...2)
        let lng = decimal(place.lng, digits: 2...2)
        return isolated("\(lat), \(lng)")
    }

    private var cityMenu: some View {
        Menu {
            ForEach(PrayerTimes.City.allCases, id: \.self) { city in
                Button {
                    chooseCity(city)
                } label: {
                    Text(cityName(city))
                    if selectedCity == city { Icon("ic_check", 16) }
                }
            }
            Button(t("Enter times", "اكتب المواعيد", "أدخل الأوقات"), action: useManualTimes)
        } label: {
            Row(title: t("Your city", "مدينتك", "مدينتك")) {
                Text(shownCity).font(.subheadline.weight(.semibold))
            }
        }
        .buttonStyle(.plain)
    }

    private func cityName(_ city: PrayerTimes.City) -> String {
        switch city {
        case .cairo: S("ramadan_city_cairo")
        case .alexandria: S("ramadan_city_alexandria")
        case .tanta: S("ramadan_city_tanta")
        }
    }

    private func prayerMethods(_ selected: PrayerTimes.Method) -> some View {
        let options: [(PrayerTimes.Method, String)] = [
            (.egypt, S("ramadan_method_egypt")),
            (.mwl, S("ramadan_method_mwl")),
            (.ummAlQura, S("ramadan_method_uq"))
        ]
        return Titled(title: S("ramadan_method")) {
            Chips(options: options, chosen: Binding(
                get: { selected },
                set: { app.prefs.place?.method = $0 }
            ))
        }
    }

    private func prayerTimes(_ place: Prefs.Place?) -> PrayerTimes.Day? {
        guard let place else { return nil }
        let date = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: app.now)
        return PrayerTimes.of(date, lat: place.lat, lng: place.lng, method: place.method)
    }

    private func prayerRow(_ prayer: Prayer, calculated: Date?) -> some View {
        let value = calculated ?? manualDate(prayer)
        return Group {
            if calculated != nil {
                Row(prayer.title, isolated(time(value)), color: Look.green)
            } else {
                Button {
                    pickedTime = value
                    editingPrayer = prayer
                } label: {
                    Row(title: prayer.title) {
                        HStack(spacing: 8) {
                            Text(time(value)).monospacedDigit().environment(\.layoutDirection, .leftToRight)
                            Icon("ic_clock", 18)
                        }
                        .foregroundStyle(Look.green)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func manualDate(_ prayer: Prayer) -> Date {
        let seconds = prayer == .fajr ? app.prefs.fasting.suhoorEnds : app.prefs.fasting.iftar
        let minute = min(1439, max(0, seconds / 60))
        let reference = Date(timeIntervalSinceReferenceDate: 0)
        let calendar = Calendar.current
        return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: reference) ?? reference
    }

    private func prayerEditor(_ prayer: Prayer) -> some View {
        Sheet(title: prayer.title) {
            Card {
                DatePicker(prayer.title, selection: $pickedTime, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .environment(\.locale, Locale(identifier: uses24Hours ? "en_GB" : "en_US"))
                    .frame(maxWidth: .infinity)
            }
            Button(t("Done", "تم", "تم")) { savePrayer(prayer) }.buttonStyle(BigButton())
        }
    }

    private func savePrayer(_ prayer: Prayer) {
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: pickedTime)
        let minute = calendar.component(.minute, from: pickedTime)
        let seconds = hour * 3600 + minute * 60
        if prayer == .fajr { app.prefs.fasting.suhoorEnds = seconds }
        else { app.prefs.fasting.iftar = seconds }
        editingPrayer = nil
    }

    private func findLocation() {
        locationNote = nil
        locating = true
        location.start { update in
            switch update {
            case .coordinates(let lat, let lng):
                let method = app.prefs.place?.method ?? .egypt
                app.prefs.place = Prefs.Place(lat: lat, lng: lng, method: method, name: nil)
            case .name(let name):
                app.prefs.place?.name = name
                locating = false
            case .unavailable(let denied):
                locating = false
                locationNote = denied ? S("ramadan_pick_city") : S("ramadan_no_place")
            }
        }
    }

    private func chooseCity(_ city: PrayerTimes.City) {
        stopLocation()
        let method = app.prefs.place?.method ?? .egypt
        app.prefs.place = Prefs.Place(lat: city.lat, lng: city.lng, method: method, name: nil)
    }

    private func useManualTimes() {
        stopLocation()
        app.prefs.place = nil
    }

    private func stopLocation() {
        location.cancel()
        locating = false
        locationNote = nil
    }

    private var whyLink: some View {
        NavigationLink(value: Place.guide("modes")) { linkLabel(S("today_why_link")) }
            .buttonStyle(.plain)
            .padding(.horizontal, 4)
    }

    private func linkLabel(_ title: String) -> some View {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Look.green)
            .frame(minWidth: 44, minHeight: 44, alignment: .leading).contentShape(.rect)
    }

    private func figure(_ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(Look.figure(32)).environment(\.layoutDirection, .leftToRight)
            Text(unit).font(.footnote).foregroundStyle(Look.sub)
        }
        .accessibilityElement(children: .combine)
    }

    private func decimal(_ value: Double, digits: ClosedRange<Int> = 1...1) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).grouping(.never).locale(wordsLocale))
    }

    private func signedKcal(_ value: Int) -> String {
        isolated((value >= 0 ? "+" : "−") + grouped(Double(abs(value))))
    }

    private func isolated(_ value: String) -> String { "\u{2066}\(value)\u{2069}" }

    /// The fasting time being edited.
    private enum Prayer: String, Identifiable {
        case fajr, maghrib
        var id: Self { self }
        var title: String { self == .fajr ? S("fitness_fajr") : S("fitness_maghrib") }
    }
}

/// Gets one rough location and asks for its name using the rounded coordinates.
@MainActor
private final class RamadanLocation: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    /// The location and its name can arrive separately.
    enum Update {
        case coordinates(Double, Double)
        case name(String?)
        case unavailable(denied: Bool)
    }

    private var manager: CLLocationManager?
    private var geocoder: CLGeocoder?
    private var receive: ((Update) -> Void)?
    private var requested = false

    func start(_ receive: @escaping (Update) -> Void) {
        cancel()
        self.receive = receive
        guard let reason = Bundle.main.object(forInfoDictionaryKey: "NSLocationWhenInUseUsageDescription") as? String,
              !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            finish(.unavailable(denied: true))
            return
        }

        let manager = CLLocationManager()
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        self.manager = manager
        manager.delegate = self
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else {
            locationManagerDidChangeAuthorization(manager)
        }
    }

    func cancel() {
        stopManager()
        receive = nil
        geocoder?.cancelGeocode()
        geocoder = nil
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard self.manager === manager else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            guard !requested else { return }
            requested = true
            manager.requestLocation()
        case .denied, .restricted:
            finish(.unavailable(denied: true))
        case .notDetermined:
            break
        @unknown default:
            finish(.unavailable(denied: false))
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard self.manager === manager else { return }
        guard let fix = locations.last, fix.horizontalAccuracy >= 0,
              CLLocationCoordinate2DIsValid(fix.coordinate) else {
            finish(.unavailable(denied: false))
            return
        }

        let lat = (fix.coordinate.latitude * 100).rounded() / 100
        let lng = (fix.coordinate.longitude * 100).rounded() / 100
        stopManager()
        let rounded = CLLocation(latitude: lat, longitude: lng)
        let geocoder = CLGeocoder()
        self.geocoder = geocoder
        receive?(.coordinates(lat, lng))
        Task { [weak self, weak geocoder] in
            guard let geocoder else { return }
            let marks = try? await geocoder.reverseGeocodeLocation(rounded)
            guard let self, self.geocoder === geocoder else { return }
            let mark = marks?.first
            let name = PrayerTimes.placeName(mark?.locality, mark?.subAdministrativeArea, mark?.administrativeArea)
            self.finish(.name(name))
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard self.manager === manager else { return }
        finish(.unavailable(denied: (error as? CLError)?.code == .denied))
    }

    private func stopManager() {
        manager?.delegate = nil
        manager = nil
        requested = false
    }

    private func finish(_ update: Update) {
        let receive = receive
        cancel()
        receive?(update)
    }
}
