#!/usr/bin/env bash
# Taps through the app on a simulator and films it, then pictures the glass bar under the iPhone's own settings. shots/
set -euo pipefail
mkdir -p shots; id=com.sukoon.app
udid="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
phones = [d for r, ds in reversed(json.load(sys.stdin)["devices"].items()) if "iOS" in r for d in ds if d["name"].startswith("iPhone")]
print(next((d for d in phones if "Max" in d["name"] or "Plus" in d["name"]), phones[0])["udid"])')"
xcrun simctl bootstatus "$udid" -b > /dev/null
xcrun simctl io "$udid" recordVideo --codec h264 --force shots/taps.mp4 2> /dev/null & film=$!
result=0
xcodebuild test -project Sukoon.xcodeproj -scheme Taps -destination "id=$udid" -parallel-testing-enabled NO -derivedDataPath "$RUNNER_TEMP/taps" \
  -resultBundlePath "$RUNNER_TEMP/taps.xcresult" CODE_SIGNING_ALLOWED=NO -quiet || result=$?
kill -INT "$film"; wait "$film" || true
xcrun xcresulttool export attachments --path "$RUNNER_TEMP/taps.xcresult" --output-path shots/taps || true
xcrun simctl install "$udid" "$RUNNER_TEMP/taps/Build/Products/Debug-iphonesimulator/Sukoon.app"
shot() { # name lang demo screen
  xcrun simctl launch --terminate-running-process "$udid" "$id" -demo "$3" -screen "$4" -lang "$2" ${5:+-alarm "$5"} > /dev/null; sleep 4
  xcrun simctl io "$udid" screenshot "shots/bar-$1.png" 2> /dev/null
}
xcrun simctl ui "$udid" appearance dark; shot dark en calm now; shot dark-you ar calm you; shot dark-high en calm now high; shot dark-low-ar ar calm you low
xcrun simctl ui "$udid" appearance light
xcrun simctl ui "$udid" content_size accessibility-extra-large; shot large en calm now; shot large-low en low now; shot large-you ar calm you; shot large-high en calm now high; shot large-low-ar ar calm add low
xcrun simctl ui "$udid" content_size large
xcrun simctl spawn "$udid" defaults write com.apple.Accessibility EnhancedBackgroundContrastEnabled -bool YES
shot solid en calm now; shot solid-you en calm you
exit $result
