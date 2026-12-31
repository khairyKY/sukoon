import Foundation

/// Nutrients per 100 g, or per portion for a food made by hand.
public struct Food: Hashable, Sendable {
    public static let CARBS = 0
    public static let KCAL = 5

    public var name: String
    public var brand: String?
    public var code: String?
    /// Carbs, fibre, sugar, protein and fat in grams, followed by kcal.
    public var per100: [Double]
    public var servingGrams: Double?
    public var packageGrams: Double?
    public var own: Bool
    public var lastAmount: Double?
    public var imageUrl: String?
    public var servingLabel: String?

    public init(
        name: String, brand: String? = nil, code: String? = nil, per100: [Double],
        servingGrams: Double? = nil, packageGrams: Double? = nil, own: Bool = false,
        lastAmount: Double? = nil, imageUrl: String? = nil, servingLabel: String? = nil
    ) {
        self.name = name; self.brand = brand; self.code = code; self.per100 = per100
        self.servingGrams = servingGrams; self.packageGrams = packageGrams; self.own = own
        self.lastAmount = lastAmount; self.imageUrl = imageUrl; self.servingLabel = servingLabel
    }

    /// Nutrients for this many grams, or this many portions for a food made by hand.
    public func of(_ amount: Double) -> [Double] {
        let scale = own ? amount : amount / 100
        return per100.map { $0 * scale }
    }

    /// The barcode when available, otherwise the lowercased name and brand.
    public var key: String { code ?? "\(name.lowercased())|\((brand ?? "").lowercased())" }
}

/// One food on the plate, at an amount.
public struct PlateItem: Hashable, Sendable {
    public let food: Food
    public let amount: Double

    public init(food: Food, amount: Double) {
        self.food = food; self.amount = amount
    }

    public var sums: [Double] { food.of(amount) }
}

/// Search requests and responses for generic USDA foods.
public enum UsdaFoods {
    public static func search(_ query: String, apiKey: String) -> URLRequest {
        let types = OpenFoodFacts.enc("Foundation,SR Legacy,Survey (FNDDS)")
        let query = OpenFoodFacts.enc(trimmedFoodText(query))
        let key = OpenFoodFacts.enc(apiKey)
        let base = "https://api.nal.usda.gov/fdc/v1/foods/search"
        return OpenFoodFacts.request("\(base)?pageSize=12&dataType=\(types)&query=\(query)&api_key=\(key)")
    }

    /// Parses a search response, keeping the first hit for each name.
    public static func parseSearch(_ data: Data) throws -> [Food] {
        let json = try FoodJSON.object(data)
        let rows = json["foods"] as? [Any] ?? []
        var seen: Set<String> = []
        return rows.compactMap { row in
            guard let row = row as? [String: Any], let food = parse(row),
                  seen.insert(food.name.lowercased()).inserted else { return nil }
            return food
        }
    }

    /// Parses one USDA search hit.
    public static func parse(_ data: Data) -> Food? {
        guard let row = try? FoodJSON.object(data) else { return nil }
        return parse(row)
    }

    private static func parse(_ row: [String: Any]) -> Food? {
        let name = trimmedFoodText(FoodJSON.string(row["description"]) ?? "")
        guard !name.isEmpty, let nutrients = row["foodNutrients"] as? [Any] else { return nil }
        var byNumber: [String: Double] = [:]
        for case let nutrient as [String: Any] in nutrients {
            let number = FoodJSON.string(nutrient["nutrientNumber"]) ?? ""
            byNumber[number] = FoodJSON.number(nutrient["value"])
        }
        guard let carbs = byNumber["205"] else { return nil }
        func value(_ number: String) -> Double { byNumber[number] ?? 0 }
        let per100 = [carbs, value("291"), value("269"), value("203"), value("204"), value("208")]
        let measure = (row["foodMeasures"] as? [Any])?.first as? [String: Any]
        let label = FoodJSON.string(measure?["disseminationText"]).flatMap { text in
            trimmedFoodText(text).isEmpty || text == "Quantity not specified" ? nil : text
        }
        let lower = name.lowercased()
        let scalars = lower.unicodeScalars
        let first = String(scalars.prefix(1)).uppercased()
        return Food(
            name: first + String(scalars.dropFirst()), brand: "USDA", per100: per100,
            servingGrams: FoodJSON.positive(measure?["gramWeight"]), servingLabel: label
        )
    }
}

