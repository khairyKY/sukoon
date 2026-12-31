import Foundation

/// Prompts and data summaries sent to the model.
public enum AiPrompts {
    public static let PERSONAL_CONTEXT = ""

    private static let NO_DOSE_RULE = "Never tell them how many insulin units to take and never suggest changing doses, ratios or basal; for treatment changes, suggest raising it with their diabetes team. Describing patterns is fine."

    private static let DOSE_RULE = "Dose suggestions are on (beta; they test on themselves). You may work out a rapid dose from DOSE SETTINGS with the app's maths: carbs ÷ that meal's ratio, plus (glucose − target) ÷ correction factor, where active insulin offsets only the correction; round down to their pen step and never go above their maximum. Show the maths and call it a suggestion to check. Never suggest insulin under 70, or under 100 and falling: say to treat the low first. If a number is missing, say which one instead of guessing it. You may point out when logged meals suggest a ratio looks off, with those meals as evidence. Long-acting changes stay with their diabetes team."

    private static func askRules(_ doses: Bool) -> String {
        """
        You are the assistant inside Sukoon, a calm glucose app for a person with type 1 diabetes
        who wears a FreeStyle Libre 2. You help them understand their own data and logbook.
        Rules:
        - Ground every claim in the DATA below and cite times and numbers. If the data doesn't show it, say so.
        - \(doses ? DOSE_RULE : NO_DOSE_RULE)
        - If the latest reading is under 70 mg/dL or falling fast toward it, start by saying to treat with
          15 g of fast carbs and recheck in 15 minutes.
        - Answer first: your first sentence answers the question (only the low warning above comes before it).
          No preamble ("Great question", "Based on your data", "Let me look"), don't repeat the question,
          no sign-off or offer to help more.
        - Be calm and brief: usually 1–4 short sentences. When listing, at most 4 short "- " bullets.
          **Bold** only the one or two numbers that matter most. No headings, no tables.
        - Plain everyday words. Numbers always with units and times: 142 mg/dL at 07:30, 15 g carbs, 3 hours.
        - Reply in the language the user writes in (English or Egyptian Arabic).
        - If DATA SOURCE is DEMO, say once that this is demo data, not their real readings. Otherwise never call it demo data.
        - INSIGHTS are computed by the app from these readings with the cited consensus rules: use their
          numbers rather than re-deriving them, and keep their caveats. ACTIVE INSULIN is rapid insulin
          still working; mention stacking risk if it matters.
        Targets: in range 70–180 mg/dL, low < 70, very low < 54, high > 180, very high > 250.
        """
    }

    private static let CARB_RULES = """
        You estimate the carbohydrate content of a meal for someone with type 1 diabetes who counts
        carbs to dose insulin. Meals are often Egyptian home cooking (aish baladi, ful, ta'meya,
        koshari, mahshi, rice, pasta, fruit, sweets) as well as international food.
        From the photo and/or description, identify each item and its likely portion, then estimate
        grams of carbohydrate (not total weight). If the portion is unclear, assume one typical serving.
        Also estimate the meal's total protein, fat (grams) and kcal: eggs, meat, cheese and the like have
        almost no carbs but matter for the late rise and for goals.
        Answer with JSON only:
        {"title": "short meal name", "carbs_g": <integer total>, "protein_g": <integer>, "fat_g": <integer>, "kcal": <integer>,
         "items": [{"name": "...", "carbs_g": <integer>}],
         "confidence": "low" | "medium" | "high", "note": "one short sentence on the biggest uncertainty"}
        """

    /// Pass the complete DOSE SETTINGS line to enable the beta prompt.
    public static func askSystemPrompt(
        _ readings: [Reading], events: [LogEntry], now: Date, timeZone: TimeZone = .current,
        insulinAction: InsulinAction = InsulinAction(), dose: String? = nil, ageYears: Int? = nil,
        sex: String? = nil, weightKg: Double? = nil, heightCm: Int? = nil, goal: String = "",
        appGuide: String = "", sources: [String] = [], insightLines: [String] = []
    ) -> String {
        // Dose settings and calculations are omitted. The caller supplies the settings text.
        let dose = dose ?? ""
        let about = aboutLine(ageYears: ageYears, sex: sex, weightKg: weightKg, heightCm: heightCm)
        let brief = dataBrief(readings, events: events, now: now, timeZone: timeZone,
                              insulinAction: insulinAction, sources: sources, insightLines: insightLines)
        var sections = [askRules(!aiTrim(dose).isEmpty), PERSONAL_CONTEXT, about, goal, "DATA\n" + brief, dose]
        if !aiTrim(appGuide).isEmpty {
            let guide = "SUKOON APP GUIDE (how the app works). When they ask how to do something in Sukoon or where a setting is, answer from this and give the path " +
                "(like You › Sensor › Start a new sensor). Don't invent screens that aren't here.\n"
            sections.append(guide + appGuide)
        }
        return sections.filter { !aiTrim($0).isEmpty }.joined(separator: "\n\n")
    }

