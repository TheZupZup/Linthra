#!/usr/bin/env bash
# Runs integration_test/ on an Android emulator:
#   bash scripts/android_integration_tests.sh emulator-5554
#
# The device library test needs two things a test can't do from inside the
# app: songs in the phone's shared Music folder, and music access without the
# system's permission dialog. Use a throwaway emulator, not your phone.
set -euo pipefail

device="${1:?usage: android_integration_tests.sh <emulator id>}"
package=io.github.thezupzup.linthra

cd "$(dirname "$0")/.."

# Shared storage comes up a little after the system says it has booted.
for _ in {1..60}; do
  adb -s "$device" shell \
    'mkdir -p /sdcard/Music && touch /sdcard/Music/ready && rm /sdcard/Music/ready' \
    >/dev/null 2>&1 && break
  sleep 1
done
for song in gain_flac.flac gain_id3v24.mp3 gain_broken.flac; do
  adb -s "$device" push "test/fixtures/tags/$song" /sdcard/Music/
done
adb -s "$device" shell content call --uri content://media \
  --method scan_volume --arg external_primary

# Only an installed app can be given access, and `flutter test` installs it.
# `pm grant` reports success for an app that isn't there, so it has to wait for
# the install itself.
{
  until adb -s "$device" shell pm path "$package" >/dev/null 2>&1; do
    sleep 1
  done
  adb -s "$device" shell pm grant "$package" android.permission.READ_MEDIA_AUDIO
} &
grant=$!
trap 'kill "$grant" 2>/dev/null || true' EXIT

flutter test integration_test -d "$device"