/// Search and barcode requests and responses for Open Food Facts.
public enum OpenFoodFacts {
    private static let fields = "code,product_name,product_name_en,product_name_ar,brands,nutriments,serving_quantity,product_quantity,image_front_small_url"
    private static let agent = "Sukoon/0.7 (Android; github.com/khairyKY/sukoon)"

    /// Includes Egyptian barcodes as well as products tagged with Egypt.
    public static func search(_ query: String, egyptOnly: Bool) -> URLRequest {
        let filter = egyptOnly ? " (countries_tags:\"en:egypt\" OR code:622*)" : ""
        let query = enc(trimmedFoodText(query) + filter)
        return request("https://search.openfoodfacts.org/search?page_size=25&langs=ar,en&fields=\(fields)&q=\(query)")
    }

    public static func lookup(_ code: String) -> URLRequest {
        request("https://world.openfoodfacts.org/api/v2/product/\(enc(code))?fields=\(fields)")
    }

    /// A barcode can have a name or photo even when its nutrients are missing.
    public struct Lookup: Equatable, Sendable {
        public let food: Food?
        public let name: String?
        public let brand: String?
        public let imageUrl: String?

        public init(food: Food?, name: String? = nil, brand: String? = nil, imageUrl: String? = nil) {
            self.food = food; self.name = name; self.brand = brand; self.imageUrl = imageUrl
        }
    }

    /// Parses search hits, keeping the first food for each key.
    public static func parseSearch(_ data: Data) throws -> [Food] {
        let json = try FoodJSON.object(data)
        let rows = json["hits"] as? [Any] ?? []
        var seen: Set<String> = []
        return rows.compactMap { row in
            guard let row = row as? [String: Any], let food = parse(row),
                  seen.insert(food.key).inserted else { return nil }
            return food
        }
    }

    public static func parseLookup(_ data: Data) throws -> Lookup {
        let json = try FoodJSON.object(data)
        let status = FoodJSON.number(json["status"])?.rounded(.towardZero)
        guard status == 1, let product = json["product"] as? [String: Any] else { return Lookup(food: nil) }
        return Lookup(
            food: parse(product),
            name: name(in: product, keys: ["product_name", "product_name_ar", "product_name_en"]),
            brand: firstBrand(FoodJSON.string(product["brands"])),
            imageUrl: nonemptyFoodText(FoodJSON.string(product["image_front_small_url"]))
        )
    }

    /// Parses one product. A food needs a name and its carbs per 100 g.
    public static func parse(_ data: Data) -> Food? {
        guard let product = try? FoodJSON.object(data) else { return nil }
        return parse(product)
    }

    private static func parse(_ product: [String: Any]) -> Food? {
        guard let nutrients = product["nutriments"] as? [String: Any],
              let carbs = FoodJSON.number(nutrients["carbohydrates_100g"]),
              let name = name(in: product, keys: ["product_name", "product_name_en", "product_name_ar"])
        else { return nil }

        func number(_ key: String) -> Double? { FoodJSON.number(nutrients[key]) }
        let brand: String?
        if let brands = product["brands"] as? [Any] {
            brand = nonemptyFoodText(trimmedFoodText(FoodJSON.string(brands.first) ?? ""))
        } else {
            brand = firstBrand(FoodJSON.string(product["brands"]))
        }
        let kcal = number("energy-kcal_100g") ?? number("energy_100g").map { $0 / 4.184 } ?? 0
        let per100 = [
            carbs, number("fiber_100g") ?? 0, number("sugars_100g") ?? 0,
            number("proteins_100g") ?? 0, number("fat_100g") ?? 0, kcal,
        ]
        return Food(
            name: name, brand: brand, code: nonemptyFoodText(FoodJSON.string(product["code"])), per100: per100,
            servingGrams: FoodJSON.positive(product["serving_quantity"]),
            packageGrams: FoodJSON.positive(product["product_quantity"]),
            imageUrl: nonemptyFoodText(FoodJSON.string(product["image_front_small_url"]))
        )
    }

    private static func name(in product: [String: Any], keys: [String]) -> String? {
        keys.compactMap { nonemptyFoodText(trimmedFoodText(FoodJSON.string(product[$0]) ?? "")) }.first
    }