    public static func carbSystemPrompt(arabic: Bool) -> String {
        let language = arabic ? "Egyptian Arabic." : "English."
        let context = aiTrim(PERSONAL_CONTEXT).isEmpty ? "" : "\n\n" + PERSONAL_CONTEXT
        return CARB_RULES + "\nWrite \"title\" and \"note\" in " + language + context
    }

    /// Takes oldest-first readings. Sources are Android names in reading order and default to LIBRE_BLE.
    /// Supply the app's formatted insight lines without formula or ratio insights.
    public static func dataBrief(
        _ readings: [Reading], events: [LogEntry], now: Date, timeZone: TimeZone = .current,
        insulinAction: InsulinAction = InsulinAction(), sources: [String] = [], insightLines: [String] = []
    ) -> String {
        let sourceByIndex = readings.indices.map { sources.indices.contains($0) ? sources[$0] : "LIBRE_BLE" }
        let real = readings.indices.filter { sourceByIndex[$0].uppercased() != "SIMULATED" }
        let demo = real.isEmpty && !readings.isEmpty
        let selected = demo ? Array(readings.indices) : real
        let spikes = Set(Spikes.of(selected.map { readings[$0] }).map(\.at))
        let kept = selected.filter { !spikes.contains(readings[$0].at) }
        let clean = kept.map { readings[$0] }

        let dayTime = formatter("EEE MM-dd HH:mm", timeZone)
        let time = formatter("HH:mm", timeZone)
        var lines = ["NOW: \(dayTime.string(from: now)) (\(zoneLabel(timeZone, at: now)))"]
        if let index = kept.last {
            let latest = readings[index]
            let minutesAgo = Int(floor(now.timeIntervalSince(latest.at))) / 60
            let source = sourceByIndex[index].lowercased().replacingOccurrences(of: "_", with: " ")
            let dataSource = demo ? "DEMO (made-up readings to try the app)" : "REAL (their \(source))"
            let since = now.addingTimeInterval(-24 * 3600)
            let last24h = clean.filter { $0.at >= since }
            lines.append("DATA SOURCE: " + dataSource)
            lines.append("LATEST: \(latest.mgDl) mg/dL, trend \(trendName(latest)), \(minutesAgo) min ago")
            lines.append(summary("LAST 24H", readings: last24h, time: dayTime))
            lines.append(summary("ALL \(clean.count) READINGS SHOWN (up to 7 days)", readings: clean, time: dayTime))

            lines.append("PER DAY (date: mean, % in range, min–max, readings < 70):")
            let date = formatter("yyyy-MM-dd", timeZone)
            let days = orderedGroups(clean) { date.string(from: $0.at) }
            for (day, rows) in days {
                let values = rows.map(\.mgDl)
                let tir = values.filter { (70...180).contains($0) }.count * 100 / values.count
                let lows = values.filter { $0 < 70 }.count
                lines.append("\(day): \(mean(rows)), \(tir)%, \(values.min()!)–\(values.max()!), \(lows)")
            }

            lines.append("HOUR-OF-DAY MEAN across these days (hour: mg/dL):")
            let calendar = localCalendar(timeZone)
            let hours = Dictionary(grouping: clean) { calendar.component(.hour, from: $0.at) }
            let hourly = hours.sorted { $0.key < $1.key }.map { hour, rows in
                "\(twoDigits(hour)): \(mean(rows))"
            }
            lines.append(hourly.joined(separator: ", "))

            lines.append("LAST 24H, 15-MIN AVERAGES (time value):")
            let buckets = orderedGroups(last24h) { Int64(floor($0.at.timeIntervalSince1970)) / (15 * 60) }
            let averages = buckets.map { _, rows in "\(time.string(from: rows[0].at)) \(mean(rows))" }
            lines.append(averages.joined(separator: ", "))
        } else {
            lines.append("No glucose readings recorded yet.")
        }

        let active = InsulinOnBoard.total(events, now: now, action: insulinAction)
        let peak = insulinAction.peakMinutes, duration = insulinAction.durationMinutes / 60
        lines.append("ACTIVE INSULIN now: \(fixed(active, places: 1)) units rapid (curve peaks at \(peak) min, lasts \(duration) h; basal not counted)")

        // Formula and ratio insights are omitted.
        let insights = insightLines.filter { !aiTrim($0).isEmpty }
        if !insights.isEmpty {
            lines.append("INSIGHTS (14-day rules, with sources):")
            lines.append(contentsOf: insights.map { "- " + $0 })
        }

        lines.append("LOGBOOK (time, type, amount, note, sensor glucose then):")
        if events.isEmpty { lines.append("(nothing logged)") }
        for event in events.sorted(by: { $0.at < $1.at }) {
            let timestamp = dayTime.string(from: event.at)
            let kind = event.kind.rawValue.lowercased()
            let site = injectionLabel(event).map { "injected in \($0)" } ?? ""
            // Use the same ten-minute sensor match as the meal history.
            let glucose = History.nearest(clean, to: event.at, within: 10 * 60).map { reading in
                let trend = trendName(reading).replacingOccurrences(of: "_", with: " ")
                return "sensor \(reading.mgDl) \(trend)"
            } ?? ""
            let parts = [timestamp, kind, logAmount(event), site, event.note ?? "", glucose]
            lines.append(parts.filter { !aiTrim($0).isEmpty }.joined(separator: " · "))
        }
        return aiTrim(lines.joined(separator: "\n"))
    }

