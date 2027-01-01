#!/usr/bin/env bash
# Pictures of every screen on a simulator, with made-up numbers: English and Arabic, day and night. shots/
# shoot.sh APP en|ar|rest: a third each, so three machines can work at once.
set -euo pipefail
id=com.sukoon.app; part="$2"; mkdir -p shots
udid="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
phones = [d for r, ds in reversed(json.load(sys.stdin)["devices"].items()) if "iOS" in r for d in ds if d["name"].startswith("iPhone")]
print(next((d for d in phones if "Max" in d["name"] or "Plus" in d["name"]), phones[0])["udid"])')"
xcrun simctl bootstatus "$udid" -b > /dev/null
xcrun simctl install "$udid" "$1"
running() { [[ "$(xcrun simctl spawn "$udid" launchctl list)" == *"$id"* ]]; }
shot() { # look lang demo screen
  xcrun simctl launch --terminate-running-process "$udid" "$id" -demo "$3" -screen "$4" -lang "$2" -AppleLanguages "(${2%%-*})" > /dev/null
  sleep 4
  xcrun simctl io "$udid" screenshot "shots/$2-$1-$3-$4.png" 2> /dev/null
  running || { echo "FAIL: $* stopped the app"; exit 1; }
}
pages="sensor alarms people insulin reminders meter supplies clinic goals apps health backup appearance widgets help guide guidealarms profile lock"
sheets="add meal insulindose prick ketone today arrange stats change detail say photo estimate workout dosenow dosemeal doseask dose learning mealless"
first="first first-role first-sensor first-alarms first-code first-ready signin"
xcrun simctl ui "$udid" appearance light
case "$part" in
en|ar)
  for screen in now graph logbook insights report ask you log $sheets $pages $first; do shot light "$part" calm $screen; done
  shot light "$part" low now; shot light "$part" urgent now
  ;;
rest)
  shot light en sample now; shot light en follow now; shot light en old now
  for screen in now graph logbook you alarms people add estimate guide first signin; do shot light ar-001 calm $screen; done
  shot light ar-001 low now; shot light ar-001 urgent now
  xcrun simctl ui "$udid" appearance dark
  for screen in now graph logbook insights you alarms add meal estimate today people goals; do shot dark en calm $screen; done
  shot dark en low now; shot dark ar low now
  xcrun simctl launch --terminate-running-process "$udid" "$id" -demo calm -screen now -lang en -openLab YES > /dev/null; sleep 5
  xcrun simctl io "$udid" screenshot shots/lab.png
  # And the way it really starts: nobody signed in, no made-up numbers.
  xcrun simctl launch --terminate-running-process "$udid" "$id" > /dev/null; sleep 5
  xcrun simctl io "$udid" screenshot shots/first-start.png
  ;;
*) echo "FAIL: unknown part $part"; exit 1 ;;
esac
running || { echo 'FAIL: the app does not start'; exit 1; }