    private static func firstBrand(_ text: String?) -> String? {
        let first = (text ?? "").prefix { $0 != "," }
        return nonemptyFoodText(trimmedFoodText(String(first)))
    }

    fileprivate static func enc(_ text: String) -> String {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._*")
        return text.addingPercentEncoding(withAllowedCharacters: safe)!
            .replacingOccurrences(of: "%20", with: "+")
    }

    fileprivate static func request(_ url: String) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!, timeoutInterval: 8)
        request.httpMethod = "GET"
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        return request
    }
}

/// Remembered foods, most recently used first.
public struct MyFoods: Equatable, Sendable {
    private var foods: [Food]

    public init(foods: [Food] = []) { self.foods = foods }

    /// Reads the Android foods array from bytes supplied by the app.
    public init(data: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: data), let rows = json as? [Any] else {
            foods = []
            return
        }
        foods = rows.compactMap { row in
            guard let row = row as? [String: Any] else { return nil }
            return Self.read(row)
        }
    }

    public func all() -> [Food] { foods }

    public func search(_ query: String) -> [Food] {
        let query = trimmedFoodText(query)
        guard !query.isEmpty else { return foods }
        return foods.filter { food in
            food.name.range(of: query, options: .caseInsensitive) != nil ||
                food.brand?.range(of: query, options: .caseInsensitive) != nil
        }
    }

    public func byCode(_ code: String) -> Food? { foods.first { $0.code == code } }

    /// Moves the food to the front and keeps its latest amount.
    public mutating func remember(_ item: PlateItem) {
        var food = item.food
        food.lastAmount = item.amount
        foods.removeAll { $0.key == food.key }
        foods.insert(food, at: 0)
        if foods.count > 200 { foods.removeLast(foods.count - 200) }
    }

    /// Encodes the Android foods array for the app to store.
    public func encoded() throws -> Data {
        try JSONSerialization.data(withJSONObject: foods.map { Self.write($0) })
    }

    private static func read(_ row: [String: Any]) -> Food? {
        guard let name = FoodJSON.string(row["name"]), let values = row["per100"] as? [Any] else { return nil }
        let per100 = values.compactMap { FoodJSON.number($0) }
        guard per100.count == values.count else { return nil }
        func text(_ key: String) -> String? { nonemptyFoodText(FoodJSON.string(row[key])) }
        return Food(
            name: name, brand: text("brand"), code: text("code"), per100: per100,
            servingGrams: FoodJSON.number(row["serving"]), packageGrams: FoodJSON.number(row["package"]),
            own: FoodJSON.boolean(row["own"]), lastAmount: FoodJSON.number(row["last"]),
            imageUrl: text("image"), servingLabel: text("servingLabel")
        )
    }

    private static func write(_ food: Food) -> [String: Any] {
        var row: [String: Any] = ["name": food.name, "per100": food.per100, "own": food.own]
        let strings = ["brand": food.brand, "code": food.code, "image": food.imageUrl, "servingLabel": food.servingLabel]
        let numbers = ["serving": food.servingGrams, "package": food.packageGrams, "last": food.lastAmount]
        for (key, value) in strings.compactMapValues({ $0 }) { row[key] = value }
        for (key, value) in numbers.compactMapValues({ $0 }) { row[key] = value }
        return row
    }
}

/// Quick amounts in grams or portions, with keys for the app's portion labels.
public func portions(_ food: Food) -> [(label: String?, amount: Double)] {
    let multiples = [0.5, 1.0, 1.5, 2.0]
    if food.own { return multiples.map { (nil, $0) } }
    if food.servingLabel != nil, let serving = food.servingGrams {
        return multiples.map { ("dish", serving * $0) }
    }
    if let package = food.packageGrams {
        let quarter = package / 4
        var amounts: [(label: String?, amount: Double)] = [("¼", quarter), ("½", package / 2), ("1", package)]
        if let serving = food.servingGrams, serving < quarter || serving > package {
            amounts.append(("serving", serving))
        }
        return amounts
    }
    if let serving = food.servingGrams { return [("serving", serving), (nil, 100), (nil, 200)] }
    return [(nil, 50), (nil, 100), (nil, 150), (nil, 200)]
}

