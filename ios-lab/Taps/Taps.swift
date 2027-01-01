import XCTest

/// A finger on the simulator: what a still picture can't show. Made-up numbers only.
final class Taps: XCTestCase {
    private var app: XCUIApplication!

    private func open(_ screen: String = "now", lang: String = "en", demo: String = "calm", alarm: String? = nil) {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demo", demo, "-screen", screen, "-lang", lang, "-AppleLanguages", "(en)"] // the iPhone itself stays in English
        if let alarm { app.launchArguments += ["-alarm", alarm] }
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20))
    }
    private func picture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
    private func tab(_ name: String) -> XCUIElement { app.tabBars.buttons[name].firstMatch }
    private var addButton: XCUIElement { app.buttons["Add entry"].firstMatch }
    private func shown(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.staticTexts[text].firstMatch.waitForExistence(timeout: 6), "\(text) isn't there", file: file, line: line)
    }

    func testAddIsAButtonAndKeepsYourPlace() {
        open()
        tab("You").tap()
        shown("Alarms & sounds")
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.tap()
        shown("Add to your day")
        picture("add")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Add to your day"].firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(tab("You").isSelected)
        shown("Alarms & sounds") // and not an empty page
        picture("after-add")
    }

    func testAStepStaysInTheSameSheet() {
        open()
        addButton.tap()
        shown("Add to your day")
        app.buttons["Rapid insulin"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Add to your day"].firstMatch.waitForNonExistence(timeout: 5))
        sleep(1)
        picture("step")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(tab("Now").waitForExistence(timeout: 5))
        XCTAssertTrue(tab("Now").isSelected)
    }

    func testAPageGrowsFromItsCardAndGoesBack() {
        open("you")
        app.buttons["Alarms & sounds"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars.buttons.firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        picture("page")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Supplies"].firstMatch.waitForExistence(timeout: 5))
    }

    func testTheBarShrinksAndTheNumberStaysClear() {
        open()
        let number = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'mg/dL'")).firstMatch
        XCTAssertTrue(number.exists)
        XCTAssertFalse(number.frame.intersects(app.tabBars.firstMatch.frame))
        picture("bar")
        app.swipeUp()
        sleep(1)
        picture("now-scrolled")
        tab("You").tap()
        shown("Alarms & sounds")
        app.buttons["Alarms & sounds"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Hear each alarm"].firstMatch.waitForExistence(timeout: 6))
        shrinks("bar-small-page")
    }
    /// Apple shrinks the bar only on pages about two screens long or more, so these are long ones.
    /// Down: only the tab you're on is left. Back at the top: all three.
    private func shrinks(_ name: String, line: UInt = #line) {
        app.swipeUp()
        sleep(1)
        picture(name)
        let others = ["Now", "Trends", "You"].filter { tab($0).exists && tab($0).isHittable }
        XCTAssertLessThan(others.count, 3, "the bar didn't shrink: \(app.tabBars.firstMatch.debugDescription)", line: line)
        for _ in 0..<4 where !(tab("Now").exists && tab("Trends").exists) { app.swipeDown(); sleep(1) } // Apple brings it back at the very top
        for name in ["Now", "Trends", "You"] { XCTAssertTrue(tab(name).isHittable, "\(name) didn't come back", line: line) }
    }

    func testArabicChosenInSukoonTurnsTheBarRound() {
        open(lang: "ar")
        let all = app.tabBars.buttons.allElementsBoundByIndex.filter { $0.frame.width > 0 }
        XCTAssertGreaterThanOrEqual(all.count, 3)
        picture("bar-ar")
        let now = app.tabBars.buttons["دلوقتي"].firstMatch, you = app.tabBars.buttons["حسابي"].firstMatch
        if now.exists, you.exists { XCTAssertGreaterThan(now.frame.midX, you.frame.midX) } else { XCTFail("names: \(all.map(\.label))") }
    }

    // MARK: an alarm that sounds can be stopped from wherever you are

    private var stop: XCUIElement { app.buttons["stop-alarm"].firstMatch }
    private func stops(_ place: String, line: UInt = #line) {
        XCTAssertTrue(stop.waitForExistence(timeout: 10), "\(place): no way to stop it", line: line)
        picture("stop-" + place)
        XCTAssertTrue(stop.isHittable, place, line: line)
        stop.tap()
        XCTAssertTrue(stop.waitForNonExistence(timeout: 5), "\(place): it stayed", line: line)
    }

    func testEveryAlarmCanBeStopped() {
        for alarm in ["urgentLow", "low", "goingLow", "high", "signalLoss", "fallingFast", "risingFast"] { open(alarm: alarm); stops(alarm) }
    }
    func testAnAlarmCanBeStoppedFromEveryPlace() {
        for place in ["graph", "you", "reminders", "add", "insulindose"] { open(place, alarm: "high"); stops("high-" + place) }
        open("add", alarm: "urgentLow"); stops("urgentLow-add")
        open(demo: "follow", alarm: "low"); stops("low-followed")
        open(lang: "ar", alarm: "high"); stops("high-ar")
    }
    /// The bar takes its own touches only.
    func testTheRestStillWorksWhileAnAlarmSounds() {
        open(alarm: "high")
        XCTAssertTrue(stop.waitForExistence(timeout: 10))
        XCTAssertTrue(stop.label.contains("High"), stop.label)
        tab("You").tap()
        shown("Alarms & sounds")
        XCTAssertTrue(stop.exists)
        stops("after-moving")
    }

    func testTrendsParts() {
        open("graph")
        for part in ["Logbook", "Insights", "Report", "Graph"] { app.buttons[part].firstMatch.tap() } // faster than it moves
        sleep(1)
        picture("trends")
    }
}
