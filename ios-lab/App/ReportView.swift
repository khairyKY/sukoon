import SukoonCore
import SwiftUI
import UIKit

/// The ambulatory glucose profile for the person selected in Trends.
struct ReportView: View {
    @EnvironmentObject private var app: AppModel
    private var locale: Locale { wordsLocale }
    @AppStorage("reportName") private var name = ""
    @State private var days = 14
    @State private var loaded: Load?
    @State private var making = false
    @State private var pdf: URL?
    @State private var sharing = false
    @State private var shareProblem: String?

    /// The period and whose readings belong in it.
    private struct Selection: Equatable {
        let days: Int
        let account: UUID?
        let person: UUID?
        let source: Source
    }

    /// A change in the feed can refresh the same selection.
    private struct Request: Equatable {
        let selection: Selection
        let latest: Date?
        let ready: Bool
        let offline: Bool
    }

    /// A completed read, including an empty period or a read failure.
    private struct Load {
        let selection: Selection
        var report: AgpReport?
        var failed = false
    }

    var body: some View {
        let request = Request(selection: selection, latest: app.feed.readings.last?.at,
                              ready: app.loaded, offline: app.offline)
        Page(title: S("report_tab")) {
            if app.source.isMadeUp {
                Notice(ReportDetails.sampleLabel, fill: Look.sampleFill, ink: .white)
            } else if !app.own, let person = app.person {
                Notice(person.name)
            }
            Chips(options: [7, 14, 30, 90].map { ($0, SP("report_days", $0, $0)) }, chosen: $days)
            if let shareProblem {
                Notice(shareProblem, fill: Look.notice, ink: Look.noticeInk)
            }
            if let loaded, loaded.selection == request.selection {
                if loaded.failed {
                    Notice(t("Couldn't load the readings.", "مقدرناش نحمّل القرايات.", "تعذّر تحميل القراءات."),
                           fill: Look.notice, ink: Look.noticeInk)
                } else if let report = loaded.report {
                    reportContent(ReportDetails(report: report, locale: locale))
                } else {
                    SmallNote(S("report_no_data"))
                }
            } else {
                SmallNote(S("report_loading"))
            }
        }
        .task(id: request) { await load(request) }
        .sheet(isPresented: $sharing, onDismiss: removePDF) {
            if let pdf {
                ReportShareSheet(file: pdf) { failed in
                    guard self.pdf == pdf else { return }
                    if failed {
                        shareProblem = t("Couldn't share the PDF.", "مقدرناش نشارك الـ PDF.", "تعذّرت مشاركة ملف PDF.")
                    }
                    sharing = false
                }
            }
        }
    }

    private var selection: Selection {
        Selection(days: days, account: app.me, person: app.person?.id, source: app.source)
    }

    private func load(_ request: Request) async {
        let wanted = request.selection
        if wanted.source == .cloud, wanted.person == nil, !request.ready, !request.offline { return }
        do {
            let readings = try await app.readings(days: wanted.days)
            guard !Task.isCancelled, wanted == selection else { return }
            if wanted.source == .cloud, wanted.person == nil, request.offline {
                loaded = Load(selection: wanted, failed: true)
                return
            }
            let now = app.now
            let period = wanted.days
            let report = await Task.detached(priority: .userInitiated) {
                Agp.build(readings, now: now, days: period)
            }.value
            guard !Task.isCancelled, wanted == selection else { return }
            loaded = Load(selection: wanted, report: report)
        } catch {
            guard !Task.isCancelled, wanted == selection else { return }
            loaded = Load(selection: wanted, failed: true)
        }
    }

