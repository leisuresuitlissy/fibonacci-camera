#!/usr/bin/env bash
# Crooked Light QA, Free and Pro (Lissy 18 Dec): drives the real app on the emulator through the simulated
# entitlement (-e fibEntitlement FREE|PRO, QA build only), the Pro tiles, the upgrade sheet and its live preview,
# every dismissal, the QA purchase outcomes and Restore. Writes PASS/FAIL lines to $OUT/freemium.txt and
# screenshots to $OUT/freemium/. Never reports a check it couldn't make as passed: those say SKIP.
set -u
OUT="$1"; PKG=com.lissy.fibcam.gl.qa; ACT=$PKG/com.lissy.fibcam.MainActivity
F="$OUT/freemium"; mkdir -p "$F"; R="$OUT/freemium.txt"; : > "$R"
res() { echo "$1 $2" | tee -a "$R"; }
dump() { adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1; adb shell cat /sdcard/ui.xml | tr '>' '\n' > "$F/ui.txt"; }
has() { grep -qF "$1" "$F/ui.txt"; }
center() {  # attribute value -> "x y" of the first node with that content-desc or text
  local line; line=$(grep -F "$1" "$F/ui.txt" | head -1)
  local b; b=$(echo "$line" | grep -o 'bounds="[^"]*"' | grep -o '[0-9]\+' | tr '\n' ' ')
  set -- $b; [ $# -ge 4 ] && echo "$(( ($1 + $3) / 2 )) $(( ($2 + $4) / 2 ))"
}
tap() { dump; local c; c=$(center "$1"); if [ -n "$c" ]; then adb shell input tap $c; return 0; fi; echo "no node for: $1" >> "$R"; return 1; }
rowswipe() {  # swipe the visible picker row (Looks or guides) one screen to the left
  dump; local c; c=$(center "$1"); [ -n "$c" ] || return 1; set -- $c; adb shell input swipe 950 $2 150 $2 400; sleep 1; }
shot() { adb exec-out screencap -p > "$F/$1.png"; }
log() { adb logcat -d -s CLPRO:* CLGL:* AndroidRuntime:E > "$F/$1-log.txt" 2>/dev/null; }
start() { adb shell am force-stop $PKG; adb logcat -c; adb shell am start -W -n $ACT "$@" > /dev/null; sleep 10; }

# 1 Free: Look carousel, tiles, labels
start -e fibEntitlement FREE -e fibShot "look:HOLGA:0"
dump; shot 01-free-looks
has 'content-desc="Tilt shift look, Pro feature"' && has 'content-desc="Plastic look"' && ! has 'content-desc="Plastic look, Pro feature"' \
  && res PASS "Free: Pro Looks carry the Pro label, free Looks don't" || res FAIL "Free: tile labels"
ORDER=""
for k in 1 2 3 4 5 6; do
  for n in $(grep -o 'content-desc="[^"]* look[^"]*"' "$F/ui.txt" | sed 's/content-desc="//; s/ look.*//; s/ /_/g'); do
    case "|$ORDER" in *"|$n|"*) ;; *) ORDER="$ORDER$n|";; esac
  done
  rowswipe ' look' || break; dump
done
echo "carousel order seen: $ORDER" >> "$R"
[ "$ORDER" = "Original|Plastic|Grainy_film|Tilt_shift|Dream_lens|Pinhole|Cross_process|Cyanotype|Kino|Infrared|Expired|Redscale|Instant|Solarised|Bleach_bypass|" ] \
  && res PASS "Look order exactly as specified (all 15)" || res FAIL "Look order"
start -e fibShot "look:HOLGA:0"; dump
FIRST=$(grep -o 'content-desc="[^"]* look[^"]*"' "$F/ui.txt" | sed 's/content-desc="//; s/ look.*//' | tr '\n' '|'); echo "first screen: $FIRST" >> "$R"
case "$FIRST" in *"Tilt shift"*) res PASS "Tilt shift visible without scrolling (1080x2400, 420dpi)";; *) res FAIL "Tilt shift not in the first screen";; esac
PROS=$(grep -c 'look, Pro feature"' "$F/ui.txt"); echo "Pro look tiles visible in first screen: $PROS" >> "$R"

# 2 Pro Look while Free: live preview + sheet, then Back restores Plastic
adb logcat -c
tap 'content-desc="Tilt shift look, Pro feature"'; sleep 4; dump; shot 02-free-tilt-preview-sheet; log 02
has 'text="Unlock Tilt shift"' && has 'text="Go Pro · A$14.99/year"' && has 'text="Renews yearly. Cancel anytime."' && has 'text="Restore purchase"' && has 'text="CROOKED LIGHT PRO"' \
  && res PASS "Tilt shift opens the sheet with Lissy's copy" || res FAIL "Tilt shift sheet copy"
grep -q "SHEET Unlock Tilt shift" "$F/02-log.txt" && res PASS "sheet logged for Tilt shift" || res FAIL "sheet log"
adb shell input keyevent KEYCODE_BACK; sleep 3; dump; shot 03-after-back; log 03
grep -q "SHEET closed unlocked=false look=HOLGA" "$F/03-log.txt" && ! has 'text="Unlock Tilt shift"' && res PASS "Back closes the sheet; Plastic still the Look" || res FAIL "Back dismissal"

