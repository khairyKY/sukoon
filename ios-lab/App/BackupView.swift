import Foundation
import SukoonCore
import SwiftUI
import UniformTypeIdentifiers

/// Exports personal data and adds entries from a backup after confirmation.
/// Android's daily backup uses a file in a user-chosen document provider such as
/// Google Drive or Dropbox. There is no A23 backup to list through Sukoon's Supabase REST API.
struct BackupView: View {
    @EnvironmentObject private var app: AppModel
    @AppStorage("backupFilePreparedAt") private var lastFileAt = 0.0
    @State private var days = 30
    @State private var importing = false
    @State private var busy = false
    @State private var pending: Import?
    @State private var template: Backup?
    @State private var backupFile: URL?
    @State private var csvFile: URL?
    @State private var message: String?

    var body: some View {
        Page(title: t("Export & backup", "التصدير والنسخ الاحتياطي", "التصدير والنسخ الاحتياطي"), bar: false) {
            SmallNote(t("The 14-day doctor report (PDF) is in Trends → Report.",
                        "تقرير الدكتور لـ١٤ يوم (PDF) في الاتجاهات ← التقرير.",
                        "تقرير الطبيب لمدة ١٤ يومًا (PDF) في الاتجاهات ← التقرير."))
            if let availability { Notice(availability) }
            exportCard
            backupCard
            SmallNote(t("If you back up this iPhone to iCloud, its Sukoon logbook is included.",
                        "لو بتعمل نسخة احتياطية للآيفون على iCloud، سجل سكون بيتحفظ معاها.",
                        "إذا نسخت هذا الآيفون احتياطيًا إلى iCloud، يُضمّن سجل سكون في النسخة."))
            if let message { Notice(message) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .data, .zip], onCompletion: openFile)
        .sheet(item: $pending, content: confirm)
        .onChange(of: app.me) { resetFiles() }
        .onChange(of: app.source.isMadeUp) { resetFiles() }
        .onChange(of: app.own) { resetFiles() }
        .onChange(of: app.entries) { backupFile = nil; csvFile = nil }
        .onChange(of: days) { csvFile = nil }
    }

