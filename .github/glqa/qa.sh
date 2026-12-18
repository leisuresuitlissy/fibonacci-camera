#!/usr/bin/env bash
# Crooked Light QA on one emulator: the QA app installs as its own app (com.lissy.fibcam.gl.qa), then the three
# feedback fixes live in the viewfinder and through real shots (portrait and landscape), then the same fixed
# pictures through Art.render (OpenGL; on Android 13+ the original AGSL maths too, i.e. the 1021 Dream Lens and
# Grainy Film, as the "before").
set -u
APK="$1"; LAB="$2"; OUT="$3"
mkdir -p "$OUT/shots" "$OUT/compare" "$OUT/saved"
PKG=com.lissy.fibcam.gl.qa
ACT=$PKG/com.lissy.fibcam.MainActivity
API=$(adb shell getprop ro.build.version.sdk | tr -d '\r')
adb wait-for-device
adb shell wm size 1080x2400; adb shell wm density 420
adb shell settings put global window_animation_scale 0; adb shell settings put global transition_animation_scale 0
echo "API $API" > "$OUT/summary.txt"
adb install -r "$APK" > "$OUT/install.txt" 2>&1
adb shell pm grant $PKG android.permission.CAMERA
# Free/Pro: the existing Look checks below run as Pro (simulated entitlement, kept by the app); freemium.sh tests Free
adb shell am start -W -n $ACT -e fibEntitlement PRO > /dev/null; sleep 6; adb shell am force-stop $PKG
adb shell pm list packages | grep fibcam | tr -d '\r' >> "$OUT/summary.txt"
adb shell dumpsys package $PKG | grep -E "versionName|versionCode" | head -2 >> "$OUT/summary.txt"
take() {   # name, fibShot spec, optional "land": hold the phone sideways (accelerometer) before the shot
  local name="$1" spec="$2" land="${3:-}"
  adb shell am force-stop $PKG; adb logcat -c
  adb emu sensor set acceleration 0:9.81:0 > /dev/null 2>&1 || true
  adb shell am start -W -n $ACT -e fibShot "$spec" > /dev/null
  sleep 12
  if [ "$land" = "land" ]; then adb emu sensor set acceleration 9.81:0:0 > /dev/null 2>&1 || true; sleep 3; fi
  adb exec-out screencap -p > "$OUT/shots/$name-viewfinder.png"
  adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1
  b=$(adb shell cat /sdcard/ui.xml | tr '>' '\n' | grep 'content-desc="Take photo"' | grep -o 'bounds="[^"]*"' | head -1 | grep -o '[0-9]\+')
  set -- $b
  if [ $# -ge 4 ]; then adb shell input tap $(( ($1 + $3) / 2 )) $(( ($2 + $4) / 2 )); else adb shell input tap 540 2150; fi
  sleep 14
  adb emu sensor set acceleration 0:9.81:0 > /dev/null 2>&1 || true
  adb logcat -d -s CLGL:* AndroidRuntime:E > "$OUT/shots/$name-log.txt" 2>/dev/null || true
  # newest saved Look copy -> saved/<name>.jpg
  local f; f=$(adb shell 'ls -t "/sdcard/Pictures/Crooked Light QA/"' 2>/dev/null | tr -d '\r' | grep -v '^$' | head -1)
  [ -n "$f" ] && adb pull "/sdcard/Pictures/Crooked Light QA/$f" "$OUT/saved/$name.jpg" > /dev/null 2>&1
  echo "$name: saved ${f:-NOTHING}" >> "$OUT/summary.txt"
}
adb shell 'rm -rf "/sdcard/Pictures/Crooked Light QA"' || true
take tilt-default "look:TILT_SHIFT:0:-:-:THIRDS:0:0:set50"
take tilt-i84 "look:TILT_SHIFT:0:-:-:THIRDS:0:0:set84"
take tilt-width10 "look:TILT_SHIFT:2:-:-:THIRDS:0:0:set10"
take tilt-default-land "look:TILT_SHIFT:0:-:-:THIRDS:0:0:set50" land
# every saved Tilt file (original + Look copy) for the viewfinder-vs-saved check (tilt_live.py)
mkdir -p "$OUT/tiltsaved"; adb pull "/sdcard/Pictures/Crooked Light QA/." "$OUT/tiltsaved/" > /dev/null 2>&1 || true
take dream-0 "look:DREAM_LENS:0:-:-:THIRDS:0:0:set0"
take dream-50 "look:DREAM_LENS:0:-:-:THIRDS:0:0:set50"
take dream-100 "look:DREAM_LENS:0:-:-:THIRDS:0:0:set100"
take grainy-sat0 "look:GRAINY_FILM:3:-:-:THIRDS:0:0:set0"
take grainy-sat0-land "look:GRAINY_FILM:3:-:-:THIRDS:0:0:set0" land
take grainy-sat30 "look:GRAINY_FILM:3:-:-:THIRDS:0:0:set30"
adb shell 'ls -l "/sdcard/Pictures/Crooked Light QA" "/sdcard/Pictures/Crooked Light"' > "$OUT/saved-folders.txt" 2>&1 || true
# Dream Lens while the slider moves: drag Intensity from 0 to 100 and grab frames on the way
adb shell am force-stop $PKG
adb shell am start -W -n $ACT -e fibShot "look:DREAM_LENS:0:-:-:THIRDS:0:0:set0" > /dev/null; sleep 12
adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1
sb=$(adb shell cat /sdcard/ui.xml | tr '>' '\n' | grep -i 'SeekBar\|Slider' | grep -o 'bounds="[^"]*"' | head -1 | grep -o '[0-9]\+' | tr '\n' ' ')
echo "slider bounds: $sb" >> "$OUT/summary.txt"
set -- $sb
if [ $# -ge 4 ]; then
  y=$(( ($2 + $4) / 2 )); x0=$(( $1 + 10 )); x1=$(( $3 - 10 ))
  for k in 0 1 2 3 4; do
    x=$(( x0 + (x1 - x0) * k / 4 )); adb shell input swipe $x0 $y $x $y 600; sleep 2
    adb exec-out screencap -p > "$OUT/shots/dream-drag-$k.png"
  done
fi
# same fixed pictures through Art.render
D=/sdcard/Android/data/$PKG/files/lab
adb shell am force-stop $PKG
adb shell mkdir -p $D
if [ "$API" != "30" ]; then
  for f in "$LAB"/*.png; do adb push "$f" $D/ > /dev/null; done
  adb push "$LAB/spec.txt" $D/spec.txt > /dev/null
  adb shell rm -rf $D/out $D/done
  adb logcat -c
  adb shell am start -W -n $ACT -e fibShot batch > /dev/null
  for i in $(seq 1 600); do
    if adb shell ls $D/done > /dev/null 2>&1; then echo "lab done"; break; fi
    sleep 5
  done
  adb pull "$D/out/." "$OUT/compare/" > /dev/null
  adb logcat -d -s CLGL:* AndroidRuntime:E > "$OUT/compare-log.txt" || true
  echo "lab: $(ls "$OUT/compare" | grep -c '\.jpg$') rendered, $(ls "$OUT/compare" | grep -c '\.err$') errors" >> "$OUT/summary.txt"
  cat "$OUT"/compare/*.err >> "$OUT/summary.txt" 2>/dev/null || true
fi
bash "$(dirname "$0")/freemium.sh" "$OUT" || true
grep -h "^FAIL" "$OUT/freemium.txt" >> "$OUT/summary.txt" 2>/dev/null || true
echo "freemium: $(grep -c '^PASS' "$OUT/freemium.txt" 2>/dev/null) pass, $(grep -c '^FAIL' "$OUT/freemium.txt" 2>/dev/null) fail, $(grep -c '^SKIP' "$OUT/freemium.txt" 2>/dev/null) skip" >> "$OUT/summary.txt"
grep -h "FAILED\|FATAL\|AndroidRuntime" "$OUT"/shots/*-log.txt "$OUT/compare-log.txt" 2>/dev/null | head -20 >> "$OUT/summary.txt" || true
cat "$OUT/summary.txt"
exit 0
