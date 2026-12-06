#!/usr/bin/env bash
# PROTOTYPE. On one emulator: same-image comparison (both renderers where AGSL exists), then the live
# viewfinder in each Look (screenshot + frame-rate log) and a saved photo through the OpenGL path.
set -u
APK="$1"; LAB="$2"; OUT="$3"; mkdir -p "$OUT/live" "$OUT/compare"
PKG=com.lissy.fibcam.gl
ACT=$PKG/com.lissy.fibcam.gl.GlLabActivity
adb wait-for-device
adb shell settings put global hide_error_dialogs 1 || true
adb install -r "$APK"
adb shell pm grant $PKG android.permission.CAMERA
adb shell am start -W -n $ACT > /dev/null; sleep 5; adb shell am force-stop $PKG
D=/sdcard/Android/data/$PKG/files/lab
adb shell mkdir -p $D
for f in "$LAB"/*; do adb push "$f" $D/ > /dev/null; done
adb logcat -c
adb shell am start -W -n $ACT -e glLab compare > /dev/null
total=$(grep -c . "$LAB/spec.txt")
for i in $(seq 1 300); do
  if adb shell ls $D/done > /dev/null 2>&1; then echo "compare done"; break; fi
  n=$(adb shell ls $D/out 2>/dev/null | wc -l); echo "compare files $n (renders $total)"; sleep 6
done
adb pull "$D/out/." "$OUT/compare/" > /dev/null
adb shell rm -rf $D/out $D/done
for m in OFF HOLGA TILT_SHIFT; do
  adb shell am force-stop $PKG
  adb logcat -c
  adb shell am start -W -n $ACT -e glLab "live:$m" -e glAuto shoot > /dev/null
  sleep 8
  adb exec-out screencap -p > "$OUT/live/viewfinder-$m.png"
  for i in $(seq 1 40); do adb shell ls $D/shot_$m.done > /dev/null 2>&1 && break; sleep 3; done
  sleep 4
  adb exec-out screencap -p > "$OUT/live/viewfinder-$m-after.png"
  adb shell cat $D/shot_$m.done > "$OUT/live/shot-$m.txt" 2>/dev/null || echo "no shot" > "$OUT/live/shot-$m.txt"
  adb logcat -d -s GlLab:* AndroidRuntime:E > "$OUT/live/log-$m.txt" || true
done
adb pull "$D/out/." "$OUT/live/" > /dev/null || true
adb shell getprop ro.build.version.release > "$OUT/android-version.txt"
ls -R "$OUT" | head -80