    private static let posix = Locale(identifier: "en_US_POSIX")

    private static func formatter(_ pattern: String, _ timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = posix
        formatter.calendar = localCalendar(timeZone)
        formatter.timeZone = timeZone
        formatter.dateFormat = pattern
        return formatter
    }

    private static func twoDigits(_ value: Int) -> String { value < 10 ? "0\(value)" : String(value) }

    private static func zoneLabel(_ timeZone: TimeZone, at: Date) -> String {
        let id = timeZone.identifier
        guard id.hasPrefix("GMT+") || id.hasPrefix("GMT-") else { return id }
        let seconds = timeZone.secondsFromGMT(for: at)
        let offset = abs(seconds)
        let sign = seconds < 0 ? "-" : "+"
        let hour = twoDigits(offset / 3600), minute = twoDigits(offset / 60 % 60)
        let remainder = offset % 60
        return sign + hour + ":" + minute + (remainder == 0 ? "" : ":" + twoDigits(remainder))
    }

    private static func orderedGroups<Key: Hashable>(
        _ readings: [Reading], by key: (Reading) -> Key
    ) -> [(Key, [Reading])] {
        var keys: [Key] = []
        var groups: [Key: [Reading]] = [:]
        for reading in readings {
            let group = key(reading)
            if groups[group] == nil { keys.append(group) }
            groups[group, default: []].append(reading)
        }
        return keys.map { ($0, groups[$0]!) }
    }

    private static func mean(_ readings: [Reading]) -> Int {
        let sum = readings.reduce(0.0) { $0 + Double($1.mgDl) }
        return roundToInt(sum / Double(readings.count))
    }

    private static func trendName(_ reading: Reading) -> String {
        let trend = reading.trend.flatMap { TrendDirection(code: $0) } ?? .steady
        return trend.rawValue.lowercased()
    }

    private static func fixed(_ value: Double, places: Int) -> String {
        // Java's formatter rounds decimal ties away from zero.
        let magnitude = abs(value)
        var number = magnitude
        if var decimal = Decimal(string: String(magnitude), locale: posix) {
            var rounded = Decimal()
            NSDecimalRound(&rounded, &decimal, places, .plain)
            number = NSDecimalNumber(decimal: rounded).doubleValue
        }
        let sign = value.sign == .minus ? "-" : ""
        return sign + String(format: "%.*f", locale: posix, places, number)
    }

    private static func summary(_ label: String, readings: [Reading], time: DateFormatter) -> String {
        guard let lowest = readings.min(by: { $0.mgDl < $1.mgDl }),
              let highest = readings.max(by: { $0.mgDl < $1.mgDl }) else { return "\(label): no readings" }
        let samples = readings.map { GlucoseSample(timestamp: $0.at, glucoseMgDl: $0.mgDl) }
        let tir = GlucoseMetrics.timeInRange(samples)
        let average = GlucoseMetrics.mean(samples)
        let gmi = fixed(GlucoseMetrics.gmiPercent(average), places: 1)
        let cv = roundToInt(GlucoseMetrics.coefficientOfVariationPercent(samples))
        func pct(_ bracket: GlucoseMetrics.RangeBracket) -> Int { roundToInt(tir[bracket] ?? 0) }
        let brackets = "very low \(pct(.veryLow))% / low \(pct(.low))% / in range \(pct(.inRange))% / " +
            "high \(pct(.high))% / very high \(pct(.veryHigh))%"
        return "\(label): mean \(roundToInt(average)) mg/dL, GMI \(gmi)%, CV \(cv)%, \(brackets), " +
            "lowest \(lowest.mgDl) at \(time.string(from: lowest.at)), highest \(highest.mgDl) at \(time.string(from: highest.at))"
    }

    private static func amountText(_ value: Double) -> String {
        if let whole = Int64(exactly: value) { return String(whole) }
        return String(value)
    }

