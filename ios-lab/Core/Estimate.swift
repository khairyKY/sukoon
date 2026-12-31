import Foundation

/// A food whose carbs were estimated: from a photo, or from what you said or typed.
public struct EstimatedFood: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public var item: PlateItem
    /// "a small plate, about 200 g"
    public let portion: String?
    /// The grams it likely lies between; nil when no sensible range came back.
    public private(set) var range: ClosedRange<Double>?
    /// False once you gave the grams yourself, now or in what you said.
    public private(set) var guessed: Bool

    public init(item: PlateItem, portion: String? = nil, range: ClosedRange<Double>? = nil, guessed: Bool = true) {
        self.item = item; self.portion = portion; self.range = range; self.guessed = guessed
    }

    public var carbs: Double { item.sums[Food.CARBS] }

    public mutating func fix(_ grams: Double) {
        item = withCarbs(item, grams: grams)
        range = nil
        guessed = false
    }
}

/// One estimate, whichever way in: foods for the plate, and whatever else was said. A dose is only ever repeated back, never put in a box.
public struct Estimate: Equatable, Sendable {
    public var foods: [EstimatedFood]
    public var said: [VoiceEntry]
    /// What could be off most.
    public var doubt: String?

    public init(foods: [EstimatedFood], said: [VoiceEntry] = [], doubt: String? = nil) { self.foods = foods; self.said = said; self.doubt = doubt }

    /// Added to Android's own prompts: the range behind each number, and the portion it assumed.
    private static func ranges(_ list: String, arabic: Bool) -> String {
        """
        \n\nFor every food in "\(list)" also give "min_g" and "max_g": the grams of carbohydrate it very likely lies between, \
        honestly wide when size, oil, sugar or filling can't be known; and "portion": the amount you assumed, as a few words \
        in \(arabic ? "Egyptian Arabic" : "English") such as "a small plate, about 200 g".
        """
    }
    public static func photoPrompt(arabic: Bool) -> String { AiPrompts.carbSystemPrompt(arabic: arabic) + ranges("items", arabic: arabic) }
    public static func wordsPrompt(arabic: Bool) -> String { VoiceLog.systemPrompt() + ranges("entries", arabic: arabic) }

    public static func photo(_ reply: String) throws -> Estimate {
        let read = try CarbEstimate.parse(reply)
        let extras = try rows(reply, "items")
        let foods = photoPlate(read).map { item -> EstimatedFood in
            let row = extras.first { AiJSON.string($0["name"]) == item.food.name } ?? (extras.count == 1 ? extras[0] : nil)
            return food(item, row)
        }
        return Estimate(foods: foods, doubt: aiTrim(read.note).isEmpty ? nil : read.note)
    }

    public static func words(_ reply: String, unnamed: String) throws -> Estimate {
        let all = try VoiceLog.parse(reply)
        let extras = try rows(reply, "entries").filter { AiJSON.string($0["type"]) == "carbs" }
        let foods = all.filter { $0.type == .carb && !$0.treatment }.map { entry -> EstimatedFood in
            let item = portion(entry.name ?? unnamed, carbs: entry.amount ?? 0, protein: entry.protein, fat: entry.fat, kcal: entry.kcal)
            guard entry.estimated else { return EstimatedFood(item: item, guessed: false) }
            return food(item, extras.first { aiTrim(AiJSON.string($0["name"])) == entry.name })
        }
        return Estimate(foods: foods, said: all.filter { $0.type != .carb || $0.treatment })
    }

    private static func rows(_ reply: String, _ key: String) throws -> [AiJSON.Object] {
        (try AiJSON.object(AiJSON.unfenced(reply))[key] as? [Any] ?? []).compactMap { $0 as? AiJSON.Object }
    }

    private static func food(_ item: PlateItem, _ row: AiJSON.Object?) -> EstimatedFood {
        let carbs = item.sums[Food.CARBS], size = aiTrim(AiJSON.string(row?["portion"]))
        var range: ClosedRange<Double>?
        // A range that doesn't hold its own number is worth nothing.
        if let low = AiJSON.bounded(row?["min_g"], 0...1000), let high = AiJSON.bounded(row?["max_g"], 0...1000), low < high, (low...high).contains(carbs) { range = low...high }
        return EstimatedFood(item: item, portion: size.isEmpty ? nil : size, range: range)
    }

    /// Both ends added up; nil while any guessed food has no range, so the total never looks surer than its parts.
    public static func range(_ foods: [EstimatedFood]) -> ClosedRange<Double>? {
        guard foods.contains(where: \.guessed), foods.allSatisfy({ !$0.guessed || $0.range != nil }) else { return nil }
        func sum(_ end: (ClosedRange<Double>) -> Double) -> Double { foods.reduce(0) { $0 + ($1.range.map(end) ?? $1.carbs) } }
        return sum(\.lowerBound)...sum(\.upperBound)
    }
}
