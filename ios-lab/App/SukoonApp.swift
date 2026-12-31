import SukoonCore
import SwiftUI

@main
struct SukoonApp: App {
    @StateObject private var app = AppModel.shared
    @AppStorage("lang") private var lang = ""
    @Environment(\.scenePhase) private var phase

    /// Also when iOS starts the app in the background: this hands a kept Bluetooth connection back to the alarm lab.
    init() { LabDoor.wake() }

    var body: some Scene {
        WindowGroup {
            Group {
                if app.signedIn == false, app.source == .cloud { SignInView() }
                else if app.signedIn == nil, app.source == .cloud { Look.paper.ignoresSafeArea() }
                else { Tabs() }
            }
            .environmentObject(app)
            .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
            .environment(\.locale, Locale(identifier: arabic ? "ar_EG" : "en_GB"))
            .id(lang) // every word is chosen while drawing, so a new language draws everything again
            .fullScreenCover(isPresented: $app.urgentOnScreen) {
                UrgentView().environmentObject(app).environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight).interactiveDismissDisabled()
            }
            .task(id: phase) { if phase == .active { await app.watch() } }
        }
    }
}

struct Tabs: View {
    private enum Tab: String, CaseIterable { case now, logbook, trends, you }
    @EnvironmentObject private var app: AppModel
    @State private var tab = Tab.now
    @State private var path: [Place] = []
    @State private var adding = false
    @State private var changing: LogEntry? // GitHub's picture of it

    var body: some View {
        ZStack(alignment: .bottom) {
            switch tab {
            case .now: NavigationStack { NowView() }
            case .logbook: NavigationStack { LogbookView() }
            case .trends: NavigationStack { TrendsView() }
            case .you:
                NavigationStack(path: $path) {
                    YouView().navigationDestination(for: Place.self) { place in
                        switch place {
                        case .alarms: AlarmsView()
                        case .sensor: SensorView()
                        case .people: PeopleView()
                        case .sensorTest: SensorTestView().environment(\.layoutDirection, .leftToRight)
                        case .log: ConnectionLogView()
                        }
                    }
                }
            }
            if tab != .you || path.isEmpty { bar }
        }
        .tint(Look.green)
        .sheet(isPresented: $adding) { AddView().environmentObject(app).environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight) }
        #if DEBUG
        .sheet(item: $changing) { AddView(changing: $0).environmentObject(app) }
        .onAppear(perform: open)
        #endif
    }

    private var bar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 0) {
                button(.now, "drop", t("Now", "دلوقتي", "الآن"))
                button(.logbook, "book.closed", t("Logbook", "السجل"))
                button(.trends, "chart.line.uptrend.xyaxis", t("Trends", "الاتجاهات"))
                button(.you, "person", t("You", "حسابي"))
            }
            .padding(4).glassEffect(.regular, in: .capsule)
            Button { adding = true } label: { Image(systemName: "plus").font(.title2.weight(.semibold)).foregroundStyle(.white).frame(width: 62, height: 62).background(Look.plusFill, in: .circle) }
                .disabled(app.logbookBroken).accessibilityLabel(t("Add meal, insulin or finger-prick", "سجّل وجبة أو أنسولين أو قياس صباع", "أضف وجبة أو أنسولين أو وخز إصبع"))
        }
        .buttonStyle(.plain).padding(.horizontal, 21).padding(.bottom, 4)
        .dynamicTypeSize(...DynamicTypeSize.xLarge) // the bar keeps its size, like Apple's own
    }

    private func button(_ me: Tab, _ icon: String, _ name: String) -> some View {
        Button { tab = me } label: {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 21)).frame(height: 25)
                Text(name).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(tab == me ? Look.green : Look.ink).frame(maxWidth: .infinity).frame(height: 54)
            .background(tab == me ? Look.green.opacity(0.13) : .clear, in: .capsule).contentShape(.capsule)
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(tab == me ? [.isButton, .isSelected] : .isButton)
    }

    #if DEBUG
    private func open() {
        guard Demo.on else { return }
        tab = Tab(rawValue: Demo.screen) ?? (["alarms", "sensor", "people"].contains(Demo.screen) ? .you : .now)
        switch Demo.screen {
        case "alarms": path = [.alarms]
        case "sensor": path = [.sensor]
        case "people": path = [.people]
        case "add": adding = true
        case "change": changing = app.entries.first { $0.kind == .insulin }
        default: break
        }
    }
    #endif
}