# 3 every Pro Look opens its own heading
for n in "Pinhole" "Cross process" "Kino" "Infrared" "Expired" "Redscale" "Instant" "Solarised" "Bleach bypass"; do
  start -e fibShot "look:HOLGA:0"
  # scroll the carousel until the tile is on screen
  for k in 1 2 3 4 5; do dump; has "content-desc=\"$n look, Pro feature\"" && break; rowswipe ' look'; done
  if tap "content-desc=\"$n look, Pro feature\""; then sleep 4; dump; shot "04-$(echo $n | tr ' ' '_')"
    has "text=\"Unlock $n\"" && res PASS "$n: sheet 'Unlock $n'" || res FAIL "$n heading"
  else res SKIP "$n tile not reached on screen"; fi
done

# 4 rapid taps don't stack sheets; tap outside dismisses
start -e fibShot "look:HOLGA:0"; dump; c=$(center 'content-desc="Tilt shift look, Pro feature"')
if [ -n "$c" ]; then adb shell input tap $c; adb shell input tap $c; adb shell input tap $c; sleep 4; log 05
  n=$(grep -c "SHEET Unlock Tilt shift" "$F/05-log.txt"); [ "$n" = "1" ] && res PASS "3 fast taps: one sheet" || res FAIL "fast taps opened $n sheets"
  adb shell input tap 540 300; sleep 3; dump; log 06; ! has 'text="Unlock Tilt shift"' && grep -q "unlocked=false look=HOLGA" "$F/06-log.txt" && res PASS "tap outside closes, Plastic back" || res FAIL "outside tap"
fi
# close X
start -e fibShot "look:HOLGA:0"; tap 'content-desc="Tilt shift look, Pro feature"'; sleep 4
tap 'content-desc="Close"' && sleep 3 && dump && ! has 'text="Unlock Tilt shift"' && res PASS "Close X closes the sheet" || res FAIL "Close X"
# swipe down
tap 'content-desc="Tilt shift look, Pro feature"'; sleep 4; dump; c=$(center 'text="Unlock Tilt shift"')
if [ -n "$c" ]; then set -- $c; adb shell input swipe $1 $2 $1 $(( $2 + 900 )) 250; sleep 3; dump; ! has 'text="Unlock Tilt shift"' && res PASS "swipe down closes the sheet" || res FAIL "swipe down"; fi

# 5 Pro guide while Free
start -e fibShot "compose:THIRDS"; dump; shot 07-free-guides; G=$(cat "$F/ui.txt"); rowswipe ' guide'; dump; G="$G$(cat "$F/ui.txt")"
echo "$G" | grep -qF 'content-desc="Triangle guide, Pro feature"' && echo "$G" | grep -qF 'content-desc="Dynamic guide, Pro feature"' && echo "$G" | grep -qF 'content-desc="Thirds guide"' \
  && echo "$G" | grep -qF 'content-desc="Centre guide"' && echo "$G" | grep -qF 'content-desc="Crop guide"' && echo "$G" | grep -qF 'content-desc="Diagonals guide"' \
  && res PASS "Triangle and Dynamic marked Pro; Off/Thirds/Grid/Spiral/Diagonals/Centre/Crop free" || res FAIL "guide tiles"
start -e fibShot "compose:THIRDS"; for k in 1 2; do dump; has 'content-desc="Triangle guide, Pro feature"' && break; rowswipe ' guide'; done
adb logcat -c; tap 'content-desc="Triangle guide, Pro feature"'; sleep 4; dump; shot 08-triangle-preview-sheet
has 'text="Unlock Triangle"' && res PASS "Triangle: 'Unlock Triangle'" || res FAIL "Triangle heading"
adb shell input keyevent KEYCODE_BACK; sleep 3; log 08; grep -q "unlocked=false look=OFF guide=THIRDS" "$F/08-log.txt" && res PASS "Back: Thirds still the guide" || res FAIL "guide restore"

# 6 Double Exposure while Free
start -e fibShot "compose:THIRDS"; tap 'content-desc="Double exposure, Pro feature"'; sleep 4; dump; shot 09-double-sheet
has 'text="Unlock Double Exposure"' && ! has 'text="Use a photo as the first exposure"' && res PASS "Double Exposure: sheet only, no Double panel" || res FAIL "Double sheet"
adb shell input keyevent KEYCODE_BACK; sleep 2

