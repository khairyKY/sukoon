import AVFAudio
import SukoonCore
import SwiftUI

/// Your target range: 70 to a top you pick. In the first start, You → Profile and You → Alarms.
struct RangeCard: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        let high = app.prefs.targetHigh
        Card {
            Text(S("range_title")).font(.body.weight(.semibold))
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("70").font(Look.figure(36))
                Text(S("ob_to")).font(.subheadline).foregroundStyle(Look.sub)
                Text(grouped(Double(high))).font(Look.figure(36))
                Text(S("home_unit_mgdl")).font(.footnote).foregroundStyle(Look.sub)
            }
            .padding(.vertical, 8)
            .accessibilityElement(children: .combine)
            Pills(options: [140, 160, 180].map { ($0, S("range_chip", $0)) }, chosen: Binding(get: { high }, set: set))
            Stepped(title: t("Upper limit", "الحد العالي", "الحد الأعلى"), value: grouped(Double(high)), less: { set(high - 5) }, more: { set(high + 5) })
        }
    }

    private func set(_ top: Int) {
        let top = min(TargetRange.highRange.upperBound, max(TargetRange.highRange.lowerBound, top))
        // The high alarm follows the top of the range while it sits there.
        if app.prefs.alarms.high == app.prefs.targetHigh { app.prefs.alarms.high = top }
        app.prefs.targetHigh = top
    }
}

/// The iPhone’s alarm settings and local sound history.
struct AlarmsView: View {
    @EnvironmentObject private var app: AppModel
    @State private var volume: Float = 1
    @State private var panel: AlarmPanel?
    @State private var choosingSound = false
    @State private var testing = false
    @State private var soundProblem: String?
    @State private var saveProblem = false
    @State private var historyLimit = 10

    private var settings: AlarmSettings { app.prefs.alarms.sanitized() }
    private var currentPack: SoundPack { SoundPack(rawValue: app.prefs.soundPack) ?? .astral }

