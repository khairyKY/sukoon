import SukoonCore
import SwiftUI

struct ConnectionLogView: View {
    @ObservedObject private var log = LabLog.shared
    var body: some View {
        List {
            if log.lines.isEmpty { Text(t("Nothing yet", "لسه مفيش حاجة", "لا شيء بعد")) }
            ForEach(Array(log.lines.enumerated()), id: \.offset) { Text($0.element).font(.caption.monospaced()) }.listRowBackground(Look.card)
        }
        .scrollContentBackground(.hidden).background(Look.paper)
        .environment(\.layoutDirection, .leftToRight).navigationTitle(t("Connection log", "سجل الاتصال"))
    }
}
