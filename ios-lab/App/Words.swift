import SwiftUI

/// "en", "ar" (Egyptian) or "ar-001" (Standard Arabic). Until someone chooses, the phone's own.
var language: String {
    if let chosen = UserDefaults.standard.string(forKey: "lang"), !chosen.isEmpty { return chosen }
    guard Locale.preferredLanguages.first?.hasPrefix("ar") == true else { return "en" }
    return Locale.current.region?.identifier == "EG" ? "ar" : "ar-001"
}
var arabic: Bool { language != "en" }
let languages = [("en", "English"), ("ar", "عربي مصري"), ("ar-001", "العربية الفصحى")]

/// iPhone-only words, the languages side by side so none is forgotten. Standard Arabic is left out where it reads the same.
func t(_ english: String, _ egyptian: String, _ standard: String? = nil) -> String {
    switch language {
    case "en": english
    case "ar-001": latin(standard ?? egyptian)
    default: latin(egyptian)
    }
}

/// One kind of digit everywhere: a glucose number and the words round it never mix 124 with ١٢٤.
func latin(_ text: String) -> String {
    String(String.UnicodeScalarView(text.unicodeScalars.map { (0x660...0x669).contains($0.value) ? Unicode.Scalar($0.value - 0x660 + 0x30)! : $0 }))
}

/// Android's own words (android.py puts them in the app), so both phones always say the same thing.
enum Words {
    private static var kept: (language: String, words: [String: Any])?
    private static var words: [String: Any] {
        if let kept, kept.language == language { return kept.words }
        let data = Bundle.main.url(forResource: "words-\(language)", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
        let words = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        kept = (language, words)
        return words
    }

    static func find(_ key: String) -> String? { words[key] as? String }
    static func find(_ key: String, count: Int) -> String? {
        guard let forms = words[key] as? [String: String] else { return nil }
        return forms[form(count)] ?? forms["other"]
    }

    /// Which form of a word goes with a count: Arabic has six.
    static func form(_ n: Int) -> String {
        guard arabic else { return n == 1 ? "one" : "other" }
        switch (n, n % 100) {
        case (0, _): return "zero"
        case (1, _): return "one"
        case (2, _): return "two"
        case (_, 3...10): return "few"
        case (_, 11...99): return "many"
        default: return "other"
        }
    }

    /// Puts values in "%1$s", "%2$d" or "%s". Never crashes on a wrong count, unlike String(format:).
    static func fill(_ text: String, _ values: [Any]) -> String {
        guard !values.isEmpty else { return text }
        var out = "", rest = Substring(text), next = 0
        while let mark = rest.firstMatch(of: /%(?:(\d+)\$)?([ds%])/) {
            out += rest[..<mark.range.lowerBound]
            if mark.2 == "%" { out += "%" } else {
                let i = mark.1.flatMap { Int($0) }.map { $0 - 1 } ?? next
                next = i + 1
                if values.indices.contains(i) { out += (values[i] as? Double).map(amount) ?? "\(values[i])" }
            }
            rest = rest[mark.range.upperBound...]
        }
        return out + rest
    }
}

/// Android's words by their name there.
func S(_ key: String, _ values: Any...) -> String { latin(Words.fill(Words.find(key) ?? key, values)) }
/// The form that goes with `count`. Its values are Android's, count first where the words show it.
func SP(_ key: String, _ count: Int, _ values: Any...) -> String { latin(Words.fill(Words.find(key, count: count) ?? key, values.isEmpty ? [count] : values)) }

struct LanguageMenu<Label: View>: View {
    @AppStorage("lang") private var lang = ""
    var changed: () -> Void = {}
    @ViewBuilder let label: Label

    var body: some View {
        Menu {
            Picker(t("Language", "اللغة"), selection: Binding(get: { language }, set: { lang = $0; changed() })) {
                ForEach(languages, id: \.0) { Text($0.1).tag($0.0) }
            }
            .pickerStyle(.inline)
        } label: { label }
    }
}

func amount(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...1)).grouping(.never).locale(Locale(identifier: "en_US_POSIX"))) }

private func clock(_ format: String) -> DateFormatter {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = format
    return f
}
private let clock24 = clock("HH:mm"), clock12 = clock("h:mm a")
/// You → Appearance: "24", "12", or the phone's own.
var uses24Hours: Bool {
    switch UserDefaults.standard.string(forKey: "clock") {
    case "24": true
    case "12": false
    default: !(DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "HH").contains("a")
    }
}
func time(_ date: Date) -> String { (uses24Hours ? clock24 : clock12).string(from: date) }
/// A time of day kept as minutes after midnight.
func time(minute: Int) -> String { time(Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(minute * 60))) }
var wordsLocale: Locale { Locale(identifier: arabic ? "ar_EG@numbers=latn" : "en_GB") }
func day(_ date: Date, weekday: Bool = false) -> String {
    if Calendar.current.isDateInToday(date) { return t("Today", "النهارده", "اليوم") }
    if Calendar.current.isDateInYesterday(date) { return t("Yesterday", "امبارح", "أمس") }
    let style = Date.FormatStyle.dateTime.day().month().locale(wordsLocale)
    return date.formatted(weekday ? style.weekday(.wide) : style)
}
func ago(_ date: Date, _ now: Date) -> String {
    let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
    if minutes < 1 { return t("just now", "دلوقتي", "الآن") }
    return minutes < 120 ? t("\(minutes) min ago", "من \(minutes) دقيقة", "منذ \(minutes) دقيقة") : t("\(minutes / 60) h ago", "من \(minutes / 60) ساعة", "منذ \(minutes / 60) ساعة")
}