    @ViewBuilder
    private func reportContent(_ details: ReportDetails) -> some View {
        let report = details.report
        SmallNote(S("report_subtitle", day(report.from), day(report.to)))
        metrics(details)
        rangeCard(details.ranges)
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text(S("report_profile")).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ReportChart(profile: report.profile, locale: locale)
                SmallNote(S("report_legend"))
            }
        }
        if app.own, !app.source.isMadeUp {
            Card {
                TextField(t("Name (optional)", "الاسم (اختياري)", "الاسم (اختياري)"), text: $name)
                    .textContentType(.name)
                    .font(.body)
                    .frame(minHeight: 44)
            }
        }
        Button {
            makePDF(details)
        } label: {
            HStack(spacing: 8) {
                Icon("ic_doc", 18)
                Text(S(making ? "report_making" : "report_share"))
            }
        }
        .buttonStyle(BigButton())
        .disabled(making || sharing)
        SmallNote(S("report_note"))
    }

    private func metrics(_ details: ReportDetails) -> some View {
        let values = details.metrics
        return Rows {
            ForEach(values.indices, id: \.self) { index in
                let metric = values[index]
                Row(title: metric.label) {
                    Text(metric.value)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Look.ink)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func rangeCard(_ ranges: [ReportRange]) -> some View {
        Card(title: S("report_tir")) {
            VStack(alignment: .leading, spacing: 10) {
                GeometryReader { geometry in
                    HStack(spacing: 0) {
                        ForEach(ranges.indices, id: \.self) { index in
                            let range = ranges[index]
                            range.color.frame(width: geometry.size.width * CGFloat(range.share / 100))
                        }
                    }
                }
                .frame(height: 14)
                .clipShape(.capsule)
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityHidden(true)
                Flow {
                    ForEach(ranges.indices, id: \.self) { index in
                        let range = ranges[index]
                        Tag("\(range.label) · \(range.percent)", fill: range.color.opacity(0.13), ink: Look.ink)
                    }
                }
            }
        }
    }

    private func makePDF(_ details: ReportDetails) {
        let wanted = selection
        let sample = wanted.source.isMadeUp
        let reportName = sample ? "" : app.own ? name : app.person?.name ?? ""
        let generated = app.now
        shareProblem = nil
        making = true
        Task { @MainActor in
            await Task.yield()
            defer { making = false }
            guard wanted == selection else { return }
            do {
                pdf = try ReportPDF.write(details, name: reportName, generated: generated, sample: sample)
                sharing = true
            } catch {
                let reason = t("Couldn't save the file.", "مقدرناش نحفظ الملف.", "تعذّر حفظ الملف.")
                shareProblem = S("toast_report_failed", reason)
            }
        }
    }

    private func removePDF() {
        guard let pdf else { return }
        self.pdf = nil
        do {
            try FileManager.default.removeItem(at: pdf)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        } catch {
            shareProblem = t("Couldn't remove the temporary PDF.", "مقدرناش نمسح الـ PDF المؤقت.", "تعذّر حذف ملف PDF المؤقت.")
        }
    }
}

/// The same glucose metrics and range order on screen and on paper.
private struct ReportDetails {
    let report: AgpReport
    let locale: Locale

    static var sampleLabel: String {
        t("Sample data. Not your glucose.", "بيانات تجريبية. دي مش قرايات سكرك.", "بيانات تجريبية. ليست قراءات سكرك.")
    }

    var metrics: [(label: String, value: String)] {
        let gmi = String(format: "%.1f", locale: locale, report.summary.gmiPercent)
        return [
            (S("report_active"), S("report_active_value", report.activePercent, report.daysWithData)),
            (S("report_mean"), S("report_mean_value", report.summary.meanMgDl)),
            (S("report_gmi"), S("report_gmi_value", gmi)),
            (S("report_cv"), S("report_cv_value", report.cvPercent))
        ]
    }

    var ranges: [ReportRange] {
        let summary = report.summary
        let under = t("Under 54", "أقل من ٥٤", "أقل من ٥٤")
        let over = t("Over 250", "أكتر من ٢٥٠", "أكثر من ٢٥٠")
        return [
            ReportRange(label: under, shortLabel: "<54", share: summary.veryLow, color: Look.redFill, locale: locale),
            ReportRange(label: "54–69", shortLabel: "54–69", share: summary.low, color: Look.redFill.opacity(0.72), locale: locale),
            ReportRange(label: "70–180", shortLabel: "70–180", share: summary.inRange, color: Look.rangeFill, locale: locale),
            ReportRange(label: "181–250", shortLabel: "181–250", share: summary.high, color: Look.amberFill, locale: locale),
            ReportRange(label: over, shortLabel: ">250", share: summary.veryHigh, color: Look.amber, locale: locale)
        ]
    }
}

/// One of the five clinical glucose ranges.
private struct ReportRange {
    let label: String
    let shortLabel: String
    let share: Double
    let color: Color
    let locale: Locale

    var percent: String {
        let belowOne = share > 0 && share < 0.5
        let value = belowOne ? 1 : Int(share.rounded())
        let text = String(format: "%d%%", locale: locale, value)
        return belowOne ? "<" + text : text
    }
}

/// The on-screen percentile chart with a left-to-right clock axis.
private struct ReportChart: View {
    let profile: [AgpPoint?]
    let locale: Locale

    var body: some View {
        Canvas { context, size in
            let limit = CGSize(width: size.width, height: size.height)
            let clock = context.resolve(axisText("00:00")).measure(in: limit)
            let side = context.resolve(axisText("000")).measure(in: limit).width
            let plot = ReportPlot(area: CGRect(origin: .zero, size: size), clock: clock,
                                  sideWidth: side, locale: locale)
            plot.draw(profile, median: Look.ink, grid: Look.ink.opacity(0.10)) { path, color, width in
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineJoin: .round))
            } fill: { path, color in
                context.fill(path, with: .color(color))
            } label: { text, point in
                context.draw(axisText(text), at: point, anchor: .leading)
            }
        }
        .frame(height: 240)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityLabel(S("report_profile"))
    }

    private func axisText(_ text: String) -> Text {
        Text(verbatim: text).font(.footnote.monospacedDigit()).foregroundColor(Look.sub)
    }
}

