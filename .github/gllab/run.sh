#!/usr/bin/env bash
# Crooked Light GL, on one emulator: both apps installed side by side, every Look live in the viewfinder
# (screenshot + frame-rate log), Tilt Shift and Plastic states incl. Focus on guide on/off, real shots through the
# save path (viewfinder vs saved copy), the editor's parity check, and the same-image renderer comparison
# (OpenGL vs the original's AGSL where Android 13+ has it).
set -u
APK="$1"; LAB="$2"; OUT="$3"; ORIG="${4:-}"
mkdir -p "$OUT/live" "$OUT/compare" "$OUT/shots" "$OUT/saved"
PKG=com.lissy.fibcam.gl
ACT=$PKG/com.lissy.fibcam.MainActivity
API=$(adb shell getprop ro.build.version.sdk | tr -d '\r')
adb wait-for-device
adb shell settings put global hide_error_dialogs 1 || true
adb shell settings put global window_animation_scale 0; adb shell settings put global transition_animation_scale 0
echo "API $API" > "$OUT/summary.txt"

# ---- side by side: the original app first, then GL; both must stay installed and keep their own data
if [ -n "$ORIG" ] && [ -f "$ORIG" ]; then
  adb install -r "$ORIG" > "$OUT/install-original.txt" 2>&1
  adb shell pm grant com.lissy.fibcam android.permission.CAMERA || true
fi
adb install -r "$APK" > "$OUT/install-gl.txt" 2>&1
adb shell pm grant $PKG android.permission.CAMERA
adb shell pm list packages | grep -E "com.lissy.fibcam" | sort > "$OUT/packages.txt"
adb shell dumpsys package $PKG | grep -E "versionCode|versionName" | head -2 >> "$OUT/packages.txt"
adb shell dumpsys package com.lissy.fibcam | grep -E "versionCode|versionName" | head -2 >> "$OUT/packages.txt" || true
cat "$OUT/packages.txt" >> "$OUT/summary.txt"
if grep -q "^package:com.lissy.fibcam$" "$OUT/packages.txt"; then
  adb shell am start -W -n com.lissy.fibcam/.MainActivity -e fibShot "look:KINO:0" > /dev/null; sleep 6
  adb exec-out screencap -p > "$OUT/live/original-app-running.png"; adb shell am force-stop com.lissy.fibcam
fi

adb logcat -c
shoot() {   # name, fibShot spec
  adb shell am force-stop $PKG
  adb shell am start -W -n $ACT -e fibShot "$2" > /dev/null
  sleep 7
  adb exec-out screencap -p > "$OUT/live/$1.png"
}
shoot launch-OFF "look:OFF:0"
for m in HOLGA TILT_SHIFT PINHOLE GRAINY_FILM CROSS_PROCESS DREAM_LENS INFRARED CYANOTYPE BLEACH_BYPASS KINO EXPIRED REDSCALE SOLARISED INSTANT; do
  shoot "look-$m" "look:$m:0"
done
shoot look-HOLGA-leaks-off "look:HOLGA:3:0"
shoot look-HOLGA-leaks-warm "look:HOLGA:3:1"
shoot look-HOLGA-depth-focus-on-guide "look:HOLGA:5:1:follow:SPIRAL:1"
shoot look-TILT-angle "look:TILT_SHIFT:3"
shoot look-TILT-focus-on-guide-thirds "look:TILT_SHIFT:3:-:follow:THIRDS:0:3"
shoot look-TILT-focus-on-guide-triangle "look:TILT_SHIFT:1:-:follow:TRIANGLES:0:1"
shoot look-TILT-focus-on-guide-off "look:TILT_SHIFT:1:-:-:THIRDS:0:3"
# Focus on guide off: a tap low in the frame moves Tilt Shift's band there
adb shell am force-stop $PKG
adb shell am start -W -n $ACT -e fibShot "look:TILT_SHIFT:1:-:-:SPIRAL:0" > /dev/null
sleep 7; adb shell input tap 540 1350; sleep 2
adb exec-out screencap -p > "$OUT/live/look-TILT-tap.png"
# the simulated effect on the generated test image, guide drawn on top (Art.render → OpenGL)
for r in "TILT-thirds3-follow|render:TILT_SHIFT:THIRDS:0:3:follow" "TILT-triangleB-follow|render:TILT_SHIFT:TRIANGLES:1:1:follow" \
         "TILT-angled-offcentre|render:TILT_SHIFT:OFF:0:0:-:1=30,3=75" "HOLGA-spiral1-follow|render:HOLGA:SPIRAL:1:0:follow" \
         "HOLGA-default|render:HOLGA:OFF:0:0:-" "KINO-thirds3|render:KINO:THIRDS:0:3:follow"; do
  shoot "render-${r%%|*}" "${r#*|}"
