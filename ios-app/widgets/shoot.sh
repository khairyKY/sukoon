#!/usr/bin/env bash
# Every widget on a simulator, English and Arabic, day and night, with made-up numbers: shots/widgets/.
set -euo pipefail
id=com.sukoon.widgetpictures; out=../shots/widgets; mkdir -p "$out"
udid="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
phones = [d for ds in json.load(sys.stdin)["devices"].values() for d in ds if d["name"].startswith("iPhone")]
print(next((d for d in phones if "Max" in d["name"] or "Plus" in d["name"]), phones[0])["udid"])')"
xcrun simctl boot "$udid" 2> /dev/null || true; xcrun simctl bootstatus "$udid" > /dev/null
xcrun simctl install "$udid" "$1"
for look in light dark; do
  night=NO; [ "$look" = light ] || night=YES
  for lang in en ar; do for page in 0 1 2 3 4; do
    xcrun simctl launch --terminate-running-process "$udid" "$id" -page "$page" -lang "$lang" -night "$night" > /dev/null
    sleep 3
    xcrun simctl io "$udid" screenshot "$out/$lang-$look-$page.png" 2> /dev/null
  done; done
done
xcrun simctl spawn "$udid" launchctl list | grep -q "$id" || { echo 'FAIL: the picture app is not running'; exit 1; }