/// Shared plot geometry for the two percentile bands and the median.
private struct ReportPlot {
    let area: CGRect
    let clock: CGSize
    let sideWidth: CGFloat
    let locale: Locale

    func draw(_ profile: [AgpPoint?], median: Color, grid: Color,
              stroke: (Path, Color, CGFloat) -> Void, fill: (Path, Color) -> Void,
              label: (String, CGPoint) -> Void) {
        let left = area.minX + sideWidth + 4
        let top = area.minY + clock.height
        let bottom = area.maxY - 1.8 * clock.height
        let width = area.maxX - left
        guard width >= clock.width, bottom > top else { return }

        func x(_ minute: Int) -> CGFloat { left + width * CGFloat(minute) / 1440 }
        func y(_ glucose: Int) -> CGFloat {
            let value = min(max(glucose, 40), 350)
            return bottom - (bottom - top) * CGFloat(value - 40) / 310
        }
        func guide(_ start: CGPoint, _ end: CGPoint, _ color: Color, _ weight: CGFloat) {
            var path = Path()
            path.move(to: start)
            path.addLine(to: end)
            stroke(path, color, weight)
        }

        for level in [54, 70, 180, 250] {
            let target = level == 70 || level == 180
            let height = y(level)
            guide(CGPoint(x: left, y: height), CGPoint(x: area.maxX, y: height),
                  target ? Look.range : grid, target ? 1.5 : 1)
            let nearest = level == 54 ? 70 : 180
            if target || abs(height - y(nearest)) >= clock.height * 1.1 {
                let text = String(format: "%d", locale: locale, level)
                label(text, CGPoint(x: area.minX, y: height))
            }
        }

        let step = width / 8 >= clock.width * 1.6 ? 3 : 6
        for hour in stride(from: 0, through: 24, by: 3) {
            let tick = x(hour * 60)
            guide(CGPoint(x: tick, y: top), CGPoint(x: tick, y: bottom), grid, 1)
            if hour % step == 0 {
                let text = String(format: "%02d:00", locale: locale, hour % 24)
                let start = min(max(tick - clock.width / 2, left), area.maxX - clock.width)
                label(text, CGPoint(x: start, y: area.maxY - clock.height * 0.6))
            }
        }

        for run in runs(profile) {
            func point(_ reading: AgpPoint, _ value: KeyPath<AgpPoint, Int>) -> CGPoint {
                CGPoint(x: x(reading.minuteOfDay), y: y(reading[keyPath: value]))
            }
            func band(_ upper: KeyPath<AgpPoint, Int>, _ lower: KeyPath<AgpPoint, Int>) -> Path {
                var path = Path()
                path.addLines(run.map { point($0, upper) })
                for reading in run.reversed() { path.addLine(to: point(reading, lower)) }
                path.closeSubpath()
                return path
            }
            fill(band(\.p95, \.p5), Look.range.opacity(0.22))
            fill(band(\.p75, \.p25), Look.range.opacity(0.5))
            var line = Path()
            line.addLines(run.map { point($0, \.p50) })
            stroke(line, median, 2.2)
        }
    }