    private var exportCard: some View {
        Card(title: t("Your data", "بياناتك", "بياناتك")) {
            VStack(alignment: .leading, spacing: 12) {
                SmallNote(S("export_body"))
                Pills(options: [1, 7, 30, 90, 0].map { ($0, $0 == 0 ? S("export_all") : SP("export_days", $0, $0)) },
                      chosen: $days)
                if let csvFile {
                    ShareLink(item: csvFile) { Pill(S("export_csv"), on: true) }.buttonStyle(.plain)
                } else {
                    Button { prepare(csv: true) } label: {
                        Pill(t("Prepare CSV", "جهّز ملف CSV", "جهّز ملف CSV"), on: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            .disabled(!available || busy)
        }
    }

    private var backupCard: some View {
        Card(title: t("Backup", "النسخ الاحتياطي", "النسخ الاحتياطي")) {
            VStack(alignment: .leading, spacing: 12) {
                Flow {
                    if let backupFile {
                        ShareLink(item: backupFile) {
                            Pill(t("Save a backup", "احفظ نسخة احتياطية", "احفظ نسخة احتياطية"), on: true)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button { prepare(csv: false) } label: {
                            Pill(t("Prepare a backup", "جهّز نسخة احتياطية", "جهّز نسخة احتياطية"), on: true)
                        }
                        .buttonStyle(.plain)
                    }
                    Button {
                        message = nil
                        importing = true
                    } label: { Pill(S("backup_restore")) }
                        .buttonStyle(.plain)
                }
                .disabled(!available || busy)

                SmallNote(lastBackup)
                SmallNote(backupContents)
            }
        }
    }

    private var lastBackup: String {
        guard lastFileAt > 0 else {
            return t("No backup file prepared yet.", "لسه مفيش ملف نسخة احتياطية اتجهّز.", "لم يُجهّز ملف نسخة احتياطية بعد.")
        }
        let at = Date(timeIntervalSince1970: lastFileAt)
        return t("Last backup file prepared \(day(at)), \(time(at))",
                 "آخر ملف نسخة احتياطية اتجهّز \(day(at))، \(time(at))",
                 "آخر ملف نسخة احتياطية جُهّز \(day(at))، \(time(at))")
    }

    private var backupContents: String {
        if template?.hasAndroidTemplate == true {
            return t("This backup includes your readings and logbook in Android format.",
                     "النسخة دي فيها قراياتك وسجلك بصيغة أندرويد.",
                     "تتضمن هذه النسخة قراءاتك وسجلك بصيغة أندرويد.")
        }
        return t("Back up your logbook. To make an Android-format backup, first bring in a backup from your A23.",
                 "احفظ نسخة من سجلك. عشان تعمل نسخة بصيغة أندرويد، دخّل الأول نسخة من الـ A23.",
                 "احفظ نسخة من سجلك. لإنشاء نسخة بصيغة أندرويد، استورد أولًا نسخة من هاتف A23.")
    }

    private var availability: String? {
        if app.source.isMadeUp {
            return t("Sample data. Switch to your own data to export or restore.",
                     "دي بيانات تجريبية. افتح بياناتك عشان تصدّر أو تسترجع.",
                     "هذه بيانات تجريبية. انتقل إلى بياناتك للتصدير أو الاستعادة.")
        }
        if !app.own || app.me == nil {
            return t("Open your own data to export or restore.", "افتح بياناتك عشان تصدّر أو تسترجع.", "افتح بياناتك للتصدير أو الاستعادة.")
        }
        if app.logbookBroken {
            return t("Couldn't read your logbook.", "السجل ما اتقراش.", "تعذّرت قراءة سجلك.")
        }
        return nil
    }

    private var available: Bool { availability == nil }

    private func confirm(_ item: Import) -> some View {
        Sheet(title: S("backup_restore_title")) {
            SmallNote(restoreSummary(item.backup))
            SmallNote(t("Restore adds missing entries to your logbook.",
                        "الاسترجاع بيضيف لسجلك الإدخالات اللي مش موجودة.",
                        "تضيف الاستعادة الإدخالات المفقودة إلى سجلك."))
            Button(S("backup_restore_go")) { restore(item) }.buttonStyle(BigButton())
            Button(S("sensor_cancel")) { pending = nil }
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(Look.green)
        }
    }

    private func restoreSummary(_ backup: Backup) -> String {
        let count = backup.entries.count
        let skipped = backup.droppedRows
        let readings = backup.readings.count
        let entries = t("Logbook entries: \(count).", "إدخالات السجل: \(count).", "إدخالات السجل: \(count).")
        let bad = skipped == 0 ? "" : " " + t("Unreadable rows skipped: \(skipped).",
                                               "سطور ما اتقرتش واتخطيناها: \(skipped).",
                                               "الصفوف المتعذّرة قراءتها التي جرى تجاوزها: \(skipped).")
        let history = readings == 0 ? "" : " " + t("Readings in the file: \(readings). You can include them in a backup.",
                                                    "القرايات في الملف: \(readings). ممكن تضمّها في نسخة احتياطية.",
                                                    "القراءات في الملف: \(readings). يمكنك تضمينها في نسخة احتياطية.")
        return entries + bad + history
    }

    private func openFile(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            if (error as? CocoaError)?.code != .userCancelled { message = readFailure }
        case .success(let file):
            guard available, let owner = app.me else { return }
            busy = true
            Task {
                defer { busy = false }
                do {
                    let backup = try await Task.detached(priority: .userInitiated) {
                        let access = file.startAccessingSecurityScopedResource()
                        defer { if access { file.stopAccessingSecurityScopedResource() } }
                        let data = try Data(contentsOf: file, options: .mappedIfSafe)
                        return try Backup.read(backup: data)
                    }.value
                    guard available, app.me == owner else { return }
                    pending = Import(owner: owner, backup: backup)
                } catch {
                    guard available, app.me == owner else { return }
                    if case Backup.Problem.notBackup = error { message = S("backup_not_one") }
                    else if error is DecodingError || error is Logbook.Problem { message = S("backup_not_one") }
                    else { message = readFailure }
                }
            }
        }
    }

    private func restore(_ item: Import) {
        pending = nil
        guard available, app.me == item.owner else { return }
        let existing = Set(app.mine.map(\.id))
        let additions = item.backup.entries.filter { !existing.contains($0.id) }
        if !additions.isEmpty, !app.log(additions) {
            message = t("Couldn't restore your logbook.", "ما قدرناش نسترجع سجلك.", "تعذّرت استعادة سجلك.")
            return
        }
        if item.backup.hasAndroidTemplate {
            template = item.backup
            backupFile = nil
        }
        let count = additions.count
        message = t("Entries added: \(count).", "إدخالات اتضافت: \(count).", "الإدخالات المضافة: \(count).")
    }

    private func prepare(csv: Bool) {
        guard available, !busy, let owner = app.me else { return }
        let entries = app.mine
        let now = app.now
        let selected = days
        let template = self.template
        let since = csv && selected > 0 ? now.addingTimeInterval(-Double(selected) * 86_400) : nil
        message = t("Preparing the file…", "بنجهّز الملف…", "جارٍ تجهيز الملف…")
        busy = true

        Task {
            defer { busy = false }
            do {
                let readings = if csv || template != nil {
                    try await BackupFiles.readings(owner: owner, since: since, through: now)
                } else { [Reading]() }
                let file = try await Task.detached(priority: .userInitiated) {
                    try BackupFiles.write(csv: csv, entries: entries, readings: readings, since: since, template: template)
                }.value
                guard available, app.me == owner else { return }
                guard app.mine == entries, !csv || days == selected else {
                    message = t("Your selection or logbook changed. Prepare the file again.",
                                "اختيارك أو سجلك اتغيّر. جهّز الملف تاني.",
                                "تغيّر اختيارك أو سجلك. جهّز الملف مرة أخرى.")
                    return
                }
                if csv { csvFile = file }
                else { backupFile = file; lastFileAt = Date().timeIntervalSince1970 }
                message = nil
            } catch {
                guard available, app.me == owner else { return }
                let detail = t("The file couldn't be prepared.", "الملف ما اتجهّزش.", "تعذّر تجهيز الملف.")
                if error is Logbook.Problem, entries.isEmpty {
                    message = t("Your logbook is empty.", "سجلك فاضي.", "سجلك فارغ.")
                } else {
                    message = csv ? S("export_failed", detail) : S("backup_failed", detail)
                }
            }
        }
    }

    private var readFailure: String {
        t("Couldn't read this backup.", "النسخة دي ما اتقرتش.", "تعذّرت قراءة هذه النسخة.")
    }

    private func resetFiles() {
        pending = nil
        template = nil
        backupFile = nil
        csvFile = nil
        message = nil
    }

    /// The backup under review and the account it was opened for.
    private struct Import: Identifiable {
        let id = UUID()
        let owner: UUID
        let backup: Backup
    }
}

/// Prepares files for the share sheet and fetches only the signed-in account's readings.
private enum BackupFiles {
    /// The timestamp used for paging, including rows the glucose parser might skip.
    private struct Cursor: Decodable { let ts: String }

    static func readings(owner: UUID, since: Date?, through end: Date) async throws -> [Reading] {
        let clock = ISO8601DateFormatter()
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let upper = clock.string(from: end)
        let lower = since.map { clock.string(from: $0) }
        var cursor: String?
        var readings: [Reading] = []
        while true {
            try Task.checkCancellation()
            guard await Cloud.shared.user == owner else { throw Cloud.Problem.signedOut }
            var query = [
                URLQueryItem(name: "user_id", value: "eq.\(owner.uuidString.lowercased())"),
                URLQueryItem(name: "ts", value: "lte.\(upper)"),
                URLQueryItem(name: "order", value: "ts.asc"),
                URLQueryItem(name: "limit", value: "1000")
            ]
            if let cursor { query.append(URLQueryItem(name: "ts", value: "gt.\(cursor)")) }
            else if let lower { query.append(URLQueryItem(name: "ts", value: "gte.\(lower)")) }
            var url = URLComponents()
            url.queryItems = query
            guard let encoded = url.percentEncodedQuery else { throw URLError(.badURL) }
            let path = encoded.replacingOccurrences(of: "+", with: "%2B")
            let data = try await Cloud.shared.rest("readings?" + path)
            guard await Cloud.shared.user == owner else { throw Cloud.Problem.signedOut }
            let rows = try JSONDecoder().decode([Cursor].self, from: data)
            guard let next = rows.last?.ts else { return readings }
            let page = try CloudFeed.parse(data)
            guard next != cursor else { throw URLError(.cannotParseResponse) }
            readings.append(contentsOf: page)
            cursor = next
        }
    }

    static func write(csv: Bool, entries: [LogEntry], readings: [Reading], since: Date?, template: Backup?) throws -> URL {
        let data: Data
        let name: String
        if csv {
            let events = since.map { start in entries.filter { $0.at >= start } } ?? entries
            data = Data(CsvExport.build(readings: readings, events: events).utf8)
            name = "sukoon.csv"
        } else if let template {
            let byTime = Dictionary((template.readings + readings).map { ($0.at, $0) }, uniquingKeysWith: { _, current in current })
            data = try Backup.writeAndroid(entries: entries, readings: byTime.values.sorted { $0.at < $1.at }, using: template)
            name = "sukoon-backup.zip"
        } else {
            data = try Backup.writeLogbook(entries)
            name = "sukoon-logbook.json"
        }

        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = folder.appendingPathComponent(name)
        do { try data.write(to: file, options: [.atomic, .completeFileProtection]) }
        catch {
            try? files.removeItem(at: folder)
            throw error
        }
        return file
    }
}