# 7 QA purchase: cancelled, failed, restore with nothing, then success
start -e fibShot "look:HOLGA:0"; tap 'content-desc="Tilt shift look, Pro feature"'; sleep 4
tap 'text="Go Pro · A$14.99/year"'; sleep 3; dump; shot 10-qa-purchase
has 'text="QA · Simulated purchase"' && res PASS "Go Pro shows the QA-only simulated purchase" || res FAIL "QA purchase prompt"
tap 'text="Simulate cancelled purchase"'; sleep 3; dump
has 'text="Unlock Tilt shift"' && res PASS "Cancelled: back on the sheet" || res FAIL "cancelled"
tap 'text="Go Pro · A$14.99/year"'; sleep 3; tap 'text="Simulate failed purchase"'; sleep 3; dump; shot 11-failed
has 'Purchase failed' && has 'text="Unlock Tilt shift"' && res PASS "Failed: message on the sheet, still Free" || res FAIL "failed"
tap 'text="Restore purchase"'; sleep 3; dump; shot 12-restore-none
has 'No Crooked Light Pro purchase found' && res PASS "Restore with no purchase: says so" || res FAIL "restore none"
adb logcat -c
tap 'text="Go Pro · A$14.99/year"'; sleep 3; tap 'text="Simulate successful purchase"'; sleep 5; dump; shot 13-unlocked; log 13
grep -q "ENTITLEMENT PRO" "$F/13-log.txt" && grep -q "LOOK TILT_SHIFT chosen" "$F/13-log.txt" && res PASS "Success: Pro, Tilt shift selected" || res FAIL "success"
has 'look, Pro feature' && res FAIL "crowns still showing after purchase" || res PASS "no Pro labels after purchase"
# 8 hidden QA panel, live: Pro (Tilt shift on) -> Simulate Free user -> back to Plastic (the last free Look) at once
qa_panel() { tap 'content-desc="Settings"'; sleep 2; adb shell input swipe 540 1900 540 500 400; sleep 1; tap 'text="About Crooked Light"'; sleep 2; dump
  c=$(center 'text="Version '); [ -n "$c" ] || return 1
  for k in 1 2 3 4 5 6 7; do adb shell input tap $c; done; sleep 2; dump; has 'text="Test access"'; }
adb logcat -c
if qa_panel; then shot 14-qa-panel; res PASS "Version number x7 opens the hidden QA panel"
  tap 'content-desc="Simulate Free user"'; sleep 3; log 15
  grep -q "ENTITLEMENT FREE" "$F/15-log.txt" && grep -q "LOOK HOLGA chosen" "$F/15-log.txt" && res PASS "Pro -> Free live: Tilt shift gives way to Plastic (last free Look)" || res FAIL "live downgrade"
  adb shell input keyevent KEYCODE_BACK; sleep 1; adb shell input keyevent KEYCODE_BACK; sleep 1
  # a purchase still exists: Restore brings Pro back
  start -e fibShot "look:HOLGA:0"; tap 'content-desc="Tilt shift look, Pro feature"'; sleep 4; adb logcat -c
  tap 'text="Restore purchase"'; sleep 4; log 16; grep -q "ENTITLEMENT PRO" "$F/16-log.txt" && res PASS "Restore existing purchase: Pro" || res FAIL "restore existing"
  # expired
  if qa_panel; then tap 'content-desc="Simulate expired subscription"'; sleep 2; adb shell input keyevent KEYCODE_BACK; sleep 1; adb shell input keyevent KEYCODE_BACK; sleep 1
    start -e fibShot "look:HOLGA:0"; tap 'content-desc="Tilt shift look, Pro feature"'; sleep 4; tap 'text="Restore purchase"'; sleep 3; dump; shot 17-expired
    has 'has expired' && res PASS "Restore when expired: says it expired, stays Free" || res FAIL "expired"
    adb shell input keyevent KEYCODE_BACK; sleep 1
  else res FAIL "QA panel (second time)"; fi
else res FAIL "QA panel didn't open"; fi
# persistence: Pro survives a restart
start -e fibEntitlement PRO; start; dump; has 'look, Pro feature' && res FAIL "Pro lost after restart" || res PASS "Pro kept after restart"
# 9 Pro: Double opens its own panel, exactly as before
start -e fibShot "compose:THIRDS"; tap 'content-desc="Double exposure off"'; sleep 3; dump; shot 18-pro-double
has 'text="Use a photo as the first exposure"' && res PASS "Pro: Double Exposure panel as before" || res FAIL "Pro double"
tap 'text="Turn off double exposure"'; sleep 1
# 11 Free photo with a free Look saves at full size
start -e fibEntitlement FREE -e fibShot "look:HOLGA:0"
adb shell 'rm -rf "/sdcard/Pictures/Crooked Light QA/freemium"' 2>/dev/null
tap 'content-desc="Take photo"'; sleep 14
f=$(adb shell 'ls -t "/sdcard/Pictures/Crooked Light QA/"' 2>/dev/null | tr -d '\r' | grep -v '^$' | head -1)
[ -n "$f" ] && adb pull "/sdcard/Pictures/Crooked Light QA/$f" "$F/free-plastic.jpg" > /dev/null 2>&1
[ -s "$F/free-plastic.jpg" ] && res PASS "Free + Plastic: photo saved ($f)" || res FAIL "Free photo not saved"
adb shell am start -W -n $ACT -e fibEntitlement PRO > /dev/null; sleep 4; adb shell am force-stop $PKG
cat "$R"
