#!/usr/bin/env bash
# Automatic test of GENESYS CINEMA for Android on an emulator: screenshots of every step go to the private draft.
set -uo pipefail
PKG=com.technologytimeline.genesyscinema.debug
ACT=$PKG/com.technologytimeline.genesyscinema.MainActivity
S=/tmp/shots; mkdir -p $S; N=0; FAIL=0
JOB=$(jq -r .id ci/job.json)
log(){ echo "[emu] $*"; }
bad(){ log "ERRORE: $*"; FAIL=1; }
shot(){ N=$((N+1)); local f; f=$(printf "%s/%02d-%s.png" $S $N "$1"); timeout 30 adb exec-out screencap -p > "$f"; log "foto $f"; }
js(){ timeout 25 python3 ci/cdp.py "$@"; }
attach(){ local pid sock
  for i in $(seq 1 20); do pid=$(adb shell pidof $PKG | tr -d '\r'); [ -n "$pid" ] && sock=$(adb shell cat /proc/net/unix | grep -o "webview_devtools_remote_$pid" | head -1); [ -n "${sock:-}" ] && break; sleep 2; done
  [ -n "${sock:-}" ] || { bad "debug della pagina non trovato"; return 1; }
  adb forward --remove tcp:9222 >/dev/null 2>&1; adb forward tcp:9222 localabstract:$sock >/dev/null && log "pagina collegata ($sock)"; }
waitjs(){ local i end=$((SECONDS + ${2:-30} * 2)); while [ $SECONDS -lt $end ]; do [ "$(js "$1" 2>/dev/null)" = "true" ] && return 0; sleep 2; done; return 1; }
finish(){ adb logcat -d -v time "*:E" | grep -iE "genesyscinema|FATAL|AndroidRuntime|chromium" | tail -60 > $S/logcat-errori.txt
  grep -q "FATAL EXCEPTION" $S/logcat-errori.txt && bad "l'app si è chiusa (FATAL)"
  cd /tmp && zip -qr cinema-emu-$JOB.zip shots && bash $GITHUB_WORKSPACE/ci/upload.sh /tmp/cinema-emu-$JOB.zip
  [ $FAIL = 0 ] && echo "PROVA EMULATORE: tutto OK" || { echo "PROVA EMULATORE: ci sono errori"; exit 1; }; }

