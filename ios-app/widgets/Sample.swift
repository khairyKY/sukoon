import Foundation

/// Made-up readings, for the widget gallery and the pictures.
enum Sample {
    static func steady(_ now: Date) -> [Reading] { day(now, ending: 112, trend: 0, minutesAgo: 2) }

    static func day(_ now: Date, ending: Int, trend: Int, minutesAgo: Double) -> [Reading] {
        stride(from: 600.0, through: 0, by: -5).map { m in
            let wave = 128 + 45 * sin(m / 47), near = max(0, 1 - m / 45) // the last 45 minutes lead to the ending
            return Reading(at: now.addingTimeInterval(-(m + minutesAgo) * 60), value: Int(wave * (1 - near) + Double(ending) * near), trend: trend)
        }
    }
}
