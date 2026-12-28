#!/bin/bash
# Lancé dans l'émulateur par GitHub : galerie d'essai, parcours, puis récupération des vues.
python3 outils/galerie-essai.py > galerie.log 2>&1 & G=$!
adb install -r android/app/build/outputs/apk/debug/app-debug.apk
adb install -r android/app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk
mkdir -p vues
adb shell settings put global hide_error_dialogs 1
adb logcat -c
adb logcat -v time MPP:V AndroidRuntime:E TestRunner:I CameraX:V CameraValidator:V CameraRepository:V Camera2CameraFactory:V CameraManagerGlobal:V CameraService:V CameraProviderManager:V EmulatedCamera:V "*:S" > vues/journal.txt & L=$!
adb shell dumpsys media.camera | head -40 > vues/cameras.txt || true
timeout 900 adb shell am instrument -w fr.fwi360.monphotobooth.test/androidx.test.runner.AndroidJUnitRunner | tee vues/essai.txt
adb shell screencap -p /sdcard/Download/fin.png; adb pull /sdcard/Download/fin.png vues/ || true
adb pull /sdcard/Download/vues vues/ || true
kill $G $L
grep -q "^OK (2 tests)" vues/essai.txt