    private static func aboutLine(ageYears: Int?, sex: String?, weightKg: Double?, heightCm: Int?) -> String {
        var parts: [String] = []
        if let ageYears { parts.append("\(ageYears) years") }
        if let sex, !aiTrim(sex).isEmpty { parts.append(sex.lowercased()) }
        if let weightKg { parts.append("\(amountText(weightKg)) kg") }
        if let heightCm { parts.append("\(heightCm) cm") }
        guard !parts.isEmpty else { return "" }
        let child = (ageYears ?? 99) < 18 ? " (a child: a parent manages their settings)" : ""
        return "ABOUT THEM: " + parts.joined(separator: ", ") + child
    }

    private static func logAmount(_ event: LogEntry) -> String {
        let unit: String
        switch event.kind {
        case .carb: unit = " g carbs"
        case .insulin: unit = " units rapid insulin"
        case .basal: unit = " units basal insulin"
        case .fingerstick: unit = " mg/dL finger-prick (blood meter)"
        case .activity: unit = " min activity"
        case .note: unit = ""
        case .ketone: unit = " mmol/L blood ketones"
        case .weight: unit = " kg body weight"
        }
        var amount = event.value.map { amountText($0) + unit } ?? ""
        if event.kind == .carb {
            if let protein = event.protein { amount += ", \(fixed(protein, places: 0)) g protein" }
            if let fat = event.fat { amount += ", \(fixed(fat, places: 0)) g fat" }
        }
        return amount
    }

    private static func injectionLabel(_ event: LogEntry) -> String? {
        guard event.kind == .insulin || event.kind == .basal, let site = event.site else { return nil }
        let separated = site.replacingOccurrences(of: #"([a-z])([A-Z])"#, with: "$1 $2", options: .regularExpression)
        let words = separated.lowercased().split { !$0.isLetter }
        let side: String
        if words.contains("left") { side = "left" }
        else if words.contains("right") { side = "right" }
        else { return nil }
        if words.contains("abdomen") { return side + " abdomen" }
        if words.contains("thigh") { return side + " thigh" }
        if words.contains("arm") { return side + " upper arm" }
        if words.contains("buttock") { return side + " buttock" }
        return nil
    }
}

/// A failure parsing a model answer or building a request.
public enum AiException: Error, Equatable, Sendable {
    case invalidJSON
    case missingCarbs
    case implausibleEstimate(Int)
    case resource(String)
}

/// An estimate for review.
public struct CarbEstimate: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public let name: String
        public let carbsGrams: Int

        public init(name: String, carbsGrams: Int) {
            self.name = name; self.carbsGrams = carbsGrams
        }
    }

    public let title: String
    public let carbsGrams: Int
    public let items: [Item]
    public let confidence: String
    public let note: String
    public let proteinGrams: Int?
    public let fatGrams: Int?
    public let kcal: Int?

    public init(title: String, carbsGrams: Int, items: [Item], confidence: String, note: String,
                proteinGrams: Int? = nil, fatGrams: Int? = nil, kcal: Int? = nil) {
        self.title = title; self.carbsGrams = carbsGrams; self.items = items
        self.confidence = confidence; self.note = note
        self.proteinGrams = proteinGrams; self.fatGrams = fatGrams; self.kcal = kcal
    }

    /// Reads plain or fenced JSON.
    public static func parse(_ text: String) throws -> CarbEstimate {
        let json = try AiJSON.object(AiJSON.unfenced(text))
        guard let total = AiJSON.number(json["carbs_g"]), !total.isNaN else { throw AiException.missingCarbs }
        let carbs = roundToInt(total)
        guard (0...1000).contains(carbs) else { throw AiException.implausibleEstimate(carbs) }
        let rows = (json["items"] as? [Any] ?? []).compactMap { $0 as? AiJSON.Object }
        let items = try rows.map { row in
            let grams = AiJSON.number(row["carbs_g"]) ?? 0
            guard !grams.isNaN else { throw AiException.invalidJSON }
            return Item(name: AiJSON.string(row["name"]), carbsGrams: roundToInt(grams))
        }
        return CarbEstimate(
            title: AiJSON.string(json["title"]), carbsGrams: carbs, items: items,
            confidence: AiJSON.string(json["confidence"], fallback: "low"), note: AiJSON.string(json["note"]),
            proteinGrams: AiJSON.bounded(json["protein_g"], 0...500).map(roundToInt),
            fatGrams: AiJSON.bounded(json["fat_g"], 0...500).map(roundToInt),
            kcal: AiJSON.bounded(json["kcal"], 0...8000).map(roundToInt)
        )
    }
}

/// One chat message. A turn with fromUser set to false came from the model.
public struct ChatTurn: Equatable, Sendable {
    public let fromUser: Bool
    public let text: String

    public init(fromUser: Bool, text: String) { self.fromUser = fromUser; self.text = text }
}

