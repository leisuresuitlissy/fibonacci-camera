#!/usr/bin/env bash
# One emulator job: the full lab (run.sh) unless only the Play first-launch check was asked for, then the
# first-launch check (first-launch.sh) on the previous Play bundle and this build's.
FIRST_ONLY="${1:-false}"
if [ "$FIRST_ONLY" != "true" ]; then
  bash .github/gllab/run.sh crooked-light-gl-prototype.apk lab out original.apk previous-gl.apk
fi
mkdir -p out
if [ -f bundletool.jar ]; then
  set --
  [ -f previous-play.aab ] && set -- "previous=previous-play.aab"
  bash .github/gllab/first-launch.sh bundletool.jar out "$@" "new=crooked-light-play.aab"
  cat out/first-launch/first-launch.txt >> out/summary.txt
else
  echo "FAIL  first-launch check: bundletool could not be downloaded" >> out/summary.txt
fi
# the launcher icon as the release installs it (the new bundle stays installed after the first-launch check):
# home screen, then the all-apps list
mkdir -p out/icon
adb shell input keyevent KEYCODE_HOME; sleep 3
adb exec-out screencap -p > out/icon/home.png
adb shell input swipe 540 1800 540 300 400; sleep 3
adb exec-out screencap -p > out/icon/all-apps.png
adb shell input keyevent KEYCODE_HOME
exit 0