    private func runs(_ profile: [AgpPoint?]) -> [[AgpPoint]] {
        let midnight = (profile.first ?? nil).map {
            AgpPoint(minuteOfDay: 1440, p5: $0.p5, p25: $0.p25, p50: $0.p50, p75: $0.p75, p95: $0.p95)
        }
        var runs: [[AgpPoint]] = []
        var current: [AgpPoint] = []
        for point in profile + [midnight, nil] {
            if let point {
                current.append(point)
            } else {
                if current.count >= 2 { runs.append(current) }
                current.removeAll(keepingCapacity: true)
            }
        }
        return runs
    }
}

/// The iPhone share sheet for the temporary report.
private struct ReportShareSheet: UIViewControllerRepresentable {
    let file: URL
    let finished: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, error in
            let failed = error != nil
            Task { @MainActor in finished(failed) }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// A one-page A4 report with the clinical metrics, target ranges and AGP.
private enum ReportPDF {
    private static let page = CGRect(x: 0, y: 0, width: 595, height: 842)
    private static let margin: CGFloat = 40
    private static let width: CGFloat = 515
    private static let title = UIFont.boldSystemFont(ofSize: 18)
    private static let heading = UIFont.boldSystemFont(ofSize: 11.5)
    private static let body = UIFont.systemFont(ofSize: 10.5)
    private static let small = UIFont.systemFont(ofSize: 8.5)

    static func write(_ details: ReportDetails, name: String, generated: Date, sample: Bool) throws -> URL {
        let file = URL.temporaryDirectory.appending(path: "sukoon-report-\(UUID().uuidString).pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        let data = renderer.pdfData { context in
            context.beginPage()
            draw(details, name: name, generated: generated, sample: sample, in: context.cgContext)
        }
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        return file
    }

    private static func draw(_ details: ReportDetails, name: String, generated: Date, sample: Bool, in canvas: CGContext) {
        canvas.setFillColor(printColor(Look.card).cgColor)
        canvas.fill(page)

        let report = details.report
        let formatter = DateFormatter()
        formatter.locale = details.locale
        formatter.setLocalizedDateFormatFromTemplate("dMMMyyyy")
        let from = formatter.string(from: report.from)
        let to = formatter.string(from: report.to)
        let days = SP("report_days", report.days, report.days)
        let period = "\(from) – \(to) · \(days)"
        let cleanName = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let header = cleanName.isEmpty ? period : "\(String(cleanName.prefix(100))) · \(period)"
        let stamp = "\(formatter.string(from: generated)), \(time(generated))"

        var y: CGFloat = 40
        y += paragraph(S("report_pdf_title"), at: y, font: title) + 5
        y += paragraph(header, at: y, font: body) + 3
        y += paragraph(S("report_pdf_generated", stamp), at: y, font: small, ink: Look.sub) + 14
        if sample {
            y += paragraph(ReportDetails.sampleLabel, at: y, font: heading) + 8
        }

        drawMetrics(details, at: y)
        y += 74
        y += paragraph(S("report_tir"), at: y, font: heading) + 5
        drawRanges(details.ranges, at: y, in: canvas)
        y += 36
        let targets = S("report_targets").replacingOccurrences(of: "%%", with: "%")
        y += paragraph(targets, at: y, font: small, ink: Look.sub) + 14
        y += paragraph(S("report_profile"), at: y, font: heading) + 4
        let chartArea = CGRect(x: margin, y: y, width: width, height: 270)
        drawChart(details, in: chartArea, on: canvas)
        _ = paragraph(S("report_legend"), at: chartArea.maxY + 10, font: small, ink: Look.sub)
        _ = paragraph(S("report_pdf_footer"), at: page.maxY - 64, font: small, ink: Look.sub)
    }