/// Searches the dishes catalog supplied by the app, using both languages and aliases.
public enum Dishes {
    public static func search(_ query: String, arabic: Bool, data: Data) -> [Food] {
        let query = normalize(query)
        guard query.utf16.count >= 2 else { return [] }
        let words = query.split(separator: " ").filter {
            $0.utf16.count >= 2 && $0 != "و" && $0 != "and" && $0 != "with" && $0 != "ب"
        }
        guard !words.isEmpty, let json = try? JSONSerialization.jsonObject(with: data),
              let rows = json as? [Any] else { return [] }

        var foods: [Food] = []
        for row in rows {
            guard let dish = row as? [String: Any], let values = dish["per100"] as? [Any] else { return [] }
            let en = FoodJSON.string(dish["en"])
            let ar = FoodJSON.string(dish["ar"])
            guard let name = (arabic ? nonemptyFoodText(ar) ?? en : en) else { return [] }
            let aliases = (dish["aliases"] as? [Any] ?? []).compactMap { FoodJSON.string($0) }
            let names = normalize(([en ?? "", ar ?? ""] + aliases).joined(separator: " | "))
            guard foods.count < 15, words.contains(where: { names.contains(String($0)) }) else { continue }

            let portion = dish["portion"] as? [String: Any]
            let label = nonemptyFoodText(FoodJSON.string(portion?[arabic ? "ar" : "en"])).map { text in
                trimmedFoodText(text.hasPrefix("1 ") ? String(text.dropFirst(2)) : text)
            }
            let per100 = (0..<6).map { index in
                index < values.count ? FoodJSON.number(values[index]) ?? 0 : 0
            }
            foods.append(Food(
                name: name, per100: per100, servingGrams: FoodJSON.positive(portion?["grams"]),
                servingLabel: label
            ))
        }
        return foods
    }

