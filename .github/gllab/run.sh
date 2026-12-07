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
adb shell wm size 1080x2400; adb shell wm density 420     # a phone-sized screen, so taps and the frame are realistic
adb shell settings put global hide_error_dialogs 1 || true
adb shell settings put global window_animation_scale 0; adb shell settings put global transition_animation_scale 0
echo "API $API" > "$OUT/summary.txt"

# ---- side by side: the original app first, then GL; both must stay installed and keep their own data
if [ -n "$ORIG" ] && [ -f "$ORIG" ]; then
  adb install -r "$ORIG" > "$OUT/install-original.txt" 2>&1
  adb shell pm grant com.lissy.fibcam android.permission.CAMERA || true
fi
# ---- the gallery, part 1: the previous GL release takes two Tilt Shift photos, then this build installs over it
OLD_GL="${5:-}"
bounds() {   # centre "x y" of the first node matching the grep pattern in a fresh UI dump, or nothing
  adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1
  adb shell cat /sdcard/ui.xml | tr '>' '\n' | grep -i "$1" | grep -o 'bounds="[^"]*"' | head -1 | grep -o '[0-9]\+' | tr '\n' ' ' |
    awk 'NF >= 4 { print int(($1 + $3) / 2), int(($2 + $4) / 2) }'
}
gshot() {   # fibShot spec: open on a Look and press the shutter
  local p
  adb shell am force-stop $PKG
  adb shell am start -W -n $ACT -e fibShot "$1" > /dev/null; sleep 12
  p=$(bounds 'content-desc="Take photo"'); adb shell input tap ${p:-540 2150}
  sleep 14
  return 0
}
# the app's photos: the older GL folder (1013 and before) plus Pictures/Crooked Light (the Play build)
glFiles() { adb shell 'ls "/sdcard/Pictures/Crooked Light GL" "/sdcard/Pictures/Crooked Light" 2>/dev/null' | tr -d '\r' | grep -c '\.jpg$' || true; }
mkdir -p "$OUT/gallery"
if [ -n "$OLD_GL" ] && [ -f "$OLD_GL" ]; then
  adb shell 'rm -rf "/sdcard/Pictures/Crooked Light GL" "/sdcard/Pictures/Crooked Light"' || true
  adb install -r "$OLD_GL" > "$OUT/gallery/install-previous-gl.txt" 2>&1
  adb shell pm grant $PKG android.permission.CAMERA
  adb shell dumpsys package $PKG | grep -E "versionCode" | head -1 | sed 's/^ */previous GL: /' >> "$OUT/gallery/gallery.txt"
  gshot "look:TILT_SHIFT:0"; gshot "look:TILT_SHIFT:0"
  echo "photos saved by the previous GL before this build: $(glFiles)" >> "$OUT/gallery/gallery.txt"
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
  # the emulator's fake camera can take several seconds to deliver frames after a cold start
  sleep 12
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
# Focus on guide switches off when a different Look is chosen (and stays as it is when the same Look is tapped)
tapText() {   # tap the first view whose text or description is exactly $1
  adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1
  local b; b=$(adb shell cat /sdcard/ui.xml | tr '>' '\n' | grep -iE "(text|content-desc)=\"$1\"" | grep -o 'bounds="[^"]*"' | head -1 | grep -o '[0-9]\+' | tr '\n' ' ')
  set -- $b; [ $# -ge 4 ] && adb shell input tap $(( ($1 + $3) / 2 )) $(( ($2 + $4) / 2 ))
}
guideState() { adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1; adb shell cat /sdcard/ui.xml | tr '>' '\n' | grep -o 'content-desc="Focus on guide[^"]*"' | head -1; }
adb shell am force-stop $PKG
adb shell am start -W -n $ACT -e fibShot "look:TILT_SHIFT:6:-:follow:THIRDS:0:3" > /dev/null; sleep 10
echo "start (Tilt shift, Depth tab, on): $(guideState)" > "$OUT/live/focus-on-guide-switch.txt"
adb logcat -c
tapText "Tilt shift look"; sleep 2; tapText "DEPTH"; sleep 2
echo "same Look tapped again: $(guideState)" >> "$OUT/live/focus-on-guide-switch.txt"
tapText "Plastic look"; sleep 3; tapText "DEPTH"; sleep 2
echo "after choosing Plastic: $(guideState)" >> "$OUT/live/focus-on-guide-switch.txt"
adb exec-out screencap -p > "$OUT/live/focus-on-guide-after-look-change.png"
tapText "Tilt shift look"; sleep 3; tapText "DEPTH"; sleep 2
echo "back on Tilt shift: $(guideState)" >> "$OUT/live/focus-on-guide-switch.txt"
adb logcat -d -s CLGL:I | grep "LOOK .* chosen" | sed 's/^.*LOOK/app log: LOOK/' >> "$OUT/live/focus-on-guide-switch.txt"
cat "$OUT/live/focus-on-guide-switch.txt" >> "$OUT/summary.txt"
adb logcat -d -s CLGL:* AndroidRuntime:E > "$OUT/live/log.txt" || true

# ---- real shots: viewfinder, then the shutter; the saved original and its Look copy are pulled
take() {   # name, fibShot spec, optional "x y" to tap first (moves the band / sharp spot with Focus on guide off)
  local name="$1" spec="$2" tap="${3:-}"
  adb shell am force-stop $PKG; adb logcat -c
  adb shell am start -W -n $ACT -e fibShot "$spec" > /dev/null
  sleep 12
  if [ -n "$tap" ]; then   # "fx fy": a point in the viewfinder frame, as fractions of its width and height
    set -- $(adb logcat -d -s CLGL:I | grep "FRAME screen" | tail -1 | sed 's/.*FRAME screen //')
    if [ $# -ge 4 ]; then
      local fx=${tap% *} fy=${tap#* }
      adb shell input tap $(python3 -c "print(int($1 + $3 * $fx), int($2 + $4 * $fy))"); sleep 3
    fi
  fi
  adb exec-out screencap -p > "$OUT/shots/$name-viewfinder.png"
  adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1
  b=$(adb shell cat /sdcard/ui.xml | tr '>' '\n' | grep 'content-desc="Take photo"' | grep -o 'bounds="[^"]*"' | head -1 | grep -o '[0-9]\+')
  set -- $b
  if [ $# -ge 4 ]; then adb shell input tap $(( ($1 + $3) / 2 )) $(( ($2 + $4) / 2 )); else adb shell input tap 540 2150; fi
  sleep 14
  adb logcat -d -s CLGL:* AndroidRuntime:E > "$OUT/shots/$name-log.txt" 2>/dev/null || true
}
# ---- the gallery, part 2: the picture-plus button, the same tap as in the original app
openGallery() {   # name: taps the gallery button, answers Android's photo prompt with Don't allow (own photos only), counts tiles
  local name="$1" p x tiles empty=""
  p=$(bounds 'content-desc="Crooked Light gallery"'); [ -n "$p" ] && adb shell input tap $p
  sleep 4
  p=$(bounds 'resource-id="[^"]*deny[^"]*"'); if [ -n "$p" ]; then adb shell input tap $p; sleep 4; fi
  adb exec-out screencap -p > "$OUT/gallery/$name.png"
  adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1
  x=$(adb shell cat /sdcard/ui.xml)
  tiles=$(echo "$x" | tr '>' '\n' | grep -c 'content-desc="Photo[",]' || true)
  echo "$x" | grep -q "No Crooked Light photos yet" && empty=" (shows No Crooked Light photos yet)"
  echo "$name: $tiles photos in the gallery, $(glFiles) in the GL folder$empty" >> "$OUT/gallery/gallery.txt"
  return 0
}
adb shell am force-stop $PKG; adb logcat -c
adb shell am start -W -n $ACT > /dev/null; sleep 8
openGallery "1-after-update"
adb shell input keyevent KEYCODE_BACK; sleep 2
gshot "look:TILT_SHIFT:0"
openGallery "2-after-new-capture"
adb shell am force-stop $PKG
adb shell am start -W -n $ACT > /dev/null; sleep 8
openGallery "3-after-relaunch"
adb logcat -d -s CLGL:* AndroidRuntime:E > "$OUT/gallery/log.txt" 2>/dev/null || true
adb shell 'ls -l "/sdcard/Pictures/Crooked Light GL" "/sdcard/Pictures/Crooked Light"' > "$OUT/gallery/folder.txt" 2>&1 || true
cat "$OUT/gallery/gallery.txt" >> "$OUT/summary.txt"

# ---- Google Play release checks from a clean install (release.sh); leaves this build installed with the camera allowed
bash "$(dirname "$0")/release.sh" "$APK" "$OUT" || true
cat "$OUT/release/release.txt" >> "$OUT/summary.txt" 2>/dev/null || true
adb shell pm grant $PKG android.permission.CAMERA || true

adb shell 'rm -rf "/sdcard/Pictures/Crooked Light GL" "/sdcard/Pictures/Crooked Light"' || true
take tilt-focus-on-guide-on "look:TILT_SHIFT:3:-:follow:THIRDS:0:3"
take tilt-focus-on-guide-on-triangle "look:TILT_SHIFT:1:-:follow:TRIANGLES:0:1"
# Focus on guide off: Angle 75% (22.5 degrees), then a tap low and right moves the band off-centre
take tilt-angled-offcentre-guide-off "look:TILT_SHIFT:3:-:-:THIRDS:0:0:set75" "0.62 0.74"
take plastic-depth-tap "look:HOLGA:5:1:-:THIRDS:0:0" "0.75 0.3"
take plastic-default "look:HOLGA:0"
take kino-default "look:KINO:0"
adb pull "/sdcard/Pictures/Crooked Light/." "$OUT/saved/" > /dev/null 2>&1 || true
ls -la "$OUT/saved" > "$OUT/saved-list.txt" 2>&1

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
if [ "$API" = "30" ]; then
  # Android 11's storage rules stop adb writing into an app's Android/data folder, so the lab's pictures can't be
  # pushed there; the comparison runs on 10, 12, 13 and 15 instead.
  echo "lab skipped on Android 11 (adb can't write the app's folder there)" >> "$OUT/summary.txt"
  SPEC=""
fi
if [ -n "$SPEC" ] && [ -n "${LAB_ONLY:-}" ]; then   # a focused run: only the cases named LAB_ONLY*
  grep "^${LAB_ONLY}" "$LAB/$SPEC" > "$LAB/spec-only.txt" || true; SPEC=spec-only.txt
fi
if [ -n "$SPEC" ]; then
for f in "$LAB"/*.png "$LAB"/*.jpg; do adb push "$f" $D/ > /dev/null; done
adb push "$LAB/$SPEC" $D/spec.txt > /dev/null
adb shell rm -rf $D/out $D/done
adb logcat -c
adb shell am start -W -n $ACT -e fibShot batch > /dev/null
total=$(grep -c . "$LAB/$SPEC")
for i in $(seq 1 900); do
  if adb shell ls $D/done > /dev/null 2>&1; then echo "lab done"; break; fi
  if [ $i -eq 24 ] && [ "$(adb shell ls $D/out 2>/dev/null | wc -l)" -eq 0 ]; then echo "lab produced nothing in 2 minutes" | tee -a "$OUT/summary.txt"; break; fi
  [ $((i % 10)) -eq 0 ] && echo "lab files $(adb shell ls $D/out 2>/dev/null | wc -l) (spec $total)"
  sleep 5
done
adb pull "$D/out/." "$OUT/compare/" > /dev/null
adb logcat -d -s CLGL:* AndroidRuntime:E > "$OUT/compare-log.txt" || true
echo "lab spec $SPEC: $total lines, $(ls "$OUT/compare" | grep -c '\.jpg$') rendered, $(ls "$OUT/compare" | grep -c '\.err$') errors" >> "$OUT/summary.txt"
fi
grep -h "LOOK FAILED\|LIVE FAILED\|FATAL" "$OUT"/live/log.txt "$OUT"/shots/*-log.txt "$OUT/compare-log.txt" >> "$OUT/summary.txt" 2>/dev/null || true
grep -h "LIVE " "$OUT/live/log.txt" | sed 's/^.*LIVE /LIVE /' | sort | uniq | head -40 >> "$OUT/summary.txt" || true
echo "--- saved"; cat "$OUT/saved-list.txt"
echo "--- original app folder"; cat "$OUT/original-folder.txt"
echo "--- parity"; cat "$OUT/parity/report.txt" 2>/dev/null | head -80; grep -h "fibParity" "$OUT/parity-log.txt" | tail -5
echo "--- GL log (live)"; grep -v "^-" "$OUT/live/log.txt" | head -60
for f in "$OUT"/shots/*-log.txt; do echo "--- $f"; grep -h "SHOT\|FAILED\|AndroidRuntime" "$f" | head -5; done
cat "$OUT/summary.txt"