    private static func drawMetrics(_ details: ReportDetails, at y: CGFloat) {
        let slot = width / 2
        for (index, metric) in details.metrics.enumerated() {
            let column = arabic ? 1 - index % 2 : index % 2
            let x = margin + CGFloat(column) * slot
            let top = y + CGFloat(index / 2) * 32
            let labelHeight = paragraph(metric.label, at: top, x: x, width: slot - 8, font: small, ink: Look.sub)
            _ = paragraph(metric.value, at: top + max(14, labelHeight), x: x, width: slot - 8, font: body)
        }
    }

    private static func drawRanges(_ ranges: [ReportRange], at y: CGFloat, in canvas: CGContext) {
        let slot = width / CGFloat(ranges.count)
        var x = margin
        for (index, range) in ranges.enumerated() {
            let segment = width * CGFloat(range.share / 100)
            canvas.setFillColor(printColor(range.color).cgColor)
            canvas.fill(CGRect(x: x, y: y, width: segment, height: 14))
            x += segment

            let key = margin + CGFloat(index) * slot
            canvas.fill(CGRect(x: key, y: y + 22, width: 7, height: 7))
            let text = "\(range.shortLabel)  \(range.percent)"
            _ = paragraph(text, at: y + 20, x: key + 11, width: slot - 11,
                          font: small, ink: Look.sub, alignment: .left)
        }
    }

    private static func drawChart(_ details: ReportDetails, in area: CGRect, on canvas: CGContext) {
        let font = UIFont.monospacedDigitSystemFont(ofSize: 8, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: printColor(Look.sub)]
        let clock = ("00:00" as NSString).size(withAttributes: attributes)
        let side = ("000" as NSString).size(withAttributes: attributes).width
        let plot = ReportPlot(area: area, clock: clock, sideWidth: side, locale: details.locale)
        plot.draw(details.report.profile, median: Look.range, grid: Look.line) { path, color, weight in
            canvas.addPath(path.cgPath)
            canvas.setStrokeColor(printColor(color).cgColor)
            canvas.setLineWidth(weight)
            canvas.setLineJoin(.round)
            canvas.strokePath()
        } fill: { path, color in
            canvas.addPath(path.cgPath)
            canvas.setFillColor(printColor(color).cgColor)
            canvas.fillPath()
        } label: { text, point in
            let origin = CGPoint(x: point.x, y: point.y - clock.height / 2)
            (text as NSString).draw(at: origin, withAttributes: attributes)
        }
    }

    private static func paragraph(_ text: String, at y: CGFloat, x: CGFloat = margin, width: CGFloat = width,
                                  font: UIFont, ink: Color = Look.ink, alignment: NSTextAlignment? = nil) -> CGFloat {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment ?? (arabic ? .right : .left)
        style.baseWritingDirection = alignment == .left ? .leftToRight : arabic ? .rightToLeft : .leftToRight
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: printColor(ink), .paragraphStyle: style
        ]
        let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let string = text as NSString
        let limit = CGSize(width: width, height: page.height)
        let height = ceil(string.boundingRect(with: limit, options: options, attributes: attributes, context: nil).height)
        let rect = CGRect(x: x, y: y, width: width, height: height)
        string.draw(with: rect, options: options, attributes: attributes, context: nil)
        return height
    }

    private static func printColor(_ color: Color) -> UIColor {
        UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
    }
}