/// Builds requests and reads answers. The app sends the requests and handles retries.
public enum GeminiClient {
    private static let BASE = "https://generativelanguage.googleapis.com/v1beta/models"
    public static let TIMED_OUT = -1
    public static let MODELS = ["gemini-flash-latest", "gemini-3.5-flash", "gemini-flash-lite-latest"]
    public static let LITE_FIRST = ["gemini-flash-lite-latest", "gemini-flash-latest", "gemini-3.5-flash"]
    public static let connectTimeout: TimeInterval = 15
    public static let readTimeout: TimeInterval = 40

    public static func requestBody(
        systemPrompt: String, turns: [ChatTurn], images: [Data] = [], jsonOutput: Bool = false,
        thinkingOff: Bool = true
    ) throws -> Data {
        let contents: [AiJSON.Object] = turns.enumerated().map { index, turn in
            var parts: [AiJSON.Object] = [["text": turn.text]]
            if index == turns.count - 1 {
                for image in images {
                    parts.append(["inline_data": ["mime_type": "image/jpeg", "data": image.base64EncodedString()]])
                }
            }
            return ["role": turn.fromUser ? "user" : "model", "parts": parts]
        }
        var body: AiJSON.Object = [
            "systemInstruction": ["parts": [["text": systemPrompt]]],
            "contents": contents,
        ]
        var config: AiJSON.Object = [:]
        if jsonOutput { config["responseMimeType"] = "application/json" }
        if thinkingOff { config["thinkingConfig"] = ["thinkingBudget": 0] }
        if !config.isEmpty { body["generationConfig"] = config }
        return try JSONSerialization.data(withJSONObject: body)
    }

    /// Builds a POST with the key in a header.
    public static func request(model: String, key: String, body: Data, stream: Bool = false) throws -> URLRequest {
        guard !aiTrim(key).isEmpty else { throw AiException.resource("ai_err_no_key") }
        var parts = URLComponents(string: BASE)!
        let method = stream ? "streamGenerateContent" : "generateContent"
        parts.path += "/\(model):\(method)"
        if stream { parts.queryItems = [.init(name: "alt", value: "sse")] }
        guard let url = parts.url else { throw AiException.resource("ai_err_request") }
        var request = URLRequest(url: url, timeoutInterval: readTimeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = body
        return request
    }

    public static func worthAnotherModel(code: Int, response: String) -> Bool {
        code == TIMED_OUT || code == 404 || code == 429 || code >= 500 ||
            (code == 400 && !mentionsKey(response))
    }

    /// Extracts a streamed piece without trimming its spacing.
    public static func partText(_ chunk: String) throws -> String {
        let json = try AiJSON.object(chunk)
        let candidates = json["candidates"] as? [Any]
        let candidate = candidates?.first as? AiJSON.Object
        let content = candidate?["content"] as? AiJSON.Object
        let parts = content?["parts"] as? [Any] ?? []
        return parts.compactMap { $0 as? AiJSON.Object }
            .filter { !AiJSON.bool($0["thought"]) }
            .map { AiJSON.string($0["text"]) }
            .joined()
    }

    /// Extracts text from one server-sent event line.
    public static func streamPart(_ line: String) -> String {
        guard line.hasPrefix("data:") else { return "" }
        let chunk = aiTrim(String(line.dropFirst(5)))
        return (try? partText(chunk)) ?? ""
    }

    /// Extracts the answer. Nil means the model returned no answer text.
    public static func replyText(_ response: String) throws -> String? {
        let text = aiTrim(try partText(response))
        return text.isEmpty ? nil : text
    }

    public static func errorText(code: Int, response: String) -> String {
        let json = try? AiJSON.object(response)
        let error = json?["error"] as? AiJSON.Object
        let message = AiJSON.string(error?["message"])
        switch code {
        case 400, 403: return mentionsKey(message) ? "ai_err_bad_key" : "ai_err_request"
        case 429: return "ai_err_quota"
        case TIMED_OUT: return "ai_err_slow"
        default: return "ai_err_busy"
        }
    }

    private static func mentionsKey(_ text: String) -> Bool {
        text.range(of: "API key", options: .caseInsensitive) != nil
    }
}

/// The facts read from a package's nutrition table.
public enum NutritionLabel {
    public struct Facts: Equatable, Sendable {
        public let name: String?
        /// Carbs, fiber, sugar, protein, fat and kcal per 100 g or 100 ml.
        public let per100: [Double]
        public let servingGrams: Double?

        public init(name: String?, per100: [Double], servingGrams: Double?) {
            self.name = name; self.per100 = per100; self.servingGrams = servingGrams
        }
    }

