# Sukoon for iPhone

The native iPhone app. It shows your own readings and those of people you follow, from the same account as the
Android app, and keeps a logbook of its own on the iPhone. It replaces the web version in `ios-app/`.

**Not an alarm to rely on.** It sounds only while it is open. The Android phone that holds the sensor stays the real alarm.

**You → For testing** holds the alarm lab (does an app signed with a free Apple ID make noise for every low, all
night? A made-up sensor on the laptop, so nobody has to go low) and the sensor test: a single supervised one, that
needs a hand-over code from the Android phone, a sensor in its last day, and a passed practice on the same version.

| Part | What it is |
|---|---|
| `Core/` | Decoding, login and alarm rules, the same as the Android app's. `swift test` checks them |
| `App/` | The screens (`*View.swift`), the account and readings (`Cloud.swift`), what the screens share (`AppModel.swift`), and the test section |
| `handover/` | Shows the hand-over code on the laptop. `python handover/test_handover.py` checks it |
| `fake/` | The fake sensor for Windows, and the scoring. `python fake/test_sensor.py` checks it |

## A night
1. Laptop: plugged in, sleep off. `python ios-lab/fake/fake_sensor.py --night 20`
2. iPhone: choose what makes noise, Start the test, lock it. It is loud and real: put both in another room.
3. Morning: Stop the test, Share the log to the laptop, then
   `python ios-lab/fake/score.py <laptop log> <phone log>`

The score counts a low the phone never received as missed. It counts the app's own sound only, and
"running" means the player was moving, not that a person would have heard it. AlarmKit and
notifications can't be scored this way: listen, or record the room.

Alarm rules come from Android's `AlarmEngine.kt`, plus the unreleased fix that judges a whole packet at
once. Change the rules and their tests on both sides together.

## A sensor practice
1. Laptop: `python ios-lab/fake/fake_sensor.py`, then type `code`. A code shows for 90 seconds.
2. iPhone: Sensor test, Scan the code, Connect. The first reading takes up to two minutes.
3. Lock the iPhone for 11 minutes. It passes with 8 of the 10 locked minutes.
