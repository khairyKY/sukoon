#!/usr/bin/env bash
# Pictures of every screen on a simulator, with made-up numbers: English and Arabic, day and night. shots/
set -euo pipefail
id=com.sukoon.app; mkdir -p shots
udid="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
phones = [d for r, ds in reversed(json.load(sys.stdin)["devices"].items()) if "iOS" in r for d in ds if d["name"].startswith("iPhone")]
print(next((d for d in phones if "Max" in d["name"] or "Plus" in d["name"]), phones[0])["udid"])')"
xcrun simctl bootstatus "$udid" -b > /dev/null
xcrun simctl install "$udid" "$1"
running() { [[ "$(xcrun simctl spawn "$udid" launchctl list)" == *"$id"* ]]; }
shot() { # look lang demo screen
  xcrun simctl launch --terminate-running-process "$udid" "$id" -demo "$3" -screen "$4" -lang "$2" > /dev/null
  sleep 4
  xcrun simctl io "$udid" screenshot "shots/$2-$1-$3-$4.png" 2> /dev/null
  running || { echo "FAIL: $* stopped the app"; exit 1; }
}
xcrun simctl ui "$udid" appearance light
for lang in en ar; do
  for screen in now add logbook trends you alarms sensor people signin; do shot light $lang calm $screen; done
  shot light $lang low now; shot light $lang urgent now
done
shot light en sample now; shot light en follow now; shot light en old now; shot light en calm empty; shot light en calm change
for screen in now add logbook you alarms people signin; do shot light ar-001 calm $screen; done
shot light ar-001 low now; shot light ar-001 urgent now
xcrun simctl ui "$udid" appearance dark
for screen in now add logbook trends you alarms; do shot dark en calm $screen; done
shot dark en low now; shot dark ar low now
xcrun simctl launch --terminate-running-process "$udid" "$id" -demo calm -screen now -lang en -openLab YES > /dev/null; sleep 5
xcrun simctl io "$udid" screenshot shots/lab.png
# And the way it really starts: nobody signed in, no made-up numbers.
xcrun simctl launch --terminate-running-process "$udid" "$id" > /dev/null; sleep 5
xcrun simctl io "$udid" screenshot shots/first-start.png
running || { echo 'FAIL: the app does not start'; exit 1; }