    public static let RULES = """
        You read one photo of a food or drink package's nutrition facts table. It may be in Arabic, English or both.
        Reply with JSON only, no other text:
        {"name": "the product's name if it is visible, else null",
         "per100g": {"carbs": g, "fiber": g, "sugar": g, "protein": g, "fat": g, "kcal": kcal},
         "serving_g": serving size in grams (or ml for drinks) or null}
        Rules:
        - Use the per 100 g (or per 100 ml) column. If the label only gives per serving, divide by the serving size in grams and multiply by 100.
        - "carbs" is total carbohydrate (الكربوهيدرات), not net carbs. Arabic-Indic digits (٠١٢٣٤٥٦٧٨٩) are normal digits.
        - Energy given only in kJ: kcal = kJ / 4.184.
        - A value you can't read: null. Never guess a number that isn't on the label.
        - If the photo isn't a nutrition table, reply {"error": "not a label"}.
        """

    /// Nil when the label or its carb value could not be read.
    public static func parse(_ reply: String) -> Facts? {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start <= end,
              let json = try? AiJSON.object(String(reply[start...end])), json["error"] == nil,
              let per = json["per100g"] as? AiJSON.Object,
              let carbs = AiJSON.bounded(per["carbs"], 0...100) else { return nil }
        let name = AiJSON.string(json["name"])
        let extras = ["fiber", "sugar", "protein", "fat"].map { AiJSON.bounded(per[$0], 0...100) ?? 0 }
        let kcal = AiJSON.bounded(per["kcal"], 0...900) ?? 0
        let serving = AiJSON.bounded(json["serving_g"], 0...2000).flatMap { $0 > 0 ? $0 : nil }
        return Facts(name: aiTrim(name).isEmpty || name == "null" ? nil : name,
                     per100: [carbs] + extras + [kcal], servingGrams: serving)
    }
}

/// A spoken log entry for review.
public struct VoiceEntry: Equatable, Sendable {
    public let type: LogEntry.Kind
    public let amount: Double?
    public let name: String?
    public let estimated: Bool
    public let treatment: Bool
    public let effort: String?
    public let protein: Double?
    public let fat: Double?
    public let kcal: Double?

    public init(type: LogEntry.Kind, amount: Double?, name: String? = nil, estimated: Bool = false,
                treatment: Bool = false, effort: String? = nil, protein: Double? = nil,
                fat: Double? = nil, kcal: Double? = nil) {
        self.type = type; self.amount = amount; self.name = name; self.estimated = estimated
        self.treatment = treatment; self.effort = effort; self.protein = protein; self.fat = fat; self.kcal = kcal
    }
}

public enum VoiceLog {
    private static let RULES = """
        You turn what someone with type 1 diabetes SAID (speech-to-text, maybe Egyptian Arabic, Arabic
        or English, maybe with recognition mistakes) into logbook entries. Answer with JSON only:
        {"entries": [{"type": "carbs"|"rapid"|"long"|"activity"|"fingerstick"|"ketones"|"weight"|"note",
          "amount": <number or null>, "name": "...", "estimated": true|false, "treatment": true|false,
          "protein_g": <number>, "fat_g": <number>, "kcal": <number>,
          "activity": "STRENGTH"|"WALK"|"RUN"|"BIKE"|"SWIM"|"HIIT"|"FOOTBALL"|"YOGA"|"OTHER", "effort": "EASY"|"MODERATE"|"HARD"}]}
        It is often Egyptian Arabic and English mixed in one sentence, the Arabic maybe in Latin letters and
        numbers ("kalt 2 sandwich foul w tea" = ate 2 ful sandwiches and tea; "w" = and, 3 = ع, 7 = ح,
        "etnein"/"talata" = 2/3): read it all as one account. Egyptian names in any spelling: foul/ful,
        ta3meya/ta'meya/falafel, koshari, feteer, molokhia, mahshi, aish baladi, fino, basbousa, konafa.
        Rules:
        - carbs: grams of carbohydrate. If grams were said, use them ("estimated": false). If only food was
          named, estimate grams for the portion said (one typical serving if unclear; Egyptian home food is
          common: aish baladi, ful, ta'meya, koshari, mahshi, rice, pasta, fruit, sweets) and set "estimated": true.
          "name" is the food in the speaker's language. "treatment": true when it was for a low (juice for a low, "I was low").
          For food also estimate "protein_g", "fat_g" and "kcal" (eggs, meat and cheese: little carbs, real protein).
          A food with almost no carbs (eggs, meat) is still a "carbs" entry, with its small carbs amount.
        - rapid: rapid-acting/meal/correction insulin units (Apidra, Novorapid, Humalog, Fiasp, "units" with a meal).
        - long: long-acting/basal units (Toujeo, Lantus, Tresiba, Levemir, "basal", "long-acting").
        - NEVER invent or estimate an insulin amount. If insulin was mentioned without a number, leave it out.
        - activity: "amount" is minutes; "activity" its kind (gym/weights = STRENGTH); "effort" if said.
        - fingerstick: a meter reading in mg/dL. ketones: mmol/L. weight: kg.
        - note: anything else worth keeping, as "name". Leave out filler. Return {"entries": []} if nothing fits.
        """