done
adb logcat -d -s CLGL:* AndroidRuntime:E > "$OUT/live/log.txt" || true

# ---- real shots: viewfinder, then the shutter; the saved original and its Look copy are pulled
take() {   # name, fibShot spec
  adb shell am force-stop $PKG; adb logcat -c
  adb shell am start -W -n $ACT -e fibShot "$2" > /dev/null
  sleep 8
  adb exec-out screencap -p > "$OUT/shots/$1-viewfinder.png"
  adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1
  b=$(adb shell cat /sdcard/ui.xml | tr '>' '\n' | grep 'content-desc="Take photo"' | grep -o 'bounds="[^"]*"' | head -1 | grep -o '[0-9]\+')
  set -- $b
  if [ $# -ge 4 ]; then adb shell input tap $(( ($1 + $3) / 2 )) $(( ($2 + $4) / 2 )); else adb shell input tap 540 2150; fi
  sleep 14
  adb logcat -d -s CLGL:* AndroidRuntime:E > "$OUT/shots/$1-log.txt" 2>/dev/null || true
}
adb shell rm -rf "/sdcard/Pictures/Crooked Light GL" || true
take tilt-angled-focus-on-guide "look:TILT_SHIFT:3:-:follow:THIRDS:0:3"
take tilt-focus-on-guide-off "look:TILT_SHIFT:1:-:-:THIRDS:0:3"
take plastic-default "look:HOLGA:0"
take kino-default "look:KINO:0"
adb pull "/sdcard/Pictures/Crooked Light GL/." "$OUT/saved/" > /dev/null 2>&1 || true
ls -la "$OUT/saved" > "$OUT/saved-list.txt" 2>&1
# the original app's folder must not have received anything from GL
adb shell ls "/sdcard/Pictures/Crooked Light" > "$OUT/original-folder.txt" 2>&1 || true

# ---- the editor: every Look through the camera's save path and the editor's (EditParity), now on OpenGL
adb logcat -c
adb shell am force-stop $PKG
adb shell am start -W -n $ACT -e fibShot "edit:PARITY:OFF:portrait" > /dev/null
for i in $(seq 1 150); do sleep 4; adb logcat -d -s fibParity:I fibParity:E | grep -q "done\|failed" && break; done
adb logcat -d -s fibParity:I fibParity:E CLGL:* > "$OUT/parity-log.txt"
mkdir -p "$OUT/parity"; adb pull "/sdcard/Android/data/$PKG/files/lab/parity/report.txt" "$OUT/parity/" > /dev/null 2>&1 || true
for m in TILT_SHIFT HOLGA KINO; do shoot "edit-LOOK-$m" "edit:LOOK:$m:portrait"; done

# ---- same image, same settings: OpenGL (and AGSL on 13+) through Art.render, as saved photos take it
adb shell am force-stop $PKG
D=/sdcard/Android/data/$PKG/files/lab
adb shell mkdir -p $D
SPEC=spec-lite.txt; [ "$API" -ge 33 ] && SPEC=spec.txt
for f in "$LAB"/*.png "$LAB"/*.jpg; do adb push "$f" $D/ > /dev/null; done
adb push "$LAB/$SPEC" $D/spec.txt > /dev/null
adb shell rm -rf $D/out $D/done
adb logcat -c
adb shell am start -W -n $ACT -e fibShot batch > /dev/null
total=$(grep -c . "$LAB/$SPEC")
for i in $(seq 1 900); do
  if adb shell ls $D/done > /dev/null 2>&1; then echo "lab done"; break; fi
  [ $((i % 10)) -eq 0 ] && echo "lab files $(adb shell ls $D/out 2>/dev/null | wc -l) (spec $total)"
  sleep 5
done
adb pull "$D/out/." "$OUT/compare/" > /dev/null
adb logcat -d -s CLGL:* AndroidRuntime:E > "$OUT/compare-log.txt" || true
echo "lab spec $SPEC: $total lines, $(ls "$OUT/compare" | grep -c '\.jpg$') rendered, $(ls "$OUT/compare" | grep -c '\.err$') errors" >> "$OUT/summary.txt"
grep -h "LOOK FAILED\|LIVE FAILED\|FATAL" "$OUT"/live/log.txt "$OUT"/shots/*-log.txt "$OUT/compare-log.txt" >> "$OUT/summary.txt" 2>/dev/null || true
grep -h "LIVE " "$OUT/live/log.txt" | sed 's/^.*LIVE /LIVE /' | sort | uniq | head -40 >> "$OUT/summary.txt" || true
cat "$OUT/summary.txt"
