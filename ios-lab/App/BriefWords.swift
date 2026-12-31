import SukoonCore
import SwiftUI

/// Android's words for the message on Now, and for its one step.
extension Brief {
    var words: (title: String, body: String) {
        func u(_ units: Double) -> String { String(format: "%.1f", units) }
        func working(_ units: Double) -> String { units > 0 ? " " + S("home_insulin_working", u(units)) : "" }
        switch self {
        case .headingLow(let minutes, let insulin): return (S("home_brief_heading_low_title"), SP("home_brief_heading_low_body", minutes) + working(insulin))
        case .veryHighFor(let minutes, let insulin): return (S("home_brief_very_high_title"), S("home_brief_very_high_body", length(minutes)) + working(insulin))
        case .rebound(let at): return (S("home_brief_rebound_title"), S("home_brief_rebound_body", time(at)))
        case .insulinWorking(let units): return (S("home_brief_insulin_title"), S("home_insulin_working", u(units)))
        case .highFor(let minutes, _): return (S("home_brief_high_title"), minutes < 5 ? S("home_brief_high_just_now") : S("home_brief_high_body", length(minutes)))
        case .afterMeal(let grams, let at): return (S("home_brief_meal_title"), grams.map { S("home_brief_meal_body_grams", $0, time(at)) } ?? S("home_brief_meal_body", time(at)))
        case .lateRise(let at, let protein, let fat):
            let body = protein != nil && fat != nil ? S("home_brief_late_both", time(at), protein!, fat!) : protein != nil ? S("home_brief_late_protein", time(at), protein!, fat ?? 0) : S("home_brief_late_fat", time(at), fat ?? 0, fat ?? 0)
            return (S("home_brief_late_title"), body)
        case .backFromLow(let at): return (S("home_brief_back_title"), S("home_brief_back_body", time(at)))
        case .dawnRise: return (S("home_brief_dawn_title"), S("home_brief_dawn_body"))
        case .risingNoMeal: return (S("home_brief_rising_title"), S("home_brief_rising_body"))
        case .bedtime(let mgDl, let insulin): return (S("home_brief_bedtime_title"), insulin ? S("home_brief_bedtime_insulin", mgDl) : S("home_brief_bedtime_falling", mgDl))
        case .activeToday: return (S("home_brief_active_title"), S("home_brief_active_body"))
        case .newSensor: return (S("home_brief_new_sensor_title"), S("home_brief_new_sensor_body"))
        case .quietNight: return (S("home_brief_quiet_night_title"), S("home_brief_quiet_night_body"))
        case .goodNight: return (S("home_brief_good_night_title"), S("home_brief_good_night_body"))
        case .inRangeFor(let minutes): return (S("home_brief_streak_title"), S("home_brief_streak_body", length(minutes)))
        case .goodDay(let percent): return (S("home_brief_good_day_title"), S("home_brief_good_day_body", percent))
        case .steady(let variant):
            switch variant % 4 {
            case 0: return (S("home_brief_steady_0_title"), S("home_brief_steady_0_body"))
            case 1: return (S("home_brief_steady_1_title"), S("home_brief_steady_1_body"))
            case 2: return (S("home_brief_steady_2_title"), S("home_brief_steady_2_body"))
            default: return (S("home_brief_steady_3_title"), S("home_brief_steady_3_body"))
            }
        case .breakFastHigh: return (S("home_brief_break_fast_high_title"), S("home_brief_break_fast_high_body"))
        case .fastCheck(let mgDl): return (S("home_brief_fast_check_title", mgDl), S("home_brief_fast_check_body"))
        case .ketones(let mmol, let band):
            let body = switch band {
            case .danger: S("home_brief_ketones_danger")
            case .high: S("home_brief_ketones_high")
            default: S("home_brief_ketones_raised")
            }
            return (S("home_brief_ketones_title", u(mmol)), body)
        case .ketonesDue: return (S("home_brief_ketones_due_title"), S("home_brief_ketones_due_body"))
        case .low, .treated: return ("", "") // the low screen words these
        }
    }
}

extension Step {
    var words: String {
        switch self {
        case .fastCarbs, .recheck, .carbsReady: S("home_step_carbs_ready")
        case .ketones: S("home_step_ketones")
        case .water: S("home_step_water")
        case .waterWalk: S("home_step_water_walk")
        case .dontStack: S("home_step_dont_stack")
        case .letItSettle: S("home_step_let_it_settle")
        case .logMeal: S("home_step_log_meal")
        case .snackIfMealFar: S("home_step_snack")
        case .carbsByBed: S("home_step_carbs_by_bed")
        case .carbsWithYou: S("home_step_carbs_with_you")
        case .bedtimeSnack: S("home_step_bedtime_snack")
        case .fingerprickFirst: S("home_step_fingerprick")
        case .breakFast: S("home_step_break_fast")
        case .recheckHour: S("home_step_recheck_hour")
        case .urgentCare: S("home_step_urgent_care")
        case .extraInsulin: S("home_step_extra_insulin")
        }
    }
}

/// "35 min", "2 h", "3 d 4 h", as Android says it.
func length(_ minutes: Int) -> String {
    let m = max(minutes, 0)
    return m >= 1440 ? S("life_in_days", m / 1440, m % 1440 / 60) : m >= 60 ? SP("life_in_hours", m / 60) : SP("life_in_minutes", m)
}
/// 90 stays "90 min"; whole hours are hours.
func choiceLength(_ minutes: Int) -> String { minutes % 60 == 0 ? length(minutes) : SP("life_in_minutes", minutes) }
/// "1,240"
func grouped(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0)).locale(Locale(identifier: "en_US"))) }

extension HomeStat {
    var label: String {
        switch self {
        case .kcal: S("stat_kcal")
        case .carbs: S("stat_carbs")
        case .protein: S("stat_protein")
        case .fat: S("stat_fat")
        case .rapid: S("stat_rapid")
        case .long: S("stat_long")
        case .tir: S("stat_tir")
        case .average: S("stat_avg")
        case .lows: S("stat_lows")
        case .steps: S("stat_steps")
        case .water: S("stat_water")
        }
    }
    var unit: String {
        switch self {
        case .kcal: S("entry_unit_kcal")
        case .carbs, .protein, .fat: S("logbook_unit_grams")
        case .rapid: S("stat_unit_rapid")
        case .long: S("stat_unit_long")
        case .tir: S("stat_unit_tir")
        case .average: S("home_unit_mgdl")
        case .lows: S("stat_unit_lows")
        case .steps: S("stat_unit_steps")
        case .water: S("stat_unit_water")
        }
    }
    var hint: String? {
        switch self {
        case .kcal: S("stats_hint_kcal")
        case .carbs: S("stats_hint_carbs")
        case .rapid: S("stats_hint_rapid")
        case .tir: S("stats_hint_tir")
        case .average: S("stats_hint_avg")
        case .lows: S("stats_hint_lows")
        case .steps, .water: S("stats_hint_health")
        default: nil
        }
    }
    func text(_ value: Double) -> String { [.rapid, .long, .water].contains(self) ? amount(value) : grouped(value) }
}
