#!/bin/bash
# Lancé dans l'émulateur par GitHub : galerie d'essai, parcours, puis récupération des vues.
python3 outils/galerie-essai.py > galerie.log 2>&1 & G=$!
# Au doigt : la version brouillée, celle des clients. Les essais Compose ont besoin de la version claire.
if [ "$1" = photographe ] || [ "${1#reel}" != "$1" ] || [ "$1" = doigts ] || [ "${1#demarrage}" != "$1" ]; then adb install -r android/app/build/outputs/apk/essai/app-essai.apk
else adb install -r android/app/build/outputs/apk/debug/app-debug.apk; adb install -r android/app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk; fi
mkdir -p vues
adb shell settings put global hide_error_dialogs 1
adb logcat -c
adb logcat -v time MPP:V AndroidRuntime:E TestRunner:I CameraX:V CameraValidator:V CameraRepository:V Camera2CameraFactory:V CameraManagerGlobal:V CameraService:V CameraProviderManager:V EmulatedCamera:V "*:S" > vues/journal.txt & L=$!
adb shell dumpsys media.camera | head -40 > vues/cameras.txt || true
if [ "$1" = doigts ]; then
  # Appuis au hasard dans l'application normale, sans l'outil d'essai : un plantage arrête tout et reste dans le journal.
  adb shell pm grant fr.fwi360.monphotobooth android.permission.CAMERA
  curl -s localhost:8787/fin/4099000000001 > /dev/null
  adb shell am start -W -a android.intent.action.VIEW -d "monphotobooth://acces/essai1.a2a2a2a2a2a2a2a2a2a2a2a2" fr.fwi360.monphotobooth; sleep 5
  for g in 1 2 3 4; do adb shell monkey -p fr.fwi360.monphotobooth --pct-syskeys 0 --pct-appswitch 5 -s $g --throttle 60 2500 2>&1 | tail -12 | tee -a vues/essai.txt; adb shell screencap -p /sdcard/Download/d$g.png; adb pull /sdcard/Download/d$g.png vues/ || true; done
  kill $G $L; [ "$(grep -c "Events injected: 2500" vues/essai.txt)" = 4 ] && ! grep -q "FATAL EXCEPTION" vues/journal.txt; exit $?
fi
if [ "${1#demarrage}" != "$1" ]; then
  timeout 1500 python3 outils/essai-android-demarrage.py 2>&1 | tee vues/essai.txt
  kill $G $L; grep -q "^FIN" vues/essai.txt; exit $?
fi
if [ "$1" = photographe ]; then
  # Mode photographe : l'application normale, un faux appareil photo au bout du câble.
  python3 outils/faux-appareil.py > faux.log 2>&1 & F=$!
  timeout 1500 python3 outils/essai-android-photographe.py 2>&1 | tee vues/essai.txt
  kill $G $L $F; cat faux.log | tail -20; grep -q "^FIN" vues/essai.txt && ! grep -q "FATAL EXCEPTION" vues/journal.txt; exit $?
fi
if [ "${1#reel}" != "$1" ]; then
  # Comme un client : l'application normale, touchée à l'écran, sans l'outil d'essai.
  timeout 1700 python3 outils/essai-android-reel.py 3 2>&1 | tee vues/essai.txt
  kill $G $L; grep -q "^FIN" vues/essai.txt && ! grep -q "FATAL EXCEPTION" vues/journal.txt; exit $?
fi
if [ "${1#parcours}" != "$1" ]; then
  # Le parcours complet 4 fois de suite : une vignette a manqué deux fois sans cause connue.
  case "$1" in *libre*) fil=libre;; *) fil=principal;; esac
  for k in 1 2 3 4; do adb shell pm clear fr.fwi360.monphotobooth; curl -s "http://localhost:8787/fin/0" > /dev/null || true; timeout 400 adb shell am instrument -w -e fil $fil -e class fr.fwi360.monphotobooth.ParcoursTest#parcours fr.fwi360.monphotobooth.test/androidx.test.runner.AndroidJUnitRunner | tee -a vues/essai.txt; done
  adb pull /sdcard/Download/vues vues/ || true; kill $G $L; [ "$(grep -c "^OK (1 test)" vues/essai.txt)" = 4 ]; exit $?
fi
if [ "${1#connexion}" != "$1" ]; then
  # La même étape 8 fois de suite, pour attraper un plantage rare.
  for k in 1 2 3 4 5 6 7 8; do timeout 120 adb shell am instrument -w -e class fr.fwi360.monphotobooth.ParcoursTest#connexion fr.fwi360.monphotobooth.test/androidx.test.runner.AndroidJUnitRunner | tee -a vues/essai.txt; done
  adb pull /sdcard/Download/vues vues/ || true; kill $G $L; [ "$(grep -c "^OK (1 test)" vues/essai.txt)" = 8 ]; exit $?
fi
timeout 900 adb shell am instrument -w fr.fwi360.monphotobooth.test/androidx.test.runner.AndroidJUnitRunner | tee vues/essai.txt
adb shell screencap -p /sdcard/Download/fin.png; adb pull /sdcard/Download/fin.png vues/ || true
adb pull /sdcard/Download/vues vues/ || true
kill $G $L
grep -q "^OK (3 tests)" vues/essai.txt
