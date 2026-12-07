#!/usr/bin/env bash
# Google Play release checks for Crooked Light (com.lissy.fibcam.gl), on one emulator, from a clean install:
# requested permissions, camera refusal and recovery, Save original copy off, capture into Pictures/Crooked Light,
# latest thumbnail, viewer swipe / share / edit / delete, gallery multi-select, and cancelling the system photo picker.
# Every check writes one PASS/FAIL line to $OUT/release/release.txt; screenshots go next to it.
set -u
APK="$1"; OUT="$2"
PKG=com.lissy.fibcam.gl
ACT=$PKG/com.lissy.fibcam.MainActivity
R="$OUT/release"; mkdir -p "$R"
LOG="$R/release.txt"
API=$(adb shell getprop ro.build.version.sdk | tr -d '\r')
echo "API $API" > "$LOG"
ok() { echo "PASS  $1" >> "$LOG"; }
bad() { echo "FAIL  $1" >> "$LOG"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
dump() { adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1; adb shell cat /sdcard/ui.xml | tr '>' '\n'; }
bounds() { dump | grep -i "$1" | grep -o 'bounds="[^"]*"' | head -1 | grep -o '[0-9]\+' | tr '\n' ' ' |
  awk 'NF >= 4 { print int(($1 + $3) / 2), int(($2 + $4) / 2) }'; }
tapOn() { local p; p=$(bounds "$1"); if [ -n "$p" ]; then adb shell input tap $p; return 0; fi; return 1; }
shot() { adb exec-out screencap -p > "$R/$1.png"; }
files() { adb shell 'ls "/sdcard/Pictures/Crooked Light" 2>/dev/null' | tr -d '\r' | grep -c '\.jpg$' || true; }
top() { adb shell dumpsys activity activities | grep -E "topResumedActivity|mResumedActivity|ResumedActivity" | head -1; }
alive() { adb shell pidof $PKG > /dev/null 2>&1; }

# ---- clean install
adb shell am force-stop $PKG; sleep 3                       # release the camera before the uninstall (Android 10's emulated camera hangs otherwise)
adb uninstall $PKG > /dev/null 2>&1 || true
adb shell 'rm -rf "/sdcard/Pictures/Crooked Light"' || true
adb install "$APK" > "$R/install.txt" 2>&1
check "clean install" "grep -q Success '$R/install.txt'"
adb shell dumpsys package $PKG > "$R/package.txt"
sed -n '/requested permissions:/,/install permissions:/p' "$R/package.txt" > "$R/requested.txt"
check "requests the camera permission" "grep -q 'android.permission.CAMERA' '$R/requested.txt'"
check "no photo, storage, internet or install permission requested" \
  "! grep -qE 'READ_MEDIA|READ_EXTERNAL|WRITE_EXTERNAL|INTERNET|REQUEST_INSTALL' '$R/requested.txt'"
grep -E "versionCode|versionName|targetSdk" "$R/package.txt" | head -3 >> "$LOG"

# ---- camera refused, then allowed in Settings
adb logcat -c
adb shell am start -W -n $ACT > /dev/null; sleep 6
shot 01-camera-prompt
tapOn 'resource-id="[^"]*permission_deny[^"]*"' || tapOn 'text="Don.t allow"' || tapOn 'text="Deny"'
sleep 3; shot 02-camera-refused
check "camera refused: explains and stays open" "dump | grep -q 'needs the camera' && alive"
adb shell input keyevent KEYCODE_HOME; sleep 2               # away to Settings, as a person would
adb shell pm grant $PKG android.permission.CAMERA
adb shell am start -W -n $ACT > /dev/null; sleep 10         # back to the app (onResume) with the permission
shot 03-camera-allowed
check "camera allowed in Settings: viewfinder starts" "! dump | grep -q 'needs the camera'"
adb logcat -d -s AndroidRuntime:E > "$R/crash-camera.txt" 2>/dev/null || true

# ---- Save original copy off
adb shell am force-stop $PKG
adb shell am start -W -n $ACT -e fibShot settings > /dev/null; sleep 5
tapOn 'content-desc="Save original copy"'; sleep 1
shot 04-settings-save-original-off
adb shell input swipe 540 1500 540 500 600; sleep 2           # Privacy policy sits below the fold
adb shell input swipe 540 1500 540 500 600; sleep 2
check "Settings shows Privacy policy" "dump | grep -q 'text=\"Privacy policy\"'"
tapOn 'text="Privacy policy"'; sleep 4; shot 05-privacy-policy
top > "$R/privacy-top.txt"
check "Privacy policy opens outside the app" "! grep -q '$PKG' '$R/privacy-top.txt'"
adb shell am force-stop $PKG

# ---- capture with a Look (Save original copy off: one file per shot)
before=$(files)
adb shell am start -W -n $ACT -e fibShot "look:KINO:0" > /dev/null; sleep 10
tapOn 'content-desc="Take photo"' || adb shell input tap 540 2150; sleep 14
shot 06-after-capture
after=$(files)
echo "files in Pictures/Crooked Light: before $before, after one Look shot $after" >> "$LOG"
check "capture saved to Pictures/Crooked Light" "[ $after -gt $before ]"
check "Save original copy off keeps no unfiltered copy" "[ $((after - before)) -eq 1 ]"
adb shell am force-stop $PKG
adb shell am start -W -n $ACT -e fibShot "look:HOLGA:0" > /dev/null; sleep 10
tapOn 'content-desc="Take photo"' || adb shell input tap 540 2150; sleep 14
check "second capture saved" "[ $(files) -eq $((after + 1)) ]"
adb shell 'ls -l "/sdcard/Pictures/Crooked Light"' > "$R/folder.txt" 2>&1 || true
adb pull "/sdcard/Pictures/Crooked Light/." "$R/saved/" > /dev/null 2>&1 || true

# ---- latest thumbnail and the viewer
shot 07-thumbnail
tapOn 'content-desc="Edit the last photo"'; sleep 4; shot 08-viewer
check "thumbnail opens the viewer" "dump | grep -q 'content-desc=\"Share\"'"
adb shell input swipe 900 1000 150 1000 300; sleep 3; shot 09-viewer-swiped
check "viewer swipe (app still running)" "alive"
tapOn 'content-desc="Share"'; sleep 4; shot 10-share
top > "$R/share-top.txt"
check "Share opens Android's share sheet" "grep -qiE 'chooser|resolver|intentresolver' '$R/share-top.txt' || dump | grep -qiE 'android:id/resolver|chooser'"
adb shell input keyevent KEYCODE_BACK; sleep 3
tapOn 'content-desc="Edit"'; sleep 6; shot 11-edit
top > "$R/edit-top.txt"
check "Edit opens the editor" "grep -q 'CropActivity' '$R/edit-top.txt'"
adb shell input keyevent KEYCODE_BACK; sleep 3
adb shell am force-stop $PKG
n=$(files)
adb shell am start -W -n $ACT > /dev/null; sleep 6
tapOn 'content-desc="Edit the last photo"'; sleep 4
tapOn 'content-desc="Delete"'; sleep 2; shot 12-delete-confirm
tapOn 'text="Delete"'; sleep 4
tapOn 'text="Delete"' > /dev/null 2>&1 || tapOn 'text="Allow"' > /dev/null 2>&1 || true   # Android's own prompt, if any
sleep 3; shot 13-after-delete
check "viewer Delete removes the photo" "[ $(files) -eq $((n - 1)) ]"

# ---- gallery: multi-select, then cancel the system photo picker
adb shell am force-stop $PKG
adb shell am start -W -n $ACT > /dev/null; sleep 6
tapOn 'content-desc="Crooked Light gallery"'; sleep 4; shot 14-gallery
tiles=$(dump | grep -c 'content-desc="Photo' || true)
echo "gallery tiles: $tiles, files: $(files)" >> "$LOG"
check "gallery lists the app's photos with no permission prompt" "[ $tiles -ge 1 ] && ! dump | grep -qi 'permission_allow'"
check "no 'Allow photo access' row" "! dump | grep -q 'Allow photo access'"
adb shell am force-stop $PKG
adb shell am start -W -n $ACT -e fibShot "look:KINO:0" > /dev/null; sleep 10
tapOn 'content-desc="Take photo"' || adb shell input tap 540 2150; sleep 14
tapOn 'content-desc="Crooked Light gallery"'; sleep 4
x=$(dump); for i in 1 2; do
  p=$(echo "$x" | grep 'content-desc="Photo' | sed -n "${i}p" | grep -o 'bounds="[^"]*"' | grep -o '[0-9]\+' | tr '\n' ' ' | awk '{ print int(($1 + $3) / 2), int(($2 + $4) / 2) }')
  [ -n "$p" ] && adb shell input tap $p; sleep 1
done
shot 15-gallery-two-selected
check "multi-select: 2 selected" "dump | grep -q '2 selected'"
tapOn 'content-desc="Share"'; sleep 4; shot 16-gallery-share
top > "$R/gshare-top.txt"
check "multi-select Share opens the share sheet" "grep -qiE 'chooser|resolver|intentresolver' '$R/gshare-top.txt' || dump | grep -qiE 'android:id/resolver|chooser'"
adb shell input keyevent KEYCODE_BACK; sleep 3
tapOn 'content-desc="Clear selection"'; sleep 2
adb logcat -c
tapOn 'content-desc="Choose from device"'; sleep 5; shot 17-picker
top > "$R/picker-top.txt"
check "Choose from device opens the system picker" "! grep -q '$PKG/' '$R/picker-top.txt'"
adb shell input keyevent KEYCODE_BACK; sleep 4; shot 18-picker-cancelled
top > "$R/picker-back-top.txt"
check "cancelling the picker returns to the gallery" "grep -q '$PKG/' '$R/picker-back-top.txt' && dump | grep -q 'Select photos'"
adb logcat -d -s AndroidRuntime:E > "$R/crash.txt" 2>/dev/null || true
check "no crash" "! grep -q 'FATAL EXCEPTION' '$R/crash.txt' '$R/crash-camera.txt'"
adb shell am force-stop $PKG
echo "$(grep -c '^PASS' "$LOG") passed, $(grep -c '^FAIL' "$LOG") failed" >> "$LOG"
exit 0
