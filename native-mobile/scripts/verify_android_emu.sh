#!/usr/bin/env bash
mkdir -p emu-shots
exec > >(tee emu-shots/emu_script.log) 2>&1
set -e
set -x
trap 'adb logcat -d > emu-shots/adb_logcat.txt 2>/dev/null || true' EXIT

adb install -r dist-apk/Balatro-v1.0.0.apk
adb logcat -c
adb shell am start -W -n com.balatro.native_mobile/.BalatroActivity

READY=0
for i in $(seq 1 25); do
  sleep 2
  adb logcat -d > emu-shots/adb_logcat.txt 2>/dev/null || true
  if grep -qE "BALATRO_BOOT.*menu_ready" emu-shots/adb_logcat.txt; then
    READY=1
    echo "Detected menu_ready at poll $i"
    sleep 3
    break
  fi
  if [ "$i" -ge 12 ] && grep -qE "BALATRO_BOOT.*first_draw" emu-shots/adb_logcat.txt; then
    echo "Detected first_draw at poll $i"
    sleep 3
    break
  fi
  if grep -qE "BALATRO_ERR|Oops! Something went wrong|Process: com\.balatro|AndroidRuntime.*com\.balatro" emu-shots/adb_logcat.txt; then
    echo "Detected fatal error at poll $i"
    break
  fi
done

PID=$(adb shell "pidof com.balatro.native_mobile || true" | tr -d '\r\n ')
echo "App PID after launch: '$PID' (READY=$READY)"
adb logcat -d > emu-shots/adb_logcat.txt
adb shell screencap -p /sdcard/emu_01_title.png || true
adb pull /sdcard/emu_01_title.png emu-shots/emu_01_title.png || true

if [ -z "$PID" ]; then
  echo "ERROR: App process died after launch!"
  tail -n 120 emu-shots/adb_logcat.txt
  exit 1
fi
if grep -qE "BALATRO_ERR|Oops! Something went wrong|Process: com\.balatro|AndroidRuntime.*com\.balatro" emu-shots/adb_logcat.txt; then
  echo "ERROR: Fatal crash detected in logcat!"
  grep -nE -C 5 "BALATRO_ERR|Oops! Something went wrong|Process: com\.balatro|AndroidRuntime" emu-shots/adb_logcat.txt || true
  exit 1
fi

SIZE=$(adb shell wm size 2>/dev/null | tr -d '\r' | grep -oE '[0-9]+x[0-9]+' | tail -n 1 || true)
W=$(echo "$SIZE" | cut -dx -f1 | tr -d ' \r\n')
H=$(echo "$SIZE" | cut -dx -f2 | tr -d ' \r\n')
W=${W:-2340}
H=${H:-1080}
echo "Emulator wm size: ${W}x${H}"
if [ "$W" -lt "$H" ]; then
  TMP=$W; W=$H; H=$TMP
fi

adb shell input tap $((W * 37 / 100)) $((H * 86 / 100))
sleep 10
PID2=$(adb shell "pidof com.balatro.native_mobile || true" | tr -d '\r\n ')
echo "App PID after tap: '$PID2'"
adb shell screencap -p /sdcard/emu_02_after_tap.png || true
adb pull /sdcard/emu_02_after_tap.png emu-shots/emu_02_after_tap.png || true
adb logcat -d > emu-shots/adb_logcat.txt

if [ -z "$PID2" ]; then
  echo "ERROR: App process died after tap!"
  tail -n 120 emu-shots/adb_logcat.txt
  exit 1
fi

grep -E "BALATRO_BOOT|BALATRO_ERR|BalatroFoldable|SDL/APP" emu-shots/adb_logcat.txt || true
