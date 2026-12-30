# iPhone alarm lab

A test app, not Sukoon. It answers one question: does an iPhone app signed with a free Apple ID make
noise for every low, all night? The laptop plays a made-up sensor, so nobody has to go low.

**Never rely on it.** It knows only the fake sensor, and it can't find a real one: the two use
Bluetooth IDs of their own.

| Part | What it is |
|---|---|
| `Core/` | Decoding, login and alarm rules, the same as the Android app's. `swift test` checks them |
| `App/` | One plain screen, the Bluetooth link, three ways to make noise, a log |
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
