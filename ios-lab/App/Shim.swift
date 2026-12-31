import SukoonCore
import SwiftUI
typealias AddSheet = AddView
struct EntryView: View {
    var entry: LogEntry?
    init(_ kind: LogEntry.Kind) {}
    init(changing: LogEntry) { entry = changing }
    init(insulinFor: LogEntry) {}
    var body: some View { AddView(changing: entry) }
}
struct MealView: View { let id: UUID; var body: some View { EmptyView() } }
