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
adb shell getprop sys.boot_completed | tr -d '\r'
until [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ]; do sleep 3; done

echo "== Instalando =="
adb install -r -g apk/galeria-prueba.apk

echo "== Permisos =="
adb shell pm grant "$APP_ID" android.permission.READ_MEDIA_IMAGES || true
adb shell pm grant "$APP_ID" android.permission.READ_MEDIA_VIDEO || true
adb shell pm grant "$APP_ID" android.permission.POST_NOTIFICATIONS || true
adb shell pm grant "$APP_ID" android.permission.ACCESS_MEDIA_LOCATION || true

echo "== Fotos de muestra =="
rm -rf muestra && mkdir -p muestra
python3 - <<'PY'
from PIL import Image, ImageDraw
for i, color in enumerate([(200, 60, 60), (60, 140, 200), (80, 180, 90), (230, 180, 40)], start=1):
    im = Image.new('RGB', (1200, 900), color)
    d = ImageDraw.Draw(im)
    d.rectangle([80, 80, 1120, 820], outline=(255, 255, 255), width=12)
    d.text((120, 420), f"Muestra {i}", fill=(255, 255, 255))
    im.save(f"muestra/foto{i}.jpg", quality=90)
print("muestras listas")
PY
adb shell mkdir -p /sdcard/Pictures/Prueba || true
adb push muestra/. /sdcard/Pictures/Prueba/
for f in $(ls muestra); do
  adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d "file:///sdcard/Pictures/Prueba/$f" > /dev/null || true
done
adb shell ls -l /sdcard/Pictures/Prueba || true

echo "== Maestro: $FLUJOS =="
set +e
maestro test $FLUJOS --format junit --output evidencia/maestro.xml 2>&1 | tee evidencia/maestro.txt
set -e
find . -maxdepth 3 -name '*.png' -newermt '-10 minutes' -not -path './evidencia/*' -exec cp {} evidencia/ \; 2>/dev/null || true
ls -l evidencia
echo "== Listo =="