adb install -r -g /tmp/test/cinema-debug.apk || exit 1
adb shell settings put global anr_show_background 0
adb shell settings put secure immersive_mode_confirmations confirmed   # no «Viewing full screen» help bubble over the player (a real phone shows it once)   # the emulator's launcher sometimes stops answering: no dialog over the test
anr(){ adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 && adb shell cat /sdcard/ui.xml > /tmp/ui.xml 2>/dev/null || return 0
  grep -q "isn't responding" /tmp/ui.xml || return 0
  local xy; xy=$(python3 -c "
import re,xml.etree.ElementTree as ET
for n in ET.parse('/tmp/ui.xml').iter('node'):
    if (n.get('text') or '')=='Wait':
        a,b,c,d=map(int,re.findall(r'\\d+',n.get('bounds')));print((a+c)//2,(b+d)//2);break")
  [ -n "$xy" ] && { log "finestra «non risponde» chiusa"; adb shell input tap $xy; sleep 1; }; }
# the emulator's network is ready a little after boot: wait for it (the app also retries by itself)
for i in $(seq 1 30); do adb shell "ping -c 1 -W 2 cinema.technology-timeline.com" >/dev/null 2>&1 && { log "rete pronta"; break; }; sleep 3; done
adb logcat -c
timeout 60 adb shell am start -W -n $ACT; sleep 14; shot avvio
attach || { finish; exit 1; }
js "location.protocol" | grep -q file && { log "pagina senza rete all'avvio: riprovo"; js "(document.getElementById('r').click(), true)" >/dev/null; sleep 8; }
waitjs "!!document.querySelector('.langs')" 20 && log "scelta della lingua del sito" || bad "niente scelta della lingua"
js "typeof window.GCAndroid === 'object' && JSON.parse(GCAndroid.info()).platform === 'android'" | grep -q true && log "app riconosciuta dalla pagina" || bad "GCAndroid assente"
js "(document.querySelector('.langs button[lang=it]').click(), document.querySelector('dialog[open] .btn.primary').click(), true)" >/dev/null
sleep 3; shot lingua-scelta
js "(localStorage.setItem('gc.welcomed','true'), localStorage.setItem('gc.version', JSON.stringify('0.1.4')), location.reload(), true)" >/dev/null
sleep 8; waitjs "!!document.querySelector('.hero')" 20 || bad "home non caricata"
shot home
js "document.documentElement.classList.contains('in-app') && !document.querySelector('footer .getapp')" | grep -q true && log "modalità app, niente Scarica l'app" || bad "modalità app"
# ---------- accesso: l'app apre il browser con il codice monouso ----------
adb logcat -c
js "(document.querySelector('.hdr .signin').click(), document.querySelector('dialog[open] .prov').click(), true)" >/dev/null
sleep 6; shot browser-aperto
URL=$(adb logcat -d -s GCLOGIN | grep -o "url=.*" | tail -1 | cut -d= -f2-); log "indirizzo: $URL"
PORT=$(echo "$URL" | sed -n 's/.*#genesys-app=\([0-9]*\)\.\([a-f0-9]*\)\.google.*/\1/p'); NONCE=$(echo "$URL" | sed -n 's/.*#genesys-app=\([0-9]*\)\.\([a-f0-9]*\)\.google.*/\2/p')
[ -n "$PORT" ] && [ -n "$NONCE" ] || bad "codice di accesso non trovato"
adb shell dumpsys activity activities | grep -m1 -E "topResumedActivity|mResumedActivity" | sed 's/^ */[emu] in primo piano: /'
# il sito (nel browser) consegna pass e consenso all'app su 127.0.0.1 (qui fatto dalla prova con il pass di prova)
AID=$(gh api --paginate "repos/$REPO/releases/420089377/assets?per_page=100" --jq '.[] | select(.name=="ci-pass.txt") | .id' | head -1)
PASS=$(gh api "repos/$REPO/releases/assets/$AID" -H "Accept: application/octet-stream" | tr -d '\n\r ')
log "pass di prova: ${#PASS} caratteri, scade $(python3 -c "import sys,json,base64,datetime;p=sys.argv[1].split('.')[1];print(datetime.datetime.fromtimestamp(json.loads(base64.urlsafe_b64decode(p+'='*(-len(p)%4)))['exp']).strftime('%d/%m %H:%M'))" "$PASS")"
CONS=$(python3 -c "
import json,base64,datetime
n=datetime.datetime.utcnow().strftime('%Y-%m-%dT%H:%M:%S.000Z')
g={'version':'2026-10-15.1','country':'IT','region':'','minimumAge':18,'adult':True,'terms':True,'privacy':True,'statistics':False,'acceptedAt':n}
print(base64.urlsafe_b64encode(json.dumps({'genesys':g,'cinema':True,'cinemaTerms':'2026-12-19','acceptedAt':n}).encode()).decode().rstrip('='))")
adb forward tcp:$PORT tcp:$PORT >/dev/null
curl -s -m 15 -o /dev/null -w "[emu] richiesta estranea: %{http_code}\n" -H "Host: evil.example:$PORT" "http://127.0.0.1:$PORT/genesys-login?nonce=$NONCE&token=$PASS"
curl -s -m 15 -o /dev/null -w "[emu] codice sbagliato: %{http_code}\n" -H "Host: 127.0.0.1:$PORT" "http://127.0.0.1:$PORT/genesys-login?nonce=00000000000000000000000000000000&token=$PASS"
R=$(curl -s -m 15 -H "Host: 127.0.0.1:$PORT" "http://127.0.0.1:$PORT/genesys-login?nonce=$NONCE&token=$PASS&consent=$CONS")
echo "$R" | grep -q "genesyscinema" && log "pagina «collegato» con il pulsante Torna all'app" || bad "risposta del ricevitore: ${R:0:120}"
unset PASS
# "Torna all'app"
timeout 30 adb shell am start -W -a android.intent.action.VIEW -d genesyscinema://login >/dev/null; sleep 6
attach >/dev/null || true
waitjs "!!document.querySelector('.hdr .avatar') && !document.querySelector('dialog[open]')" 15 && log "app collegata all'account" || bad "accesso non arrivato nella pagina"
js "JSON.stringify({ready: !!(window.__gcAndroid && window.__gcAndroid.ready), pass: !!localStorage.getItem('gc.pass'), dialog: !!document.querySelector('dialog[open]')})" | sed 's/^/[emu] stato pagina: /'
adb logcat -d -s GCLOGIN | tail -5 | sed 's/^/[emu] /'
js "(() => { const c = JSON.parse(localStorage.getItem('gc.consent') || 'null'); return !!c && c.cinema === true && JSON.parse(localStorage.getItem('gc.pass')).startsWith('GA1.'); })()" | grep -q true && log "pass e consenso salvati sul telefono" || bad "pass o consenso mancanti"
shot app-collegata
# ---------- video cifrato: trailer di PRIMAL DOMINION ----------
js "(location.hash = '#/t/primal-dominion-trailer', true)" >/dev/null; sleep 4; shot scheda-trailer
js "(document.querySelector('.hero .btn.primary').click(), true)" --gesture >/dev/null
waitjs "(() => { const v = document.querySelector('.player video'); return !!v && v.currentTime > 3 && v.videoWidth > 0; })()" 30 && log "il video parte" || bad "il video non parte"
js "(() => { const v = document.querySelector('.player video'); return v ? [Math.round(v.currentTime), v.videoWidth, v.videoHeight] : null; })()" | sed 's/^/[emu] video: /'
shot video
js "(document.querySelector('.ptop .ibtn[aria-label=Fullscreen]').click(), true)" --gesture >/dev/null; sleep 4
js "!!document.fullscreenElement" | grep -q true && log "schermo intero" || bad "schermo intero non attivo"
shot schermo-intero
anr; adb shell input keyevent KEYCODE_BACK; sleep 3
js "!document.fullscreenElement" | grep -q true && log "Indietro chiude lo schermo intero" || bad "schermo intero non chiuso"
shot dopo-indietro
anr; adb shell input keyevent KEYCODE_BACK; sleep 3
js "location.hash" | sed 's/^/[emu] pagina dopo Indietro: /'
# ---------- link esterni: nel browser, mai nell'app ----------
js "(() => { const a = document.createElement('a'); a.href = 'https://genesys.technology-timeline.com/privacy.html'; a.target = '_blank'; document.body.append(a); a.click(); return true; })()" >/dev/null; sleep 4
js "location.host" | sed 's/^/[emu] l app resta su: /'
adb shell dumpsys activity activities | grep -m1 -E "topResumedActivity|mResumedActivity" | sed 's/^ */[emu] dopo il link esterno: /'
shot link-esterno
timeout 30 adb shell am start -W -n $ACT >/dev/null; sleep 3
# ---------- senza rete: pagina in 30 lingue ----------
js "(location.hash = '#/', true)" >/dev/null; sleep 3
adb shell svc wifi disable; adb shell svc data disable; sleep 3
js "(location.reload(), true)" >/dev/null; sleep 8; shot senza-rete
js "location.protocol + ' ' + document.body.innerText.slice(0, 80).replace(/\\n/g, ' ')" | sed 's/^/[emu] senza rete: /'

adb shell svc wifi enable; adb shell svc data enable; sleep 12
sleep 10; js "!!document.querySelector('.hero')" | grep -q true || { js "(location.reload(), true)" >/dev/null; sleep 10; }
attach >/dev/null || true
js "location.host + ' ' + !!document.querySelector('.hero')" | sed 's/^/[emu] dopo Riprova: /'
shot dopo-riprova
# ---------- arabo, da destra ----------
js "(localStorage.setItem('gc.lang', JSON.stringify('ar')), location.hash = '#/films', location.reload(), true)" >/dev/null; sleep 8; shot arabo-film
finish
