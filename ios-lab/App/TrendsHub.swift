import SukoonCore
import SwiftUI

/// Trends: everything that looks back, behind one strip, as on Android.
struct TrendsHub: View {
    @EnvironmentObject private var app: AppModel
    @Namespace private var strips

    var body: some View {
        VStack(spacing: 0) {
            strip
            ZStack { // one over the other while they fade across
                switch app.trends {
                case .graph: TrendsView()
                case .logbook: LogbookView()
                case .insights: InsightsView()
                case .report: ReportView()
                case .ask: AskView()
                }
            }
        }
        .background(Look.paper).toolbar(.hidden, for: .navigationBar)
    }

    private var strip: some View {
        HStack(spacing: 0) {
            part(.graph, S("graph_title"))
            part(.logbook, S("logbook_title"))
            part(.insights, S("insights_tab"))
            part(.report, S("report_tab"))
            part(.ask, S("ask_tab"), icon: "ic_sparkle")
        }
        .padding(3).background(Look.sand, in: .capsule).padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 2)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func part(_ me: TrendsPart, _ name: String, icon: String? = nil) -> some View {
        Button { withAnimation(Motion.option) { app.trends = me } } label: {
            HStack(spacing: 3) { if let icon { Icon(icon, 14) }; Text(name).lineLimit(1).minimumScaleFactor(0.7) }
                .font(.footnote.weight(.semibold)).padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(app.trends == me ? Look.ink : Look.sub).background { if app.trends == me { if Motion.reduced { Capsule().fill(Look.card) } else { Capsule().fill(Look.card).matchedGeometryEffect(id: "part", in: strips) } } }.contentShape(.capsule)
        }
        .buttonStyle(.plain).accessibilityAddTraits(app.trends == me ? .isSelected : [])
    }
}