    /// Folds common Arabic spelling variants and removes vowel marks.
    public static func normalize(_ text: String) -> String {
        let text = text.lowercased()
            .replacingOccurrences(of: #"[\u064B-\u0652\u0640]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "ة", with: "ه")
            .replacingOccurrences(of: "أ", with: "ا")
            .replacingOccurrences(of: "إ", with: "ا")
            .replacingOccurrences(of: "آ", with: "ا")
            .replacingOccurrences(of: "ى", with: "ي")
            .replacingOccurrences(of: #"[ \t\n\u000B\f\r]+"#, with: " ", options: .regularExpression)
        return trimmedFoodText(text)
    }
}

private func trimmedFoodText(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
}

private func nonemptyFoodText(_ text: String?) -> String? {
    guard let text, !text.isEmpty else { return nil }
    return text
}

private enum FoodJSON {
    static func object(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        return object
    }

    static func string(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let number = value as? NSNumber {
            if isBoolean(number) { return number.boolValue ? "true" : "false" }
            return number.stringValue
        }
        guard let value, JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: .withoutEscapingSlashes)
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func number(_ value: Any?) -> Double? {
        let result: Double?
        if let number = value as? NSNumber, !isBoolean(number) {
            result = number.doubleValue
        } else if let text = value as? String {
            result = Double(trimmedFoodText(text))
        } else {
            result = nil
        }
        guard let result, !result.isNaN else { return nil }
        return result
    }

    static func positive(_ value: Any?) -> Double? {
        guard let number = number(value), number > 0 else { return nil }
        return number
    }

    static func boolean(_ value: Any?) -> Bool {
        if let number = value as? NSNumber, isBoolean(number) { return number.boolValue }
        return (value as? String)?.lowercased() == "true"
    }

    private static func isBoolean(_ number: NSNumber) -> Bool {
        type(of: number) == type(of: NSNumber(value: true))
    }
}

/// A meal's nutrients beyond its carbs.
public struct Nutrients: Equatable, Sendable {
    public let fiber: Double?
    public let sugar: Double?
    public let protein: Double?
    public let fat: Double?
    public let kcal: Double?

    public init(fiber: Double? = nil, sugar: Double? = nil, protein: Double? = nil, fat: Double? = nil, kcal: Double? = nil) {
        self.fiber = fiber; self.sugar = sugar; self.protein = protein; self.fat = fat; self.kcal = kcal
    }
}

/// An entry being edited, with the rapid insulin already taken for a meal when supplied.
public struct EntryDraft: Equatable, Sendable {
    public let type: LogEntry.Kind
    public let amount: Double?
    public let note: String?
    public let at: Date
    public let photos: [Data]
    public let insulin: Double?
    public let preBolusMinutes: Int
    public let nutrients: Nutrients?
    /// The raw value for the injection site.
    public let site: String?
    /// The raw value for the fingertip.
    public let finger: String?
    public let mealId: UUID?
    public let treatment: Bool

    public init(
        type: LogEntry.Kind, amount: Double? = nil, note: String? = nil, at: Date, photos: [Data] = [],
        insulin: Double? = nil, preBolusMinutes: Int = 0, nutrients: Nutrients? = nil,
        site: String? = nil, finger: String? = nil, mealId: UUID? = nil, treatment: Bool = false
    ) {
        self.type = type; self.amount = amount; self.note = note; self.at = at; self.photos = photos
        self.insulin = insulin; self.preBolusMinutes = preBolusMinutes; self.nutrients = nutrients
        self.site = site; self.finger = finger; self.mealId = mealId; self.treatment = treatment
    }
}

/// The amount pad, with at most one decimal place.
public enum Keypad {
    public static let DELETE = "del"
    public static let POINT = "."

    public static func press(_ current: String, _ key: String, decimals: Bool, maxWhole: Int) -> String {
        switch key {
        case DELETE: return String(current.dropLast())
        case POINT:
            guard decimals, !current.contains(".") else { return current }
            return (current.isEmpty ? "0" : current) + POINT
        default:
            let next = (current == "0" ? "" : current) + key
            let parts = next.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
            let whole = parts.first?.utf16.count ?? 0
            let fraction = parts.count == 2 ? parts[1].utf16.count : 0
            return whole > maxWhole || fraction > 1 ? current : next
        }
    }
}

/// One logbook row, with any rapid doses grouped under its meal.
public struct EntryGroup: Equatable, Sendable {
    public let main: LogEntry
    public let insulin: [LogEntry]

    public init(main: LogEntry, insulin: [LogEntry] = []) {
        self.main = main; self.insulin = insulin
    }
}

/// Groups doses with their linked meal or the nearest meal in the dose window.
public func groupEntries(_ newestFirst: [LogEntry]) -> [EntryGroup] {
    let meals = newestFirst.filter { $0.kind == .carb }
    let mealIds = Set(meals.map(\.id))
    var dosesOf: [UUID: [LogEntry]] = [:]
    var nested: Set<UUID> = []
    for dose in newestFirst where dose.kind == .insulin {
        let mealId: UUID?
        if let linked = dose.mealId, mealIds.contains(linked) {
            mealId = linked
        } else {
            let doseAt = entryMilliseconds(dose.at)
            let candidates = meals.filter { meal in
                (-3_600_000...1_800_000).contains(doseAt - entryMilliseconds(meal.at))
            }
            mealId = candidates.min {
                abs(doseAt - entryMilliseconds($0.at)) < abs(doseAt - entryMilliseconds($1.at))
            }?.id
        }
        if let mealId {
            dosesOf[mealId, default: []].append(dose)
            nested.insert(dose.id)
        }
    }
    return newestFirst.filter { !nested.contains($0.id) }.map { entry in
        let doses = (dosesOf[entry.id] ?? []).sorted { entryMilliseconds($0.at) < entryMilliseconds($1.at) }
        return EntryGroup(main: entry, insulin: doses)
    }
}

/// A meal's starting reading, peak and return to 180 or below.
public struct MealResponse: Equatable, Sendable {
    public let start: Int
    public let peak: Int
    public let peakAt: Date
    public let backInRangeAt: Date?
    public let stillRising: Bool

    public init(start: Int, peak: Int, peakAt: Date, backInRangeAt: Date?, stillRising: Bool) {
        self.start = start; self.peak = peak; self.peakAt = peakAt
        self.backInRangeAt = backInRangeAt; self.stillRising = stillRising
    }
}

/// Needs a reading within 15 minutes of the meal and at least three in the following four hours.
public func mealResponse(_ readings: [Reading], mealAt: Date, now: Date) -> MealResponse? {
    func seconds(_ reading: Reading) -> Double { floor(mealAt.timeIntervalSince(reading.at)) }
    let near = readings.filter { abs((seconds($0) / 60).rounded(.towardZero)) <= 15 }
    guard let start = near.min(by: { abs(seconds($0)) < abs(seconds($1)) }) else { return nil }

    let end = mealAt.addingTimeInterval(4 * 3600)
    let after = readings.filter { $0.at > mealAt && $0.at <= end }
    guard after.count >= 3 else { return nil }
    var peakIndex = 0
    for index in after.indices.dropFirst() where after[index].mgDl > after[peakIndex].mgDl {
        peakIndex = index
    }
    let peak = after[peakIndex]
    let back = peak.mgDl > 180 ? after.first { $0.at > peak.at && $0.mgDl <= 180 }?.at : nil
    return MealResponse(
        start: start.mgDl, peak: peak.mgDl, peakAt: peak.at, backInRangeAt: back,
        stillRising: peakIndex == after.count - 1 && now < end
    )
}

/// Up to three distinct recent Sukoon entries that have an amount and can be repeated.
public func recentRepeats(_ newestFirst: [LogEntry]) -> [LogEntry] {
    var repeats: [LogEntry] = []
    for entry in newestFirst where entry.source == nil && entry.kind != .fingerstick && entry.kind != .note {
        guard let value = entry.value else { continue }
        let duplicate = repeats.contains { other in
            guard other.kind == entry.kind, other.note == entry.note, let previous = other.value else { return false }
            return previous.bitPattern == value.bitPattern || (previous.isNaN && value.isNaN)
        }
        if !duplicate { repeats.append(entry) }
        if repeats.count == 3 { break }
    }
    return repeats
}

/// A named meal logged at least twice, with its usual carbs and most recent nearby dose.
public struct UsualMeal: Equatable, Sendable {
    public let name: String
    public let carbs: Double
    public let times: Int
    public let last: LogEntry
    public let lastDose: Double?

    public init(name: String, carbs: Double, times: Int, last: LogEntry, lastDose: Double?) {
        self.name = name; self.carbs = carbs; self.times = times; self.last = last; self.lastDose = lastDose
    }
}

/// Up to six meals from the last 60 days, ordered by how often they were logged.
public func usualMeals(_ newestFirst: [LogEntry], now: Date) -> [UsualMeal] {
    let since = entryMilliseconds(now.addingTimeInterval(-60 * 24 * 3600))
    func name(_ entry: LogEntry) -> String { trimmedFoodText(entry.note ?? "") }

    let meals = newestFirst.filter {
        $0.kind == .carb && !$0.treatment && ($0.value ?? 0) > 0 &&
            !name($0).isEmpty && entryMilliseconds($0.at) > since
    }
    let doses = newestFirst.filter { $0.kind == .insulin }
    var groups = Dictionary(grouping: meals) { name($0).lowercased() }
    var usual: [UsualMeal] = []
    for meal in meals {
        guard let group = groups.removeValue(forKey: name(meal).lowercased()), group.count >= 2,
              let last = group.max(by: { entryMilliseconds($0.at) < entryMilliseconds($1.at) }) else { continue }
        let carbs = group.compactMap(\.value).sorted()
        let lastAt = entryMilliseconds(last.at)
        func distance(_ dose: LogEntry) -> Double { abs(entryMilliseconds(dose.at) - lastAt) }
        let lastDose = doses.filter { distance($0) <= 30 * 60_000 }
            .min { distance($0) < distance($1) }?.value
        usual.append(UsualMeal(
            name: name(last), carbs: carbs[carbs.count / 2], times: group.count, last: last, lastDose: lastDose
        ))
    }
    return Array(usual.sorted { $0.times > $1.times }.prefix(6))
}

/// The day's carbs and its rapid and long-acting insulin in the given time zone.
public func todayTotals(_ events: [LogEntry], now: Date, zone: TimeZone = .current) -> (carbs: Double, insulin: Double) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    var carbs = 0.0
    var insulin = 0.0
    for event in events where calendar.isDate(event.at, inSameDayAs: now) {
        switch event.kind {
        case .carb: carbs += event.value ?? 0
        case .insulin, .basal: insulin += event.value ?? 0
        default: break
        }
    }
    return (carbs, insulin)
}

private func entryMilliseconds(_ at: Date) -> Double {
    floor(at.timeIntervalSince1970 * 1000)
}

/// Applies the caller's shared rich-meal rule to the entry's fat and protein.
public func slowMeal(fat: Double?, protein: Double?, richMeal: (Double?, Double?) -> Bool) -> Bool {
    richMeal(fat, protein)
}

/// The plate's totals in Food.per100 order.
public func plateSums(_ plate: [PlateItem]) -> [Double] {
    plate.reduce(Array(repeating: 0.0, count: 6)) { totals, item in
        zip(totals, item.sums).map { $0.0 + $0.1 }
    }
}

/// A food described as one portion, with any nutrients supplied for that portion.
public func portion(_ name: String, carbs: Double, protein: Double? = nil, fat: Double? = nil, kcal: Double? = nil) -> PlateItem {
    let per100 = [carbs, 0, 0, protein ?? 0, fat ?? 0, kcal ?? 0]
    return PlateItem(food: Food(name: name, per100: per100, own: true), amount: 1)
}

/// Foods said together, with any single rapid dose and the remaining entries.
public struct EatPlan: Equatable, Sendable {
    public let plate: [PlateItem]
    public let insulin: Double?
    public let rest: [VoiceEntry]

