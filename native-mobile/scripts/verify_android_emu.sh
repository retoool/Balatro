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

png_wh() {
  node -e "const fs=require('fs');const b=fs.readFileSync(process.argv[1]);if(b.length<24||b[0]!==137||b[1]!==80||b[2]!==78||b[3]!==71){process.exit(1);}console.log(b.readUInt32BE(16)+'x'+b.readUInt32BE(20));" "$1" 2>/dev/null || echo "0x0"
}

echo "=== Verifying Portrait Save Import Picker ==="
adb shell -T run-as com.balatro.native_mobile sh <<'EOF'
set -e
mkdir -p files/save/BalatroMobile
printf 'action=import\nslot=1\nid=999\nfilename=balatro_P1.json\n' > files/save/BalatroMobile/save_io_req.txt.tmp
ls -l files/save/BalatroMobile/save_io_req.txt.tmp
mv files/save/BalatroMobile/save_io_req.txt.tmp files/save/BalatroMobile/save_io_req.txt
EOF

PICKER_PORTRAIT=0
PICKER_SIZE="0x0"
for i in $(seq 1 8); do
  sleep 1
  adb shell screencap -p /sdcard/emu_03_import_picker.png || true
  adb pull /sdcard/emu_03_import_picker.png emu-shots/emu_03_import_picker.png || true
  PICKER_SIZE=$(png_wh emu-shots/emu_03_import_picker.png)
  PW=$(echo "$PICKER_SIZE" | cut -dx -f1)
  PH=$(echo "$PICKER_SIZE" | cut -dx -f2)
  echo "Import picker poll $i: ${PW}x${PH}"
  adb shell dumpsys activity top | grep -E "ACTIVITY|mRequestedOrientation" | head -n 10 || true
  if [ "$PW" -gt 0 ] && [ "$PH" -gt 0 ] && [ "$PW" -lt "$PH" ]; then
    PICKER_PORTRAIT=1
    break
  fi
done

if [ "$PICKER_PORTRAIT" -ne 1 ]; then
  echo "ERROR: Import picker did NOT open in portrait! Last size=$PICKER_SIZE"
  adb logcat -d > emu-shots/adb_logcat.txt
  grep -E "BALATRO_BOOT|BALATRO_ERR|BalatroFoldable|BalatroSavePicker|AndroidRuntime|FATAL" emu-shots/adb_logcat.txt || true
  exit 1
fi
echo "SUCCESS: Import picker opened in portrait ($PICKER_SIZE)"

adb shell input keyevent KEYCODE_BACK
sleep 2
adb shell screencap -p /sdcard/emu_04_after_import_cancel.png || true
adb pull /sdcard/emu_04_after_import_cancel.png emu-shots/emu_04_after_import_cancel.png || true
RET_SIZE=$(png_wh emu-shots/emu_04_after_import_cancel.png)
RW=$(echo "$RET_SIZE" | cut -dx -f1)
RH=$(echo "$RET_SIZE" | cut -dx -f2)
if [ "$RW" -le "$RH" ]; then
  echo "Still portrait ($RET_SIZE) after first BACK; sending second KEYCODE_BACK"
  adb shell input keyevent KEYCODE_BACK
  sleep 2
  adb shell screencap -p /sdcard/emu_04_after_import_cancel.png || true
  adb pull /sdcard/emu_04_after_import_cancel.png emu-shots/emu_04_after_import_cancel.png || true
  RET_SIZE=$(png_wh emu-shots/emu_04_after_import_cancel.png)
  RW=$(echo "$RET_SIZE" | cut -dx -f1)
  RH=$(echo "$RET_SIZE" | cut -dx -f2)
fi
echo "After cancelling import picker: ${RW}x${RH}"
if [ "$RW" -le "$RH" ]; then
  echo "ERROR: Did not return to landscape BalatroActivity after cancelling import picker! size=$RET_SIZE"
  adb logcat -d > emu-shots/adb_logcat.txt
  exit 1
fi

PID3=$(adb shell "pidof com.balatro.native_mobile || true" | tr -d '\r\n ')
echo "App PID after import cancel: '$PID3'"
adb logcat -d > emu-shots/adb_logcat.txt
if [ -z "$PID3" ]; then
  echo "ERROR: App process died after cancelling import picker!"
  tail -n 120 emu-shots/adb_logcat.txt
  exit 1
fi
if grep -qE "BALATRO_ERR|Oops! Something went wrong|Process: com\.balatro|AndroidRuntime.*com\.balatro|FATAL EXCEPTION|ANR in com\.balatro" emu-shots/adb_logcat.txt; then
  echo "ERROR: Fatal crash or ANR detected in logcat after import picker!"
  grep -nE -C 5 "BALATRO_ERR|Oops! Something went wrong|Process: com\.balatro|AndroidRuntime|FATAL EXCEPTION|ANR in com\.balatro" emu-shots/adb_logcat.txt || true
  exit 1
fi

grep -E "BALATRO_BOOT|BALATRO_ERR|BalatroFoldable|BalatroSavePicker|SDL/APP" emu-shots/adb_logcat.txt || true