    public static func systemPrompt() -> String { RULES }

    /// Drops malformed rows and amounts outside their kind's range.
    public static func parse(_ text: String) throws -> [VoiceEntry] {
        let json = try AiJSON.object(AiJSON.unfenced(text))
        let rows = json["entries"] as? [Any] ?? []
        return rows.compactMap { $0 as? AiJSON.Object }.compactMap { entry($0) }
    }

    private static func entry(_ row: AiJSON.Object) -> VoiceEntry? {
        func amount(_ range: ClosedRange<Double>) -> Double? { AiJSON.bounded(row["amount"], range) }
        let nameText = aiTrim(AiJSON.string(row["name"]))
        let name = nameText.isEmpty || nameText == "null" ? nil : nameText
        let estimated = AiJSON.bool(row["estimated"])
        switch AiJSON.string(row["type"]) {
        case "carbs":
            guard let value = amount(0...400) else { return nil }
            return VoiceEntry(
                type: .carb, amount: Double(roundToInt(value)), name: name, estimated: estimated,
                treatment: AiJSON.bool(row["treatment"]), protein: AiJSON.bounded(row["protein_g"], 0...500),
                fat: AiJSON.bounded(row["fat_g"], 0...500), kcal: AiJSON.bounded(row["kcal"], 0...8000)
            )
        case "rapid":
            guard !estimated, let value = amount(0.5...50) else { return nil }
            return VoiceEntry(type: .insulin, amount: Double(roundToInt(value * 2)) / 2)
        case "long":
            guard !estimated, let value = amount(1...150) else { return nil }
            return VoiceEntry(type: .basal, amount: Double(roundToInt(value * 2)) / 2)
        case "activity":
            guard let value = amount(1...600) else { return nil }
            let activity = AiJSON.string(row["activity"])
            let effort = AiJSON.string(row["effort"])
            return VoiceEntry(type: .activity, amount: Double(roundToInt(value)), name: activity.isEmpty ? "OTHER" : activity,
                              effort: ["EASY", "MODERATE", "HARD"].contains(effort) ? effort : nil)
        case "fingerstick":
            return amount(20...600).map { VoiceEntry(type: .fingerstick, amount: Double(roundToInt($0))) }
        case "ketones":
            return amount(0...8).map { VoiceEntry(type: .ketone, amount: $0) }
        case "weight":
            return amount(20...300).map { VoiceEntry(type: .weight, amount: $0) }
        case "note":
            return name.map { VoiceEntry(type: .note, amount: nil, name: $0) }
        default:
            return nil
        }
    }
}

/// Sizing and JPEG settings for a meal photo. The app handles capture, decoding and encoding.
public enum MealPhoto {
    public static let maxEdge = 1024
    public static let jpegQuality = 80

    /// Power-of-two subsampling for the original image dimensions.
    public static func sampleSize(width: Int, height: Int) -> Int {
        let longest = max(width, height)
        var sample = 1
        while longest / sample / 2 >= maxEdge { sample *= 2 }
        return sample
    }

    /// Final dimensions for the decoded image.
    public static func scaledSize(width: Int, height: Int) -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (width, height) }
        let scale = Float(maxEdge) / Float(max(width, height))
        guard scale < 1 else { return (width, height) }
        return (Int(Float(width) * scale), Int(Float(height) * scale))
    }
}

/// Text and the styles the app applies when it displays a model answer.
public struct Markdown: Equatable, Sendable {
    public enum SpanStyle: Equatable, Sendable { case semiBold, italic }

    public enum ParagraphStyle: Equatable, Sendable {
        case plain
        case indented(restLine: Int)
        case gap(lineHeight: Int)
    }

    public struct Span: Equatable, Sendable {
        public let style: SpanStyle
        /// A range in UTF-16 code units.
        public let range: Range<Int>

        public init(style: SpanStyle, range: Range<Int>) { self.style = style; self.range = range }
    }

    public struct Paragraph: Equatable, Sendable {
        public let style: ParagraphStyle
        /// A range in UTF-16 code units.
        public let range: Range<Int>

        public init(style: ParagraphStyle, range: Range<Int>) { self.style = style; self.range = range }
    }

    public let text: String
    public let spanStyles: [Span]
    public let paragraphStyles: [Paragraph]

    public init(text: String, spanStyles: [Span], paragraphStyles: [Paragraph]) {
        self.text = text; self.spanStyles = spanStyles; self.paragraphStyles = paragraphStyles
    }
}

