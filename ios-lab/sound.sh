#!/bin/bash
# The sound of the iPhone's own alarm: Sukoon's urgent sound, over and over for 28 seconds (iOS takes less than 30),
# as the kind of file iOS plays for alerts. On a Mac: bash sound.sh, before xcodegen.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
python3 - ../app/src/main/res/raw/astral_urgent.wav build/sukoon-alarm.wav <<'PY'
import sys, wave
with wave.open(sys.argv[1]) as one, wave.open(sys.argv[2], "wb") as many:
    many.setparams(one.getparams())
    sound = one.readframes(one.getnframes())
    size = 28 * one.getframerate() * one.getsampwidth() * one.getnchannels()
    many.writeframes((sound * (size // len(sound) + 1))[:size])
PY
afconvert -f caff -d ima4 build/sukoon-alarm.wav build/sukoon-alarm.caf
rm build/sukoon-alarm.wav
