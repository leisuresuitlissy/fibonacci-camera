#!/usr/bin/env bash
# First launch exactly as a Google Play tester gets it: the AAB turned into Play-style split APKs for this device
# (bundletool), a clean install, the app opened with no camera permission, and Android's own prompt answered with
# Allow. Then: does the live viewfinder get frames (CLGL "LIVE" lines, logged every 3 s while frames reach the
# screen), does it still after close and reopen, after switching Looks, and does a photo match the preview.
# Usage: first-launch.sh BUNDLETOOL_JAR OUT label=bundle.aab [label=bundle.aab ...]
set -u
BT="$1"; OUT="$2"; shift 2
PKG=com.lissy.fibcam.gl
ACT=$PKG/com.lissy.fibcam.MainActivity
R="$OUT/first-launch"; mkdir -p "$R"
LOG="$R/first-launch.txt"
API=$(adb shell getprop ro.build.version.sdk | tr -d '\r')
echo "API $API" > "$LOG"
ok() { echo "PASS  $1" >> "$LOG"; }
bad() { echo "FAIL  $1" >> "$LOG"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
dump() { adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1; adb shell cat /sdcard/ui.xml | tr '>' '\n'; }
bounds() { dump | grep -iE "$1" | grep -o 'bounds="[^"]*"' | head -1 | grep -o '[0-9]\+' | tr '\n' ' ' |
  awk 'NF >= 4 { print int(($1 + $3) / 2), int(($2 + $4) / 2) }'; }
tapOn() { local p; p=$(bounds "$1"); if [ -n "$p" ]; then adb shell input tap $p; return 0; fi; return 1; }
shot() { adb exec-out screencap -p > "$R/$1.png"; }
live() { adb logcat -d -s CLGL:I | grep -c "LIVE " || true; }
allow() {   # Android's camera prompt: "While using the app" (11+) or "Allow" (10)
  tapOn 'resource-id="[^"]*permission_allow_foreground_only_button[^"]*"' ||
  tapOn 'resource-id="[^"]*permission_allow_button[^"]*"' ||
  tapOn 'text="While using the app"' || tapOn 'text="(Allow|ALLOW)"'
}
granted() { adb shell dumpsys package $PKG | grep -q "android.permission.CAMERA: granted=true"; }

for spec in "$@"; do
  label=${spec%%=*}; aab=${spec#*=}
  [ -f "$aab" ] || { bad "$label: no bundle at $aab"; continue; }
  java -jar "$BT" build-apks --bundle="$aab" --output="$R/$label.apks" --connected-device --overwrite \
    --ks=android/app/fibcam.keystore --ks-pass=pass:fibcam --ks-key-alias=fibcam --key-pass=pass:fibcam > "$R/$label-build-apks.txt" 2>&1
  unzip -l "$R/$label.apks" >> "$R/$label-build-apks.txt" 2>&1
  # three clean first launches in a row: the fault is a race, so one lucky run proves nothing
  for t in 1 2 3; do
    adb shell am force-stop $PKG; sleep 2
    adb uninstall $PKG > /dev/null 2>&1 || true
    java -jar "$BT" install-apks --apks="$R/$label.apks" > "$R/$label-install-$t.txt" 2>&1
    adb shell dumpsys package $PKG | grep -E "versionCode|splits" | head -2 >> "$R/$label-install-$t.txt"
    adb logcat -c
    adb shell am start -n $ACT > /dev/null; sleep 6
    shot "$label-$t-1-prompt"
    allow; sleep 3
    check "$label first launch $t: camera allowed through Android's prompt" "granted"
    sleep 12
    shot "$label-$t-2-after-allow"; sleep 2; shot "$label-$t-3-after-allow-2s"
    adb logcat -d -s CLGL:* AndroidRuntime:E > "$R/$label-$t-log.txt" 2>/dev/null || true
    n=$(live)
    echo "$label first launch $t: $n LIVE lines; $(grep -m1 'LIVE ' "$R/$label-$t-log.txt" | sed 's/^.*LIVE /LIVE /')" >> "$LOG"
    check "$label first launch $t: live viewfinder gets frames after Allow" "[ $n -ge 2 ]"
  done
  # close and reopen (permission already granted)
  adb shell input keyevent KEYCODE_BACK; sleep 2; adb shell am force-stop $PKG; adb logcat -c
  adb shell am start -n $ACT > /dev/null; sleep 14
  shot "$label-4-reopened"
  n=$(live); echo "$label reopened: $n LIVE lines" >> "$LOG"
  check "$label close and reopen: live viewfinder gets frames" "[ $n -ge 2 ]"
  # switch Looks in the panel
  adb logcat -c
  tapOn 'text="Look"' ; sleep 2
  tapOn 'content-desc="Kino look"' || tapOn 'text="Kino"'; sleep 8
  shot "$label-5-look-kino"
  tapOn 'content-desc="Holga look"' || tapOn 'content-desc="Plastic look"' || tapOn 'text="Plastic"'; sleep 8
  shot "$label-6-look-plastic"
  adb logcat -d -s CLGL:* > "$R/$label-looks-log.txt" 2>/dev/null || true
  grep 'LIVE ' "$R/$label-looks-log.txt" | sed 's/^.*LIVE /LIVE /' | awk '{print $2}' | sort | uniq -c | sed "s/^/$label looks live: /" >> "$LOG"
  check "$label switching Looks: the Looks draw live" "grep 'LIVE ' '$R/$label-looks-log.txt' | grep -vq 'LIVE OFF'"
  # take a photo with the Look on and keep the preview next to it
  shot "$label-7-before-shot"
  before=$(adb shell 'ls "/sdcard/Pictures/Crooked Light" 2>/dev/null' | tr -d '\r' | grep -c '\.jpg$' || true)
  tapOn 'content-desc="Take photo"' || adb shell input tap 540 2150; sleep 14
  after=$(adb shell 'ls "/sdcard/Pictures/Crooked Light" 2>/dev/null' | tr -d '\r' | grep -c '\.jpg$' || true)
  check "$label photo saved" "[ $after -gt $before ]"
  f=$(adb shell 'ls -t "/sdcard/Pictures/Crooked Light" 2>/dev/null' | tr -d '\r' | grep '\.jpg$' | head -1)
  [ -n "$f" ] && adb pull "/sdcard/Pictures/Crooked Light/$f" "$R/$label-8-photo.jpg" > /dev/null 2>&1
  adb logcat -d -s CLGL:I | grep "SHOT " | tail -1 >> "$LOG"
  adb shell am force-stop $PKG
done
echo "$(grep -c '^PASS' "$LOG") passed, $(grep -c '^FAIL' "$LOG") failed" >> "$LOG"
exit 0
