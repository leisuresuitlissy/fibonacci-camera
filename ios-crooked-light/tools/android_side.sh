#!/usr/bin/env bash
# Android 1016 on an emulator: the same lab spec as iOS through the real 1016 APK, then the camera-screen states.
# usage: android_side.sh APK LAB_DIR OUT_DIR
set -u
APK="$1"; LAB="$2"; OUT="$3"
mkdir -p "$OUT/lab" "$OUT/screens"
PKG=com.lissy.fibcam.gl
ACT=$PKG/com.lissy.fibcam.MainActivity
adb wait-for-device
adb shell wm size 1080x2400; adb shell wm density 420
adb shell settings put global window_animation_scale 0; adb shell settings put global transition_animation_scale 0
adb install -r "$APK" > "$OUT/install.txt" 2>&1
adb shell pm grant $PKG android.permission.CAMERA
adb shell dumpsys package $PKG | grep -E "versionCode|versionName" | head -2 | tee "$OUT/version.txt"
D=/sdcard/Android/data/$PKG/files/lab
adb shell am start -W -n $ACT > /dev/null; sleep 5; adb shell am force-stop $PKG   # creates the app's files folder
adb shell mkdir -p $D
adb push "$LAB/street.png" $D/ > /dev/null
grep -v '^#' "$LAB/spec.txt" | grep . > /tmp/spec.txt
adb push /tmp/spec.txt $D/spec.txt > /dev/null
adb shell rm -rf $D/out $D/done
adb shell am start -W -n $ACT -e fibShot batch > /dev/null
for i in $(seq 1 360); do
  if adb shell ls $D/done > /dev/null 2>&1; then echo "lab done"; break; fi
  [ $((i % 12)) -eq 0 ] && echo "lab files $(adb shell ls $D/out 2>/dev/null | wc -l)"
  sleep 5
done
adb pull "$D/out/." "$OUT/lab/" > /dev/null
rm -f "$OUT"/lab/*__agsl.png
shoot() {   # name, fibShot spec
  adb shell am force-stop $PKG
  adb shell am start -W -n $ACT -e fibShot "$2" > /dev/null
  sleep 12
  adb exec-out screencap -p > "$OUT/screens/$1.png"
}
while IFS='|' read -r name spec <&3; do [ -n "$name" ] && shoot "$name" "$spec" < /dev/null; done 3< "$LAB/screens.txt"
adb exec-out screencap -p > /dev/null
echo "android side finished"
