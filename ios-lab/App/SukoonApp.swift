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
    init() { LabDoor.wake(); SoundingWindow.shared.start() }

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

/// `plus` is the add button: never where you are.
enum AppTab: String { case now, trends, you, plus }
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

/// Apple's own glass bar: content runs under it, and it shrinks while you scroll down a long page (from about two screens; Apple's rule). Add sits beside it, where Apple puts Search.
struct Tabs: View {
    @EnvironmentObject private var app: AppModel
    @Namespace private var zoom

    /// The bar is UIKit's: it follows the iPhone's language, not the one chosen in Sukoon, unless told.
    init() { UITabBar.appearance().semanticContentAttribute = arabic ? .forceRightToLeft : .forceLeftToRight }

    var body: some View {
        TabView(selection: Binding(get: { app.tab }, set: pick)) {
            Tab(value: AppTab.now) { NavigationStack { NowView() } } label: { name(.now, "ic_nav_now", S("home_nav_now")) }
            Tab(value: AppTab.trends) { NavigationStack { TrendsHub() } } label: { name(.trends, "ic_nav_trends", S("home_nav_trends")) }
            Tab(value: AppTab.you) {
                NavigationStack(path: $app.path) {
                    YouView().navigationDestination(for: Place.self) { PlaceView(place: $0).navigationTransition(.zoom(sourceID: $0, in: zoom), if: $0.hasCard) }
                }
                .environment(\.zoom, zoom)
            } label: { name(.you, "ic_nav_you", S("home_nav_you")) }
            if app.own, !app.logbookBroken {
                Tab(value: AppTab.plus, role: .search) { Look.paper.ignoresSafeArea() } label: { Label(S("logbook_add_entry"), systemImage: "plus") }
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .overlay(alignment: .bottom) {
            if let undo = app.undo { UndoBar(undo: undo).padding(.bottom, 62).transition(Motion.reduced ? .opacity : .move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(Motion.option, value: app.undo)
        .contentTransition(.identity)
        .tint(Look.green)
        .sheet(isPresented: Binding(get: { app.sheet != nil }, set: { if !$0 { app.sheet = nil } })) {
            SheetSteps().environmentObject(app).environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
        }
    }

    /// Add is a button, not a place: the tab you're on stays.
    private func pick(_ tab: AppTab) {
        guard tab == .plus else { app.tab = tab; return }
        app.sheet = .choose
    }

    private func name(_ tab: AppTab, _ icon: String, _ words: String) -> some View { Label(words, image: app.tab == tab ? icon + "_on" : icon) }
}
private extension View {
    @ViewBuilder func navigationTransition(_ zoom: some NavigationTransition, if on: Bool) -> some View { if on { navigationTransition(zoom) } else { self } }
}
private extension Place {
    /// Has a card of its own under You; the rest are rows, and slide.
    var hasCard: Bool {
        switch self {
        case .sensor, .alarms, .people, .insulin, .reminders, .meter, .supplies, .clinic, .goals, .apps, .backup, .appearance, .help: true
        case .guide(let topic): topic.isEmpty
        default: false
        }
    }
}

/// One sheet whose pages follow each other: Add, then the meal, then its insulin. It never falls and rises in between.
private struct SheetSteps: View {
    @EnvironmentObject private var app: AppModel
    @State private var shown = AppModel.shared.sheet // kept while the sheet slides away

    var body: some View {
        ZStack { if let shown { page(shown).id(shown).transition(Motion.next) } }
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.paper).contentTransition(.identity)
            .onChange(of: app.sheet) { _, new in if let new { withAnimation(Motion.step) { shown = new } } }
    }

    @ViewBuilder private func page(_ sheet: AppSheet) -> some View {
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
}

struct UndoBar: View {
    @EnvironmentObject private var app: AppModel
    let undo: Undo
    @State private var shown = false
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill").symbolEffect(.bounce, value: shown && !Motion.reduced).accessibilityHidden(true)
            Text(undo.text).font(.subheadline.weight(.semibold)).lineLimit(2)
            Button(S("entry_undo")) { app.takeBack(undo) }.font(.subheadline.bold()).frame(minHeight: 44)
        }
        .foregroundStyle(.white).padding(.horizontal, 20).background(Look.greenFill, in: .capsule).padding(.horizontal, 20)
        .onAppear { shown = true }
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
