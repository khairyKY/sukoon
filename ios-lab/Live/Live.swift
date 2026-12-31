import ActivityKit
import SwiftUI

/// What the Live Activity shows, in the words the app chose. In both the app and the widget extension.
struct LiveGlucose: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var value: Int
        /// The SF Symbol of the trend; nil when none was sent.
        var arrow: String?
        var state: String
        /// Said instead of the state once the reading is old.
        var old: String
        var at: Date
        var tone: Tone
    }
    enum Tone: String, Codable, Hashable {
        case low, inRange, high
        var color: Color {
            switch self {
            case .low: Color(red: 0.94, green: 0.63, blue: 0.59)
            case .inRange: Color(red: 0.66, green: 0.83, blue: 0.75)
            case .high: Color(red: 0.90, green: 0.72, blue: 0.47)
            }
        }
    }
    /// Past this iOS greys it out by itself, even when Sukoon isn't running.
    static let fresh: TimeInterval = 10 * 60
}