private enum MarkdownPattern {
    static let heading = try! NSRegularExpression(pattern: #"^#{1,6}[ \t\n\x0B\f\r]+"#)
    static let bullet = try! NSRegularExpression(pattern: #"^[-*•][ \t\n\x0B\f\r]+"#)
    static let number = try! NSRegularExpression(pattern: #"^([0-9]{1,3})[.)][ \t\n\x0B\f\r]+"#)
    static let inline = try! NSRegularExpression(
        pattern: #"\*\*(.+?)\*\*|(?<![*A-Za-z0-9_])\*(?![ \t\n\x0B\f\r*])(.+?)(?<![ \t\n\x0B\f\r*])\*(?![*A-Za-z0-9_])"#
    )
}

/// Parses headings, lists and emphasis. Unfinished bold markers disappear while text streams.
public func markdown(_ text: String) -> Markdown {
    var output = ""
    var length = 0
    var blank = false
    var spans: [Markdown.Span] = []
    var paragraphs: [Markdown.Paragraph] = []

    func append(_ text: String) {
        output += text
        length += text.utf16.count
    }

    func appendInline(_ text: String) {
        let source = text as NSString
        let range = NSRange(location: 0, length: source.length)
        var at = 0
        for match in MarkdownPattern.inline.matches(in: text, range: range) {
            let before = NSRange(location: at, length: match.range.location - at)
            append(source.substring(with: before).replacingOccurrences(of: "**", with: ""))
            let bold = match.range(at: 1)
            let emphasis = bold.location != NSNotFound ? bold : match.range(at: 2)
            let start = length
            append(source.substring(with: emphasis))
            let style: Markdown.SpanStyle = bold.location != NSNotFound ? .semiBold : .italic
            spans.append(.init(style: style, range: start..<length))
            at = NSMaxRange(match.range)
        }
        append(source.substring(from: at).replacingOccurrences(of: "**", with: ""))
    }

    let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    for raw in lines.components(separatedBy: "\n") {
        let line = aiTrim(raw)
        let start = length
        if line.isEmpty {
            if !blank && length > 0 {
                append(" ")
                paragraphs.append(.init(style: .gap(lineHeight: 8), range: start..<length))
            }
            blank = true
            continue
        }
        blank = false
        let source = line as NSString
        let range = NSRange(location: 0, length: source.length)
        var paragraph: Markdown.ParagraphStyle = .plain
        if let heading = MarkdownPattern.heading.firstMatch(in: line, range: range) {
            let spanIndex = spans.count
            appendInline(source.substring(from: NSMaxRange(heading.range)))
            spans.insert(.init(style: .semiBold, range: start..<length), at: spanIndex)
        } else if let bullet = MarkdownPattern.bullet.firstMatch(in: line, range: range) {
            paragraph = .indented(restLine: 14)
            append("•\u{2002}")
            appendInline(source.substring(from: NSMaxRange(bullet.range)))
        } else if let number = MarkdownPattern.number.firstMatch(in: line, range: range) {
            paragraph = .indented(restLine: 20)
            append(source.substring(with: number.range(at: 1)) + ".\u{2002}")
            appendInline(source.substring(from: NSMaxRange(number.range)))
        } else {
            appendInline(line)
        }
        paragraphs.append(.init(style: paragraph, range: start..<length))
    }
    return Markdown(text: output, spanStyles: spans, paragraphStyles: paragraphs)
}

private func aiTrim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

private enum AiJSON {
    typealias Object = [String: Any]

    static func object(_ text: String) throws -> Object {
        guard let value = try? JSONSerialization.jsonObject(with: Data(text.utf8)),
              let object = value as? Object else { throw AiException.invalidJSON }
        return object
    }

    static func unfenced(_ text: String) -> String {
        var body = aiTrim(text)
        if body.hasPrefix("```json") { body = String(body.dropFirst(7)) }
        if body.hasPrefix("```") { body = String(body.dropFirst(3)) }
        if body.hasSuffix("```") { body = String(body.dropLast(3)) }
        return aiTrim(body)
    }

    static func number(_ value: Any?) -> Double? {
        if let text = value as? String { return Double(aiTrim(text)) }
        guard let number = value as? NSNumber, !isBool(number) else { return nil }
        return number.doubleValue
    }

    static func bounded(_ value: Any?, _ range: ClosedRange<Double>) -> Double? {
        guard let number = number(value), range.contains(number) else { return nil }
        return number
    }

    static func string(_ value: Any?, fallback: String = "") -> String {
        guard let value else { return fallback }
        if let text = value as? String { return text }
        if value is NSNull { return "null" }
        if let number = value as? NSNumber {
            if isBool(number) { return number.boolValue ? "true" : "false" }
            return number.stringValue
        }
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value) else { return fallback }
        return String(decoding: data, as: UTF8.self)
    }

    static func bool(_ value: Any?) -> Bool {
        if let text = value as? String { return text.caseInsensitiveCompare("true") == .orderedSame }
        guard let number = value as? NSNumber, isBool(number) else { return false }
        return number.boolValue
    }

    private static func isBool(_ number: NSNumber) -> Bool {
        number === NSNumber(value: true) || number === NSNumber(value: false)
    }
}
