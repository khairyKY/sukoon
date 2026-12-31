import ActivityKit
import SwiftUI
import WidgetKit

/// The reading on the Lock Screen and in the Dynamic Island.
struct LiveWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LiveGlucose.self) { context in
            HStack {
                LiveState(context: context)
                Spacer()
                LiveNumber(context: context, size: 44)
            }
            .padding(20)
            .activityBackgroundTint(Color(red: 0.09, green: 0.13, blue: 0.11))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { LiveState(context: context).padding(.leading, 6) }
                DynamicIslandExpandedRegion(.trailing) { LiveNumber(context: context, size: 38).padding(.trailing, 6) }
            } compactLeading: {
                Image(systemName: context.isStale ? "wifi.slash" : "drop.fill").foregroundStyle(tone(context))
            } compactTrailing: {
                LiveNumber(context: context, size: 16)
            } minimal: {
                LiveNumber(context: context, size: 13, arrow: false)
            }
            .keylineTint(tone(context))
        }
    }
}

private func tone(_ context: ActivityViewContext<LiveGlucose>) -> Color { context.isStale ? .gray : context.state.tone.color }

private struct LiveState: View {
    let context: ActivityViewContext<LiveGlucose>
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(context.isStale ? context.state.old : context.state.state).font(.headline).foregroundStyle(tone(context))
            Text(context.state.at, style: .time).font(.subheadline).foregroundStyle(.white.opacity(0.7))
        }
        .accessibilityElement(children: .combine)
    }
}

/// An old number is never shown as current: dashes, as in the widgets.
private struct LiveNumber: View {
    let context: ActivityViewContext<LiveGlucose>
    let size: CGFloat
    var arrow = true
    var body: some View {
        HStack(spacing: size * 0.12) {
            Text(verbatim: context.isStale ? "–" : "\(context.state.value)")
            if arrow, !context.isStale, let symbol = context.state.arrow { Image(systemName: symbol).font(.system(size: size * 0.6, weight: .bold)) }
        }
        .font(.system(size: size, weight: .semibold, design: .rounded)).monospacedDigit()
        .foregroundStyle(tone(context)).environment(\.layoutDirection, .leftToRight)
    }
}
