#!/usr/bin/env bash
# Instala el APK de prueba en el emulador, deja unas fotos de muestra y corre
# los flujos de Maestro. Deja las capturas en evidencia/.
set -euo pipefail

APP_ID="com.maiz.galeria"
FLUJOS="${*:-flujos/copia.yaml}"
mkdir -p evidencia

echo "== APK =="
ls -l apk/*.apk
adb wait-for-device
until [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ]; do sleep 3; done

echo "== Instalando =="
adb install -r -g apk/*.apk

echo "== Permisos =="
adb shell pm grant "$APP_ID" android.permission.READ_MEDIA_IMAGES || true
adb shell pm grant "$APP_ID" android.permission.READ_MEDIA_VIDEO || true
adb shell pm grant "$APP_ID" android.permission.POST_NOTIFICATIONS || true
adb shell pm grant "$APP_ID" android.permission.ACCESS_MEDIA_LOCATION || true

echo "== Fotos de muestra =="
rm -rf muestra && mkdir -p muestra
cp muestras/*.jpg muestra/
adb shell mkdir -p /sdcard/Pictures/Prueba || true
adb push muestra/. /sdcard/Pictures/Prueba/
for f in $(ls muestra); do
  adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d "file:///sdcard/Pictures/Prueba/$f" > /dev/null || true
done

echo "== Navegacion de tres botones (como el telefono de Toby) =="
adb shell cmd overlay enable com.android.internal.systemui.navbar.threebutton || true
adb shell settings put secure navigation_mode 0 || true
sleep 3

echo "== Arrancando la app y mirando la pantalla =="
adb shell monkey -p "$APP_ID" -c android.intent.category.LAUNCHER 1 > /dev/null 2>&1 || true
sleep 12
adb exec-out screencap -p > evidencia/00-inicio.png || true
adb shell uiautomator dump /sdcard/ui0.xml > /dev/null 2>&1 || true
adb pull /sdcard/ui0.xml evidencia/ui0.xml > /dev/null 2>&1 || true

echo "== Maestro: $FLUJOS =="
set +e
maestro test $FLUJOS --test-output-dir evidencia 2>&1 | tee evidencia/maestro.txt
set -e
cp -r "$HOME/.maestro/tests/." evidencia/ 2>/dev/null || true
find evidencia -name '*.png' | head -30
echo "== Listo =="
