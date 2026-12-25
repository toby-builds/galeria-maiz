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

echo "== Fotos de muestra en varias carpetas =="
rm -rf muestra && mkdir -p muestra
i=0
for album in Pictures/Prueba DCIM/Camera Pictures/Screenshot Download; do
  adb shell mkdir -p "/sdcard/$album" || true
  for n in 1 2; do
    i=$((i+1))
    src="muestras/muestra$(( (i-1)%4 + 1 )).jpg"
    out="muestra/foto$i.jpg"
    cp "$src" "$out"
    printf 'album-%s-%s' "$album" "$n" >> "$out"
    adb push "$out" "/sdcard/$album/foto$i.jpg" > /dev/null
    adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d "file:///sdcard/$album/foto$i.jpg" > /dev/null || true
  done
done
echo "== Video de muestra (para el editor) =="
if [ -f muestras/video.mp4 ]; then
  adb push muestras/video.mp4 /sdcard/DCIM/Camera/muestra-video.mp4 > /dev/null
  adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d "file:///sdcard/DCIM/Camera/muestra-video.mp4" > /dev/null 2>&1 || true
  echo "video de muestra puesto ($(stat -c %s muestras/video.mp4) bytes)"
else
  echo "no hay muestras/video.mp4"
fi

echo "== Red: se puede llegar al servidor desde aqui? =="
SERV="${WORKER_URL:-https://galeria-indice.avisos-prueba-zs2gdg.workers.dev}"
{
  echo "-- desde el runner --"
  curl -sS -o /dev/null -w "http %{http_code}\n" --max-time 20 "$SERV/api/v1/estado" -H "Authorization: Bearer ${INDEX_SECRET:-}" || echo "curl del runner fallo"
  echo "-- DNS dentro del emulador --"
  adb shell getprop | grep -i "dns" || true
  echo "-- ping del host dentro del emulador --"
  adb shell "ping -c 1 -W 3 galeria-indice.avisos-prueba-zs2gdg.workers.dev" 2>&1 | tail -3 || true
  echo "-- wget del emulador --"
  adb shell "toybox wget -q -O - --header='Authorization: Bearer ${INDEX_SECRET:-}' '$SERV/api/v1/estado'" 2>&1 | head -3 || true
  echo "-- curl del emulador (si existe) --"
  adb shell "curl -sS -o /dev/null -w 'http %{http_code}' --max-time 15 '$SERV/api/v1/estado' -H 'Authorization: Bearer ${INDEX_SECRET:-}'" 2>&1 | head -3 || true
} | tee evidencia/red.txt
# el DNS privado de Android a veces rompe el saludo TLS con algunos servidores
adb shell settings put global private_dns_mode off > /dev/null 2>&1 || true

echo "== Albumes preparados: $(adb shell ls /sdcard/Pictures /sdcard/DCIM /sdcard/Download | tr '\n' ' ')"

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
# Maestro no siempre ve el entorno del paso: se lo pasamos explícito.
EXTRA=""
if [ -n "${DAV_USER:-}" ]; then EXTRA="$EXTRA -e DAV_USER=$DAV_USER"; fi
if [ -n "${DAV_PASS:-}" ]; then EXTRA="$EXTRA -e DAV_PASS=$DAV_PASS"; fi
if [ -n "${INDEX_SECRET:-}" ]; then EXTRA="$EXTRA -e INDEX_SECRET=$INDEX_SECRET"; fi
echo "credenciales del servidor para la prueba: usuario=$([ -n "${DAV_USER:-}" ] && echo presente || echo ausente) contrasena=$([ -n "${DAV_PASS:-}" ] && echo presente || echo ausente)"
set +e
maestro test $FLUJOS $EXTRA --test-output-dir evidencia 2>&1 | tee evidencia/maestro.txt
set -e

echo "== Repitiendo en modo oscuro =="
adb shell cmd uimode night yes > /dev/null 2>&1 || true
sleep 4
adb shell monkey -p "$APP_ID" -c android.intent.category.LAUNCHER 1 > /dev/null 2>&1 || true
sleep 10
set +e
maestro test $FLUJOS $EXTRA --test-output-dir evidencia-oscuro 2>&1 | tee -a evidencia/maestro.txt
set -e
find evidencia-oscuro -name '*.png' 2>/dev/null | while read -r f; do
  cp "$f" "evidencia/oscuro-$(basename "$f")" 2>/dev/null || true
done
adb shell cmd uimode night no > /dev/null 2>&1 || true
cp -r "$HOME/.maestro/tests/." evidencia/ 2>/dev/null || true
adb shell uiautomator dump /sdcard/ui1.xml > /dev/null 2>&1 || true
adb pull /sdcard/ui1.xml evidencia/ui1.xml > /dev/null 2>&1 || true
adb logcat -d > evidencia/logcat.txt 2>/dev/null || true
adb shell dumpsys activity activities > evidencia/actividades.txt 2>/dev/null || true
find evidencia -name '*.png' | head -30
echo "== Listo =="

echo "== Capturas del editor de video (toques directos) =="
pantalla=$(adb shell wm size | tr -d '\r' | sed 's/.*: //')
ancho=${pantalla%x*}
alto=${pantalla#*x}
echo "pantalla ${ancho}x${alto}"
tapa() { adb exec-out screencap -p > "evidencia/$1.png" || true; }
punto() { adb shell input tap "$1" "$2" || true; }
# pestaña de videos, miniatura del video, lapiz de editar
punto $((ancho*38/100)) $((alto*90/100)); sleep 3
punto $((ancho*12/100)) $((alto*33/100)); sleep 4
tapa ed-01-video-abierto
punto $((ancho*9/100)) $((alto*87/100)); sleep 2
punto $((ancho*9/100)) $((alto*87/100)); sleep 6
tapa ed-02-editor
# ajustar duracion: primer boton grande
punto $((ancho*18/100)) $((alto*78/100)); sleep 4
tapa ed-03-duracion
adb shell input keyevent 4; sleep 2
# ajustar encuadre: segundo boton grande
punto $((ancho*50/100)) $((alto*78/100)); sleep 4
tapa ed-04-encuadre
adb shell input keyevent 4; sleep 2
tapa ed-05-editor-final

