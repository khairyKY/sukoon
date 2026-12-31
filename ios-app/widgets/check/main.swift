// The parts that decide what a widget may claim. Run by the workflow on a Mac:
//   swiftc ../sukoon-widget/ios/Store.swift Model.swift check/main.swift -o check.out && ./check.out
import Foundation

func expect(_ ok: Bool, _ what: String) { if !ok { print("FAIL:", what); exit(1) } }
let now = Date(timeIntervalSince1970: 1_800_000_000)
var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
func reading(_ minutesAgo: Double, _ value: Int) -> Reading { Reading(at: now.addingTimeInterval(-minutesAgo * 60), value: value, trend: 0) }
func glucose(_ list: [Reading], _ at: Date = now) -> Glucose { Glucose(list, now: at, calendar: utc)! }

// the feed
let feed = #"[{"sgv":112,"date":1800000000000,"direction":"FortyFiveUp"},{"sgv":108,"date":1799999700000,"direction":"NONE"},{"sgv":0,"date":1799999400000},{"date":5}]"#
let rows = Reading.parse(Data(feed.utf8))!
expect(rows.map(\.value) == [108, 112], "oldest first, nonsense dropped")
expect(rows[1].trend == 1 && rows[0].trend == nil && rows[1].at == now, "trend and time")
expect(Reading.parse(Data(#"{"error":"Unknown token"}"#.utf8)) == nil && Reading.parse(Data("<html>".utf8)) == nil, "an error is not an empty list")
expect(Glucose([], now: now) == nil, "no readings")

// old is never current
expect(glucose([reading(10, 112)]).level == .inRange, "10 minutes is still current")
let old = glucose([reading(10.1, 50)])
expect(old.stale && old.level == nil, "past 10 minutes it has no level")
expect(glucose([reading(-2, 112)]).stale && !glucose([reading(-0.5, 112)]).stale, "a reading from the future isn't current")
let moments = Glucose.moments([reading(4, 112)], now: now)
expect(moments.count == 2 && !glucose([reading(4, 112)], moments[0]).stale && glucose([reading(4, 112)], moments[1]).stale, "the timeline itself turns it old")
expect(Glucose.moments([reading(30, 112)], now: now) == [now], "already old")

// levels, change, today
for (value, level) in [(54, Level.veryLow), (55, .low), (69, .low), (70, .inRange), (180, .inRange), (181, .high)] {
    expect(glucose([reading(1, value)]).level == level, "level of \(value)")
}
expect(glucose([reading(20, 90), reading(6, 100), reading(1, 112)]).delta == 12 && glucose([reading(20, 90), reading(1, 112)]).delta == nil, "change over 5 minutes")
expect(glucose([reading(60 * 24, 300), reading(3, 60), reading(2, 110), reading(1, 120)]).inRangeToday == 67, "today only")

// which shared folder, and whose readings
expect(Store.readingsName("a") != Store.readingsName("b") && !Store.readingsName("secret").contains("secret"), "a file per link, without the link in its name")
let team = "group.com.sukoon.app.ABCDE12345"
let profile = Data([0x30, 0x82, 0xFF]) + Data("""
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Entitlements</key><dict>
<key>com.apple.security.application-groups</key><array><string>group.com.SideStore.SideStore.ABCDE12345</string><string>\(team)</string></array></dict></dict></plist>
""".utf8) + Data([0xFF, 0x00])
expect(Store.groupNames(profile: profile, info: [:]) == [team, Store.group], "the renamed group, from the signing profile")
expect(Store.groupNames(profile: nil, info: ["ALTAppGroups": [team]]) == [team, Store.group], "or from older SideStore's note")
expect(Store.groupNames(profile: Data("junk".utf8), info: [:]) == [Store.group], "or as built")
print("Widgets: all checks pass")