    public init(plate: [PlateItem], insulin: Double?, rest: [VoiceEntry]) {
        self.plate = plate; self.insulin = insulin; self.rest = rest
    }

    /// The spoken entry fields used by the eat box.
    public struct VoiceEntry: Equatable, Sendable {
        public let type: LogEntry.Kind
        public let amount: Double?
        public let name: String?
        public let estimated: Bool
        public let protein: Double?
        public let fat: Double?
        public let kcal: Double?
        public let treatment: Bool

        public init(
            _ type: LogEntry.Kind, _ amount: Double? = nil, _ name: String? = nil,
            estimated: Bool = false, protein: Double? = nil, fat: Double? = nil, kcal: Double? = nil,
            treatment: Bool = false
        ) {
            self.type = type; self.amount = amount; self.name = name; self.estimated = estimated
            self.protein = protein; self.fat = fat; self.kcal = kcal; self.treatment = treatment
        }
    }
}

/// Makes a plate from the foods and attaches a rapid dose only when exactly one was said with them.
public func eatPlan(_ entries: [EatPlan.VoiceEntry], unnamed: String) -> EatPlan {
    let foods = entries.filter { $0.type == .carb && !$0.treatment }
    let doses = entries.indices.filter { entries[$0].type == .insulin }
    let doseIndex = !foods.isEmpty && doses.count == 1 ? doses.first : nil
    let plate = foods.map {
        portion($0.name ?? unnamed, carbs: $0.amount ?? 0, protein: $0.protein, fat: $0.fat, kcal: $0.kcal)
    }
    let rest = entries.indices.compactMap { index -> EatPlan.VoiceEntry? in
        let entry = entries[index]
        guard index != doseIndex, entry.type != .carb || entry.treatment else { return nil }
        return entry
    }
    return EatPlan(plate: plate, insulin: doseIndex.flatMap { entries[$0].amount }, rest: rest)
}

/// Splits a photo estimate into named foods and shares the other nutrients by carbs.
public func photoPlate(_ estimate: CarbEstimate) -> [PlateItem] {
    let items = estimate.items.filter { !trimmedFoodText($0.name).isEmpty }
    let total = items.reduce(0.0) { $0 + Double($1.carbsGrams) }
    let protein = estimate.proteinGrams.map { Double($0) }
    let fat = estimate.fatGrams.map { Double($0) }
    let kcal = estimate.kcal.map { Double($0) }
    guard items.count >= 2, total > 0 else {
        return [portion(estimate.title, carbs: Double(estimate.carbsGrams), protein: protein, fat: fat, kcal: kcal)]
    }
    return items.map { item in
        let carbs = Double(item.carbsGrams)
        let share = carbs / total
        return portion(
            item.name, carbs: carbs, protein: protein.map { $0 * share },
            fat: fat.map { $0 * share }, kcal: kcal.map { $0 * share }
        )
    }
}

/// Sets the carbs by scaling the amount or making one portion with the new carb total.
public func withCarbs(_ item: PlateItem, grams: Double) -> PlateItem {
    var sums = item.sums
    let carbs = sums[Food.CARBS]
    if carbs > 0, grams > 0 {
        return PlateItem(food: item.food, amount: item.amount * grams / carbs)
    }
    sums[Food.CARBS] = grams
    var food = item.food
    food.per100 = sums
    food.own = true
    food.lastAmount = nil
    return PlateItem(food: food, amount: 1)
}