    var body: some View {
        Page(title: S("you_alarms"), bar: false) {
            a23Notice()
            reach
            if app.source.isMadeUp { Notice(S("alarms_off_demo"), fill: Look.lowCard, ink: Look.red) }
            hearButton
            RangeCard()
            Rows {
                ForEach(AlarmType.allCases, id: \.self, content: alarmRow)
            }
            packs
            pause
            quietHours
            gentleChecks
            history
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { problems }
        .sheet(item: $panel, onDismiss: { soundProblem = nil }) { item in
            switch item {
            case .hear: hearSheet
            case .alarm(let type): alarmSheet(type)
            }
        }
        .task {
            while !Task.isCancelled {
                volume = AVAudioSession.sharedInstance().outputVolume
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var reach: some View {
        Rows(
            title: t("Can alarms reach you?", "المنبّهات توصلك؟", "هل تصل إليك المنبّهات؟"),
            note: app.prefs.closedAlarms
                ? t("With Sukoon closed, iOS decides when it may look, and that can be hours apart. Nobody has proven it wakes you. The A23 is your alarm.", "وسكون مقفول، iOS هو اللي بيقرر يبص إمتى، وممكن تعدّي ساعات. محدش أثبت إنه هيصحّيك. الـ A23 هو المنبّه بتاعك.", "عندما يكون سكون مغلقًا، يقرر iOS متى يتحقق، وقد تمر ساعات. لم يثبت أنه سيوقظك. الـ A23 هو منبّهك.")
                : t("With Sukoon closed or the iPhone locked, nothing rings here. The A23 does that.", "لو سكون مقفول أو الأيفون مقفول، مفيش حاجة هترن هنا. الـ A23 هو اللي بيرن.", "إذا كان سكون مغلقًا أو الآيفون مقفلًا، فلن يرنّ شيء هنا. الـ A23 هو الذي يرنّ.")
        ) {
            Row(t("Sukoon's own sound", "صوت سكون", "صوت سكون الخاص"), t("Only while open", "وهو مفتوح بس", "وهو مفتوح فقط"))
            Row(t("iPhone alarm", "منبّه الأيفون", "منبّه الآيفون"), t("Being tested", "لسه بيتجرّب", "قيد الاختبار"), sub: focusNote)
            Switch(t("Look while Sukoon is closed", "بُص وسكون مقفول", "تحقّق وسكون مغلق"),
                   sub: t("Being tested. May be hours late, or silent in Do Not Disturb and Sleep.", "لسه بيتجرّب. ممكن يتأخر ساعات، أو مايرنش في «عدم الإزعاج» ووضع النوم.", "قيد الاختبار. قد يتأخر ساعات، أو يصمت في «عدم الإزعاج» ووضع النوم."),
                   on: Binding(get: { app.prefs.closedAlarms }, set: { on in
                       app.prefs.closedAlarms = on
                       ClosedLook.plan(on)
                       if on { Task { await app.alarms.askPermission() } }
                   }))
            Switch(t("Reading on the Lock Screen", "القراية على شاشة القفل", "القراءة على شاشة القفل"),
                   sub: t("Moves only while Sukoon is open, then greys out after 10 minutes.", "بتتحدّث بس وسكون مفتوح، وبعدها بتبقى رمادي بعد ١٠ دقايق.", "تتحدّث فقط وسكون مفتوح، ثم تصبح رمادية بعد ١٠ دقائق."),
                   on: $app.prefs.liveActivity)
            Row(t("Second alarm on the A23", "منبّه تاني على الـ A23", "منبّه ثانٍ على الـ A23"), t("Not yet", "لسه", "ليس بعد"))
            Row(t("Volume", "الصوت", "مستوى الصوت"), volume < 0.5 ? t("Too low", "واطي", "منخفض جدًا") : t("OK", "تمام", "جيد"), color: volume < 0.5 ? Look.red : nil)
        }
    }

    private var focusNote: String {
        Lab.silentInFocus
            ? t("Silent in a Focus. Keep the A23 on at night.", "مابيرنش مع وضع التركيز. خلّي الـ A23 شغّال بالليل.", "صامت مع وضع التركيز. أبقِ الـ A23 يعمل ليلًا.")
            : t("May stay silent in Do Not Disturb or Sleep", "ممكن مايرنش في «عدم الإزعاج» أو وضع النوم", "قد لا يرنّ في «عدم الإزعاج» أو وضع النوم")
    }

    private var hearTitle: String {
        t("Hear each alarm", "اسمع كل تنبيه", "استمع إلى كل منبّه")
    }

    private var hearButton: some View {
        Rows {
            Button {
                soundProblem = nil
                panel = .hear
            } label: {
                IconRow(icon: "ic_play", title: hearTitle) { arrow }
            }
            .buttonStyle(.plain)
        }
    }

    private var hearSheet: some View {
        Sheet(title: hearTitle) {
            a23Notice()
            SmallNote(t("Each sound preview lasts up to 4 seconds.", "تجربة كل صوت بتاخد لحد ٤ ثواني.", "تستمر تجربة كل صوت حتى ٤ ثوانٍ."))
            Rows {
                ForEach(AlarmType.allCases, id: \.self) { type in
                    Row(title: type.alarmTitle, sub: soundTitle(type)) {
                        playButton(S("pack_play", type.alarmTitle), file: soundFile(type))
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { problems }
    }

    private func alarmRow(_ type: AlarmType) -> some View {
        HStack(spacing: 0) {
            Button {
                soundProblem = nil
                panel = .alarm(type)
            } label: {
                IconRow(icon: type == .signalLoss ? "ic_sensor" : "ic_bell",
                        title: type.alarmTitle, sub: summary(type), tint: type.alarmTint) {
                    arrow
                }
            }
            .buttonStyle(.plain)

            if let key = type.enabledSetting {
                Toggle(type.alarmTitle, isOn: setting(key))
                    .labelsHidden().tint(Look.plusFill)
                    .frame(minWidth: 44, minHeight: 44)
                    .padding(.trailing, 16)
            } else {
                Tag(S("alarms_always_on"), icon: "ic_lock").padding(.trailing, 16)
            }
        }
    }

    private func raised(_ why: String) -> String { t("Now at \(why). Then back to \(settings.low).", "دلوقتي على \(why). وبعدين يرجع \(settings.low).", "الآن عند \(why). ثم يعود إلى \(settings.low).") }

    private func summary(_ type: AlarmType) -> String {
        let sound = soundTitle(type)
        let s = settings
        switch type {
        case .urgentLow: return S("alarms_sum_urgent", AlarmSettings.urgentLow, sound)
        case .low: return S("alarms_sum_low", app.lowNow.line, sound, snoozeTitle(s.lowSnoozeMinutes)) + (app.lowNow.why.map { "\n" + raised($0) } ?? "")
        case .goingLow: return S("alarms_sum_going_low", sound)
        case .high: return S("alarms_sum_high", s.high, sound, snoozeTitle(s.highSnoozeMinutes))
        case .signalLoss: return S("alarms_sum_signal", s.signalLossMinutes, sound)
        case .fallingFast, .risingFast: return S("alarms_sum_fast", s.fastRate, sound)
        }
    }

    private func alarmSheet(_ type: AlarmType) -> some View {
        let enabled = type.enabledSetting.map { settings[keyPath: $0] } ?? true
        return Sheet(title: type.alarmTitle) {
            a23Notice()
            if let key = type.enabledSetting {
                Rows { Switch(type.alarmTitle, on: setting(key)) }
            }
            alarmControls(type, enabled: enabled)
            soundControls(type).disabled(!enabled)
            vibrationControls(type).disabled(!enabled)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { problems }
        .presentationDetents([.large])
        .sheet(isPresented: $choosingSound, onDismiss: { soundProblem = nil }) {
            soundPicker(type)
        }
    }

    @ViewBuilder
    private func alarmControls(_ type: AlarmType, enabled: Bool) -> some View {
        switch type {
        case .urgentLow:
            SmallNote(S("alarms_urgent_body", AlarmSettings.urgentLow))
        case .low:
            if let why = app.lowNow.why { Notice(raised(why), fill: Look.notice, ink: Look.noticeInk) }
            numberChoices(S("alarms_line_low"), \.low, 60...110, [60, 65, 70, 75, 80, 90, 100]) { S("alarms_below", $0) }
                .disabled(!enabled)
            numberChoices(S("alarms_low_repeat"), \.lowSnoozeMinutes, 5...60, [10, 15, 30], titleFor: minuteTitle)
                .disabled(!enabled)
        case .goingLow:
            SmallNote(S("alarms_going_low_body"))
        case .high:
            numberChoices(S("alarms_line_high"), \.high, 120...400, [140, 160, 180, 200, 250, 300]) { S("alarms_above", $0) }
                .disabled(!enabled)
            numberChoices(S("alarms_high_repeat"), \.highSnoozeMinutes, 15...240, [30, 60, 120], titleFor: minuteTitle)
                .disabled(!enabled)
        case .signalLoss:
            numberChoices(S("alarms_signal_after"), \.signalLossMinutes, 10...120, [15, 20, 30, 60]) {
                SP("alarms_after_minutes", $0, $0)
            }
            .disabled(!enabled)
        case .fallingFast, .risingFast:
            SmallNote(type == .fallingFast ? S("alarms_falling_fast_body") : S("alarms_rising_fast_body"))
            Card(title: S("alarms_fast_rate")) {
                Pills(options: [2, 3, 4].map { ($0, S("alarms_rate", $0)) }, chosen: setting(\.fastRate))
            }
            .disabled(!settings.fastFallEnabled && !settings.fastRiseEnabled)
        }
    }

    private func numberChoices(
        _ title: String, _ key: WritableKeyPath<AlarmSettings, Int>, _ range: ClosedRange<Int>,
        _ presets: [Int], titleFor: (Int) -> String
    ) -> some View {
        let value = setting(key)
        let options = presets.map { ($0, titleFor($0)) }
        return Rows {
            Stepped(title: title, value: grouped(Double(value.wrappedValue)),
                    less: { value.wrappedValue = max(range.lowerBound, value.wrappedValue - 1) },
                    more: { value.wrappedValue = min(range.upperBound, value.wrappedValue + 1) })
            Pills(options: options, chosen: value)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func minuteTitle(_ minutes: Int) -> String {
        SP("alarms_minutes", minutes, minutes)
    }

    private func snoozeTitle(_ minutes: Int) -> String {
        minutes >= 60 && minutes % 60 == 0 ? S("alarms_hours", minutes / 60) : minuteTitle(minutes)
    }

    private var packs: some View {
        Rows(title: S("pack_title"), note: S("pack_body")) {
            ForEach(SoundPack.allCases, id: \.self, content: packRow)
        }
    }

    private func packRow(_ pack: SoundPack) -> some View {
        let selected = currentPack == pack
        return HStack(spacing: 0) {
            Button {
                soundProblem = nil
                let available = SoundPack.Role.allCases.allSatisfy { SoundPack.url(pack.name($0)) != nil }
                guard available else {
                    soundProblem = t("Couldn’t open this sound pack.", "ماقدرناش نفتح مجموعة الأصوات دي.", "تعذّر فتح حزمة الأصوات هذه.")
                    return
                }
                save { $0.soundPack = pack.rawValue }
            } label: {
                Row(title: pack.alarmPackTitle, sub: S("pack_\(pack.rawValue.lowercased())_body")) {
                    if selected { Icon("ic_check", 18).foregroundStyle(Look.green) }
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])

            playButton(S("pack_play", pack.alarmPackTitle), file: SoundPack.url(pack.name(.low)))
                .padding(.trailing, 8)
        }
    }

    private func soundControls(_ type: AlarmType) -> some View {
        Rows(title: S("alarm_sound")) {
            HStack(spacing: 0) {
                Button {
                    soundProblem = nil
                    choosingSound = true
                } label: {
                    Row(title: soundTitle(type)) { arrow }
                }
                .buttonStyle(.plain)

                playButton(S("alarm_sound_play"), file: soundFile(type)).padding(.trailing, 8)
            }
        }
    }

    private func soundPicker(_ type: AlarmType) -> some View {
        Sheet(title: S("alarm_sound")) {
            if app.prefs.sounds[type.rawValue] != nil {
                Rows {
                    Button {
                        chooseSound(nil, for: type)
                    } label: {
                        Row(title: S("alarm_sound_reset")) { arrow }
                    }
                    .buttonStyle(.plain)
                }
            }
            ForEach(SoundPack.allCases, id: \.self) { pack in
                Rows(title: pack.alarmPackTitle) {
                    ForEach(SoundPack.Role.allCases, id: \.self) { role in
                        soundChoice(pack, role, for: type)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { problems }
        .presentationDetents([.large])
    }

    private func soundChoice(_ pack: SoundPack, _ role: SoundPack.Role, for type: AlarmType) -> some View {
        let name = pack.name(role)
        let selected = name == soundName(type)
        let playLabel = S("pack_play", "\(pack.alarmPackTitle) · \(role.alarmSoundTitle)")
        return HStack(spacing: 0) {
            Button {
                chooseSound(name, for: type)
            } label: {
                Row(title: role.alarmSoundTitle) {
                    if selected { Icon("ic_check", 18).foregroundStyle(Look.green) }
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])

            playButton(playLabel, file: SoundPack.url(name)).padding(.trailing, 8)
        }
    }

    private func soundName(_ type: AlarmType) -> String {
        app.prefs.sounds[type.rawValue] ?? currentPack.name(SoundPack.role(type))
    }

    private func soundFile(_ type: AlarmType) -> URL? {
        SoundPack.url(soundName(type))
    }

    private func soundTitle(_ type: AlarmType) -> String {
        guard let name = app.prefs.sounds[type.rawValue] else { return currentPack.alarmPackTitle }
        for pack in SoundPack.allCases {
            if let role = SoundPack.Role.allCases.first(where: { pack.name($0) == name }) {
                return "\(pack.alarmPackTitle) · \(role.alarmSoundTitle)"
            }
        }
        return t("Sound unavailable", "الصوت مش متاح", "الصوت غير متاح")
    }

    private func chooseSound(_ name: String?, for type: AlarmType) {
        let file = name ?? currentPack.name(SoundPack.role(type))
        guard let url = SoundPack.url(file), (try? AVAudioPlayer(contentsOf: url)) != nil else {
            soundProblem = S("toast_alarm_sound_bad")
            return
        }
        soundProblem = nil
        save { $0.sounds[type.rawValue] = name }
        if !saveProblem { choosingSound = false }
    }

    private func playButton(_ label: String, file: URL?) -> some View {
        RoundButton(icon: "ic_play", label: label, fill: Look.mist, ink: Look.green) {
            guard let url = file, (try? AVAudioPlayer(contentsOf: url)) != nil else {
                soundProblem = t("Couldn’t open this sound.", "ماقدرناش نفتح الصوت ده.", "تعذّر فتح هذا الصوت.")
                return
            }
            soundProblem = nil
            testing = true
            Task {
                await app.alarms.test(url)
                testing = false
            }
        }
        .disabled(testing)
    }

    private func vibrationControls(_ type: AlarmType) -> some View {
        let chosen = Binding<Feel>(
            get: { Feel.of(type, app.prefs) },
            set: { feel in
                save { $0.haptics[type.rawValue] = feel.rawValue }
                tryVibration(feel)
            }
        )
        let choices = Feel.choices(type).map { ($0, $0.alarmFeelTitle) }
        let tryTitle = t("Try vibration", "جرّب الاهتزاز", "جرّب الاهتزاز")
        return Card(title: S("haptic_label")) {
            VStack(alignment: .leading, spacing: 8) {
                Pills(options: choices, chosen: chosen)
                Button {
                    tryVibration(chosen.wrappedValue)
                } label: {
                    Pill(tryTitle)
                }
                .buttonStyle(.plain)
                .disabled(chosen.wrappedValue == .off || !app.alarmState.activeSince.isEmpty)
            }
        }
    }

    private func tryVibration(_ feel: Feel) {
        guard app.alarmState.activeSince.isEmpty else { return }
        app.alarms.feel.start(feel, loop: false)
    }

    private var pause: some View {
        let title = t("Pause alarms", "وقّف التنبيهات شوية", "إيقاف المنبّهات مؤقتًا")
        let urgent = t("Urgent low stays on.", "تنبيه الهبوط الخطير بيفضل شغّال.", "يبقى منبّه الهبوط الخطير مفعّلًا.")
        return Card(title: title, note: urgent) {
            if let until = app.pausedUntil {
                let at = time(until)
                Text(t("Paused until \(at)", "متوقفة لحد \(at)", "متوقفة حتى \(at)"))
                    .font(.subheadline).foregroundStyle(Look.sub).padding(.bottom, 8)
                Button {
                    setPause(nil)
                } label: {
                    Pill(t("Resume alarms", "شغّل التنبيهات تاني", "استئناف المنبّهات"))
                }
                .buttonStyle(.plain)
            } else {
                Flow {
                    ForEach([30, 60, 120, 240], id: \.self) { minutes in
                        Button {
                            setPause(minutes)
                        } label: {
                            Pill(choiceLength(minutes))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func setPause(_ minutes: Int?) {
        app.pause(minutes)
        checkSave()
    }

    private var quietHours: some View {
        let s = settings
        let on = s.quietHighsFrom >= 0 && s.quietHighsTo >= 0
        let sub = on && s.quietHighsFrom != s.quietHighsTo
            ? quietSummary(s)
            : t("Quiet hours apply to high alarms.", "الهدوء بالليل لتنبيهات السكر العالي.", "تسري ساعات الهدوء على منبّهات الارتفاع.")
        let enabled = Binding(get: { on }, set: { quiet in
            updateSettings {
                $0.quietHighsFrom = quiet ? 23 : -1
                $0.quietHighsTo = quiet ? 7 : -1
            }
        })
        return Rows {
            iconSwitch("ic_moon", S("alarms_quiet"), sub, on: enabled)
            if on {
                quietHour(S("alarms_quiet_from"), \.quietHighsFrom)
                quietHour(S("alarms_quiet_to"), \.quietHighsTo)
                if s.quietHighsFrom == s.quietHighsTo {
                    SmallNote(t("Choose two different times to quiet high alarms.", "اختار وقتين مختلفين عشان تهدّي تنبيهات السكر العالي.", "اختر وقتين مختلفين لتفعيل هدوء منبّهات الارتفاع."))
                        .padding(12)
                }
            }
        }
    }

    private func quietSummary(_ s: AlarmSettings) -> String {
        let from = time(minute: s.quietHighsFrom * 60)
        let to = time(minute: s.quietHighsTo * 60)
        return t("\(from)–\(to) · highs only", "\(from)–\(to) · للسكر العالي بس", "\(from)–\(to) · للارتفاع فقط")
    }

    private func quietHour(_ title: String, _ key: WritableKeyPath<AlarmSettings, Int>) -> some View {
        let hour = setting(key)
        return Stepped(title: title, value: time(minute: hour.wrappedValue * 60),
                       less: { hour.wrappedValue = (hour.wrappedValue + 23) % 24 },
                       more: { hour.wrappedValue = (hour.wrappedValue + 1) % 24 })
    }

    private var gentleChecks: some View {
        let on = Binding(get: { app.prefs.afterWorkoutCheck }, set: { value in
            save { $0.afterWorkoutCheck = value }
        })
        return Rows(title: t("Gentle checks", "متابعة بسيطة", "متابعة خفيفة")) {
            iconSwitch("ic_walk", S("workout_check_row"), S("workout_check_row_body"), on: on)
        }
    }

    private func iconSwitch(_ icon: String, _ title: String, _ sub: String, on: Binding<Bool>) -> some View {
        Toggle(isOn: on) {
            IconRow(icon: icon, title: title, sub: sub) { EmptyView() }
        }
        .tint(Look.plusFill).padding(.trailing, 16)
    }

    private var history: some View {
        let entries = app.alarmLog.sorted { $0.at > $1.at }
        let stored = UserDefaults.standard.object(forKey: "alarmLog")
        let damaged = stored != nil && (stored as? [String])?.count != entries.count
        let title = t("What your alarms did", "تنبيهاتك عملت إيه", "ما فعلته منبّهاتك")
        let note = t("This iPhone records which sounds it played. It can’t tell whether you heard them.", "الأيفون ده بيسجّل الأصوات اللي شغّلها. مايعرفش إذا كنت سمعتها.", "يسجّل هذا الآيفون الأصوات التي شغّلها. ولا يمكنه معرفة إن كنت قد سمعتها.")
        return Rows(title: title, note: note) {
            if damaged {
                SmallNote(t("Couldn’t read part of the alarm history.", "ماقدرناش نقرا جزء من سجلّ التنبيهات.", "تعذّرت قراءة جزء من سجلّ المنبّهات."))
                    .padding(12)
            }
            if entries.isEmpty && !damaged {
                SmallNote(t("No alarms recorded on this iPhone yet.", "مفيش تنبيهات متسجّلة على الأيفون ده لسه.", "لم تُسجّل منبّهات على هذا الآيفون بعد."))
                    .padding(12)
            }
            ForEach(Array(entries.prefix(historyLimit).enumerated()), id: \.offset) { _, entry in
                historyRow(entry)
            }
            if entries.count > historyLimit {
                Button {
                    historyLimit += 10
                } label: {
                    Row(title: t("Show more", "اعرض أكتر", "عرض المزيد")) { arrow }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func historyRow(_ entry: AlarmLog.Entry) -> some View {
        let today = Calendar.current.isDate(entry.at, inSameDayAs: app.now)
        let stamp = today ? time(entry.at) : "\(day(entry.at)) · \(time(entry.at))"
        let outcome = entry.sounded
            ? t("Started playing", "الصوت ابتدى", "بدأ تشغيل الصوت")
            : entry.posted ? t("Handed to iOS while closed. We can't tell if it rang.", "اتبعت لـ iOS وسكون مقفول. مش عارفين رن ولا لأ.", "سُلّم إلى iOS وسكون مغلق. لا نعلم إن كان قد رنّ.")
            : S("alarm_log_no_sound")
        return Row(entry.type.alarmTitle, stamp, sub: outcome)
    }

    private var arrow: some View {
        Icon("ic_chevron", 16).flipsForRightToLeftLayoutDirection(true)
    }

    @ViewBuilder
    private var problems: some View {
        if saveProblem || soundProblem != nil {
            VStack(spacing: 6) {
                if saveProblem {
                    Notice(t("Couldn’t save alarm settings.", "ماقدرناش نحفظ إعدادات التنبيهات.", "تعذّر حفظ إعدادات المنبّهات."), fill: Look.notice, ink: Look.noticeInk)
                }
                if let soundProblem {
                    Notice(soundProblem, fill: Look.notice, ink: Look.noticeInk)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 4)
        }
    }

    private func setting<Value>(_ key: WritableKeyPath<AlarmSettings, Value>) -> Binding<Value> {
        Binding(get: { settings[keyPath: key] }, set: { value in
            updateSettings { $0[keyPath: key] = value }
        })
    }

    private func updateSettings(_ change: (inout AlarmSettings) -> Void) {
        var next = settings
        change(&next)
        save { $0.alarms = next.sanitized() }
    }

    private func save(_ change: (inout Prefs) -> Void) {
        var next = app.prefs
        change(&next)
        guard next != app.prefs else { return }
        app.prefs = next
        checkSave()
    }

    private func checkSave() {
        #if DEBUG
        if Demo.on { return }
        #endif
        let saved = UserDefaults.standard.data(forKey: "prefs").flatMap {
            try? JSONDecoder().decode(Prefs.self, from: $0)
        }
        saveProblem = saved != app.prefs
    }
}

/// The sound previews or the settings for one alarm.
private enum AlarmPanel: Hashable, Identifiable {
    case hear, alarm(AlarmType)
    var id: Self { self }
}

extension AlarmType {
    var alarmTitle: String {
        switch self {
        case .urgentLow: S("alarms_urgent")
        case .low: S("alarms_low")
        case .goingLow: S("alarms_going_low")
        case .high: S("alarms_high")
        case .signalLoss: S("alarms_signal")
        case .fallingFast: S("alarms_falling_fast")
        case .risingFast: S("alarms_rising_fast")
        }
    }

    var alarmTint: Color {
        switch self {
        case .urgentLow, .low, .goingLow, .fallingFast: Look.red
        case .high, .risingFast: Look.amber
        case .signalLoss: Look.sub
        }
    }

    var enabledSetting: WritableKeyPath<AlarmSettings, Bool>? {
        switch self {
        case .urgentLow: nil
        case .low: \.lowEnabled
        case .goingLow: \.goingLowEnabled
        case .high: \.highEnabled
        case .signalLoss: \.signalLossEnabled
        case .fallingFast: \.fastFallEnabled
        case .risingFast: \.fastRiseEnabled
        }
    }
}

private extension SoundPack {
    var alarmPackTitle: String { S("pack_\(rawValue.lowercased())") }
}

private extension SoundPack.Role {
    var alarmSoundTitle: String {
        switch self {
        case .urgent: S("alarms_urgent")
        case .low: S("alarms_low")
        case .going_low: S("alarms_going_low")
        case .high: S("alarms_high")
        case .no_readings: S("alarms_signal")
        case .reminder: t("Reminder", "تذكير", "تذكير")
        }
    }
}

private extension Feel {
    var alarmFeelTitle: String { S("haptic_\(rawValue.lowercased())") }
}
