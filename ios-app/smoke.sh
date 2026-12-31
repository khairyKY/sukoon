#!/usr/bin/env bash
# Installs the simulator build, opens it, leaves a day and a night picture and the console in shots/.
set -euo pipefail
id=com.sukoon.app; mkdir -p shots
udid="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
print(next(d["udid"] for r, ds in reversed(json.load(sys.stdin)["devices"].items()) if "iOS" in r for d in ds if d["name"].startswith("iPhone")))')"
xcrun simctl boot "$udid"; xcrun simctl bootstatus "$udid" > /dev/null
xcrun simctl install "$udid" "$1"
xcrun simctl launch --console-pty "$udid" "$id" > shots/console.txt 2>&1 &
for _ in $(seq 60); do grep -q 'WebView loaded' shots/console.txt && break; sleep 3; done
sleep 20
xcrun simctl io "$udid" screenshot shots/1-day.png
xcrun simctl ui "$udid" appearance dark; sleep 8
xcrun simctl io "$udid" screenshot shots/2-night.png
xcrun simctl launch --terminate-running-process "$udid" "$id" -openLab YES > /dev/null; sleep 15
xcrun simctl io "$udid" screenshot shots/3-testing.png
cat shots/console.txt
grep -q 'WebView loaded' shots/console.txt || { echo 'FAIL: the page never loaded'; exit 1; }
xcrun simctl spawn "$udid" launchctl list | grep "$id" || { echo 'FAIL: the app is not running'; exit 1; }
if grep -qE 'JS Eval error|Uncaught|SecurityError' shots/console.txt; then echo 'FAIL: the page threw'; exit 1; fi
