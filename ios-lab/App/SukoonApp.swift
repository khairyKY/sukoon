import SukoonCore
import SwiftUI

@main
struct SukoonApp: App {
    @StateObject private var app = AppModel.shared
    @AppStorage("lang") private var lang = ""
    @Environment(\.scenePhase) private var phase
    /// The first start goes on after the sign-in in the middle of it. Someone already signed in never sees it.
    @State private var starting = false

    /// Also when iOS starts the app in the background: this hands a kept Bluetooth connection back to the alarm lab.
    init() { LabDoor.wake() }

    var body: some Scene {
        WindowGroup {
            Group {
                if app.signedIn == nil, app.source == .cloud { Look.paper.ignoresSafeArea() }
                else if app.source == .cloud, !app.prefs.onboarded, starting || app.signedIn == false { Onboarding().onAppear { starting = true } }
                else if app.signedIn == false, app.source == .cloud { SignInView() }
                else { Tabs() }
            }
            .environmentObject(app)
            .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
            .environment(\.locale, wordsLocale)
            .id(lang) // every word is chosen while drawing, so a new language draws everything again
            .fullScreenCover(isPresented: $app.urgentOnScreen) {
                UrgentView().environmentObject(app).environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight).interactiveDismissDisabled()
            }
            .task(id: phase) { if phase == .active { await app.watch() } }
            // iOS's own parts (text boxes, its permission questions) follow this from the next start on.
            .onChange(of: lang, initial: true) { if !lang.isEmpty { UserDefaults.standard.set([arabic ? "ar" : "en"], forKey: "AppleLanguages") } }
        }
        .backgroundTask(.appRefresh(ClosedLook.id)) { await AppModel.shared.lookWhileClosed() }
    }
}

enum AppTab: String { case now, trends, you }
enum TrendsPart: String, CaseIterable { case graph, logbook, insights, report, ask }

/// Every page under You.
enum Place: Hashable {
    case sensor, alarms, people, insulin, reminders, meter, supplies, clinic, goals, apps, backup, appearance, widgets, help, profile, lock, health, sensorTest, log, dose, learning
    case guide(String)

    static func named(_ name: String) -> Place? {
        if name.hasPrefix("guide") { return .guide(String(name.dropFirst(6))) }
        let all: [Place] = [.sensor, .alarms, .people, .insulin, .reminders, .meter, .supplies, .clinic, .goals, .apps, .backup, .appearance, .widgets, .help, .profile, .lock, .health, .log, .dose, .learning]
        return all.first { "\($0)" == name }
    }
}

/// What can lie over the tabs.
enum AppSheet: Identifiable, Hashable {
    case choose, today, arrange, stats, say
    case add(LogEntry.Kind), again(LogEntry), change(LogEntry), meal(LogEntry)
    /// Insulin for a meal already in the logbook.
    case insulinFor(LogEntry)
    /// Ate more than planned: what would cover the rest, filled in to check.
    case topUp(LogEntry, Double)
    /// A meal that no longer fits its insulin.
    case mealChanged(LogEntry, planned: Double)
    var id: Self { self }
}

/// Said at the foot of the screen for a few seconds after a save.
struct Undo: Equatable {
    let id = UUID()
    let text: String
    let entries: [UUID]
}

struct Tabs: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        ZStack(alignment: .bottom) {
            switch app.tab {
            case .now: NavigationStack { NowView() }
            case .trends: NavigationStack { TrendsHub() }
            case .you: NavigationStack(path: $app.path) { YouView().navigationDestination(for: Place.self) { PlaceView(place: $0) } }
            }
            if app.tab != .you || app.path.isEmpty { bar }
            if let undo = app.undo { UndoBar(undo: undo).padding(.bottom, 82).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(.snappy, value: app.undo)
        .tint(Look.green)
        .sheet(item: $app.sheet) { sheet in
            Group {
                switch sheet {
                case .choose: AddSheet()
                case .say: SayView()
                case .today: TodaySheet()
                case .arrange: ArrangeSheet()
                case .stats: StatsSheet()
                case .add(let kind): EntryView(kind)
                case .change(let entry): EntryView(changing: entry)
                case .again(let entry): EntryView(again: entry)
                case .insulinFor(let meal): EntryView(insulinFor: meal)
                case .meal(let entry): MealView(id: entry.id)
                case .topUp(let meal, let units): EntryView(insulinFor: meal, units: units)
                case .mealChanged(let meal, let planned): MealChangedView(meal: meal, planned: planned)
                }
            }
            .environmentObject(app).environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
        }
    }

    private var bar: some View {
        HStack(spacing: 0) {
            button(.now, "ic_nav_now", "ic_nav_now_on", S("home_nav_now"))
            button(.trends, "ic_nav_trends", "ic_nav_trends_on", S("home_nav_trends"))
            button(.you, "ic_nav_you", "ic_nav_you_on", S("home_nav_you"))
        }
        .padding(4).frame(width: 290).glassEffect(.regular, in: .capsule)
        .buttonStyle(.plain).padding(.bottom, 4)
        .dynamicTypeSize(...DynamicTypeSize.xLarge) // the bar keeps its size, like Apple's own
    }

    private func button(_ me: AppTab, _ icon: String, _ on: String, _ name: String) -> some View {
        Button { app.tab = me } label: {
            VStack(spacing: 2) {
                Image(app.tab == me ? on : icon).resizable().scaledToFit().frame(width: 24, height: 24)
                Text(name).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(app.tab == me ? Look.green : Look.ink).frame(maxWidth: .infinity).frame(height: 54)
            .background(app.tab == me ? Look.green.opacity(0.13) : .clear, in: .capsule).contentShape(.capsule)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityAddTraits(app.tab == me ? [.isButton, .isSelected] : .isButton)
    }
}

struct UndoBar: View {
    @EnvironmentObject private var app: AppModel
    let undo: Undo
    var body: some View {
        HStack(spacing: 14) {
            Text(undo.text).font(.subheadline.weight(.semibold)).lineLimit(2)
            Button(S("entry_undo")) { app.takeBack(undo) }.font(.subheadline.bold()).frame(minHeight: 44)
        }
        .foregroundStyle(.white).padding(.horizontal, 20).background(Look.greenFill, in: .capsule).padding(.horizontal, 20)
        .task(id: undo.id) { try? await Task.sleep(for: .seconds(6)); if app.undo == undo { app.undo = nil } }
    }
}

struct PlaceView: View {
    let place: Place
    var body: some View {
        switch place {
        case .alarms: Locked(title: S("you_alarms")) { AlarmsView() }
        case .sensor: SensorView()
        case .people: PeopleView()
        case .sensorTest: SensorTestView().environment(\.layoutDirection, .leftToRight)
        case .log: ConnectionLogView()
        case .goals: GoalsView()
        case .insulin: InsulinView()
        case .dose: Locked(title: S("dose_switch")) { DoseView() }
        case .learning: Locked(title: S("learn_title")) { LearningView() }
        case .reminders: RemindersView()
        case .supplies: SuppliesView()
        case .clinic: ClinicView()
        case .appearance: AppearanceView()
        case .meter: MeterView()
        case .apps: AppsView()
        case .health: HealthView()
        case .backup: BackupView()
        case .widgets: WidgetsView()
        case .help: HelpView()
        case .guide(let topic): GuideView(topic: topic)
        case .profile: ProfileView()
        case .lock: LockView()
        }
    }
}
