#!/usr/bin/env bash
# Automatic test of GENESYS for Android on an emulator: screenshots of every step go to the private draft.
set -uo pipefail
PKG=com.technologytimeline.genesys.debug
ACT=$PKG/com.technologytimeline.genesys.MainActivity
S=/tmp/shots; mkdir -p $S; N=0
log(){ echo "[emu] $*"; }
# if the emulator dies (t15: closed when the new Home appeared) stop at once and keep photos + system log
alive(){ adb get-state >/dev/null 2>&1 && return 0; log "ERRORE: emulatore chiuso prima di '$1'"; tail -c 300000 /tmp/logcat-all.txt > $S/logcat-fine.txt 2>/dev/null
  log "memoria del computer di prova:"; free -m | sed -n 1,3p; log "avvisi del sistema:"; sudo dmesg 2>/dev/null | grep -iE "out of memory|oom-kill|killed process|segfault|qemu|traps:" | tail -8
  find /tmp/android-runner -type f 2>/dev/null | head -30 | while read -r f; do ls -la "$f"; done
  tar czf $S/emu-crash.tgz -C /tmp/android-runner . 2>/dev/null; ls -la $S/emu-crash.tgz; ps aux | grep -c "[q]emu-system" | sed 's/^/processi emulatore vivi: /'
  cd /tmp && zip -qr emu-shots${VAR:+-$VAR}.zip shots && bash $GITHUB_WORKSPACE/ci/upload.sh /tmp/emu-shots${VAR:+-$VAR}.zip; exit 1; }
shot(){ alive "$1"; N=$((N+1)); local f=$(printf "%s/%02d-%s.png" $S $N "$1"); adb exec-out screencap -p > "$f"; log "foto $f"; }
dump(){ for i in 1 2 3 4 5; do adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 && adb shell cat /sdcard/ui.xml > /tmp/ui.xml && return 0; sleep 2; done; return 1; }
# tap the first element whose text or description contains $1
# the emulator sometimes shows "Pixel Launcher isn't responding" over everything: answer "Wait"
anr(){ grep -q "isn't responding" /tmp/ui.xml 2>/dev/null || return 0
  local xy; xy=$(python3 -c "
import re,xml.etree.ElementTree as ET
for n in ET.parse('/tmp/ui.xml').iter('node'):
    if (n.get('text') or '') in ('Wait','Close app'):
        a,b,c,d=map(int,re.findall(r'\\d+',n.get('bounds')));print((a+c)//2,(b+d)//2)
        if n.get('text')=='Wait': break
" | tail -1); [ -n "$xy" ] && { log "finestra 'non risponde' chiusa"; adb shell input tap $xy; sleep 2; dump; }; }
tap(){ dump || { log "dump fallito"; return 1; }; anr
  local xy; xy=$(python3 - "$1" <<'PY'
import sys,re,xml.etree.ElementTree as ET
want=sys.argv[1]; exact=want.startswith('='); want=want.lstrip('='); t=ET.parse('/tmp/ui.xml')
want=want.lower()  # 0.2.6: the main buttons are written in capital letters
match=(lambda v: v.lower()==want) if exact else (lambda v: want in v.lower())
for n in t.iter('node'):
    if match(n.get('text') or '') or match(n.get('content-desc') or ''):
        a,b,c,d=map(int,re.findall(r'\d+',n.get('bounds'))); print((a+c)//2,(b+d)//2); break
PY
)
  [ -n "$xy" ] || { log "non trovato: $1"; return 1; }
  log "tocco '$1' a $xy"; adb shell input tap $xy; }
waitfor(){ for i in $(seq 1 ${2:-30}); do dump && grep -q "$1" /tmp/ui.xml && return 0; sleep 2; done; log "attesa scaduta: $1"; return 1; }
texts(){ dump && anr; python3 -c "
import xml.etree.ElementTree as ET
print(' | '.join(n.get('text') for n in ET.parse('/tmp/ui.xml').iter('node') if n.get('text'))[:1500])"; }

adb install -r -g /tmp/test/genesys-debug.apk || exit 1
adb logcat -c; (adb logcat -v time "*:W" > /tmp/logcat-all.txt 2>/dev/null &)
log "disegno del telefono di prova: $(adb shell getprop debug.hwui.renderer) / $(adb shell getprop ro.hardware.vulkan) / $(adb shell getprop debug.renderengine.backend)"
# 0.2.6 (14 dic): nuova grafica (acciaio, riflessi, Oxanium + Jura): Home con gioco in evidenza, tutti i giochi, pagina del gioco
adb shell am start -W -n $ACT; sleep 6; shot lingua; tap "Italiano"; sleep 1; shot lingua-scelta; tap "Continua"; sleep 3; shot accesso
AID=$(gh api --paginate "repos/$REPO/releases/420089377/assets?per_page=100" --jq '.[] | select(.name=="ci-pass.txt") | .id' | head -1)
PASS=$(gh api "repos/$REPO/releases/assets/$AID" -H "Accept: application/octet-stream" | tr -d '\n\r ')
log "pass di prova: ${#PASS} caratteri"
# t19: the emulator closed when the new Home appeared (t15, t18). Start with every new drawing effect off, then switch
# them on one at a time: the first one that closes the emulator is the one to fix.
ALL="glow,edge,metal,shadow,hero,rows,amb,refl"
adb shell am start -W -n $ACT --es genesys_test_fx "$ALL" --es genesys_test_pass "$PASS" --es genesys_test_consent "'{\"v\":\"2026-10-15.2\",\"c\":\"IT\",\"s\":true}'"
sleep 14; alive "home con gli effetti spenti"; log "home con gli effetti spenti: il telefono regge"; shot fx-0-spenti; texts
OFF="$ALL"
# t22: riflessi prima dell'alone (t21 si e' chiuso con l'alone, i riflessi non erano ancora provati); attesa lunga dopo ognuno
for k in glow edge metal shadow hero rows refl amb; do
  OFF=$(echo "$OFF" | tr ',' '\n' | grep -vx "$k" | paste -sd, -)
  adb shell am start -n $ACT --es genesys_test_fx "${OFF:-none}" >/dev/null 2>&1; W=5; case $k in rows|refl|amb) W=18;; esac; sleep $W
  alive "effetto $k"; shot fx-$k; sleep 2; alive "foto di $k"; log "effetto $k acceso: il telefono regge"
done
shot home; texts
dump; anr; grep -q "Novità di GENESYS" /tmp/ui.xml && log "ERRORE: novità mostrate alla prima installazione" || log "prima installazione: nessuna finestra novità (giusto)"
grep -q 'IN EVIDENZA' /tmp/ui.xml && log "home: IN EVIDENZA ok" || log "ERRORE: home senza IN EVIDENZA"
grep -q 'TUTTI I GIOCHI' /tmp/ui.xml && log "home: tasto TUTTI I GIOCHI ok" || log "ERRORE: home senza TUTTI I GIOCHI"
adb shell input swipe 500 1700 500 900 500; sleep 2; shot home-file; texts
adb shell input swipe 500 1700 500 700 500; sleep 2; shot home-file2
grep -c 'text="DEMO"' /tmp/ui.xml >/dev/null
adb shell input swipe 500 700 500 1900 300; sleep 1; adb shell input swipe 500 700 500 1900 300; sleep 2
tap "TUTTI I GIOCHI" && sleep 3; shot tutti; texts
dump; grep -q 'GENESYS · 30' /tmp/ui.xml && log "tutti i giochi: 30 giochi ok" || log "ERRORE: tutti i giochi senza conteggio 30"
adb shell input swipe 500 1700 500 800 500; sleep 2; shot tutti-2; dump
grep -q 'text="DEMO"\|· DEMO' /tmp/ui.xml && log "tutti i giochi: DEMO visibile" || log "nota: DEMO non in questa schermata"
adb shell input swipe 500 800 500 1900 300; sleep 2
tap "=7TH DAY" && sleep 3; shot pagina-7th-day; texts
dump; grep -q 'PIATTAFORME' /tmp/ui.xml && grep -q 'PREZZO' /tmp/ui.xml && grep -q 'GRATIS' /tmp/ui.xml && log "pagina: riquadri ok" || log "ERRORE: riquadri della pagina"
adb shell input swipe 500 1700 500 700 500; sleep 2; shot pagina-7th-day-2; texts
grep -qi 'Scarica gratis' /tmp/ui.xml || { dump; grep -qi 'Scarica gratis' /tmp/ui.xml; } && log "pagina: tasto Scarica gratis ok" || log "ERRORE: tasto Scarica gratis non trovato"
adb shell input keyevent 4; sleep 2
tap "TUTTI I GIOCHI" && sleep 2; tap "Cerca un gioco" && sleep 1; adb shell input text "primal%sdom"; sleep 3; shot cerca-primal; tap "=Primal Dominion"
sleep 3; shot pagina-primal; adb shell input swipe 500 1700 500 700 500; sleep 2; shot pagina-primal-2; texts
adb shell input keyevent 4; sleep 2; dump; grep -q 'IN EVIDENZA' /tmp/ui.xml || { adb shell input keyevent 4; sleep 2; }; shot ritorno-home
dump; grep -q 'IN EVIDENZA' /tmp/ui.xml && log "indietro: di nuovo sulla home ok" || log "ERRORE: indietro non torna alla home"
tap "LA MIA LIBRERIA" && sleep 2; shot libreria; texts
tap "IMPOSTAZIONI" && sleep 2; shot impostazioni; texts
# novità 0.2.6 una volta (da 0.2.5)
adb shell am force-stop $PKG; sleep 1
adb shell am start -W -n $ACT --es genesys_test_seen 0.2.5 --es genesys_test_language it; sleep 5; shot novita-026; texts
dump; anr; grep -q "Novità di GENESYS 0.2.6" /tmp/ui.xml && log "novità 0.2.6 mostrate: ok" || log "ERRORE: novità 0.2.6 non mostrate"
grep -q "Nuova grafica" /tmp/ui.xml && log "novità 0.2.6: testo ok" || log "ERRORE: testo novità 0.2.6"
grep -q "MARS 2049" /tmp/ui.xml && log "ERRORE: da 0.2.5 mostra anche 0.2.5" || log "da 0.2.5: solo 0.2.6 (giusto)"
tap "Ho capito"; sleep 2
adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT; sleep 5
dump; anr; grep -q "Novità di GENESYS" /tmp/ui.xml && log "ERRORE: novità mostrate due volte" || log "riaperta: novità non ripetute (giusto)"
for L in ar de ru ja; do
  adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT --es genesys_test_language $L >/dev/null; sleep 6; shot home-$L; texts
  adb shell input swipe 500 1700 500 900 500; sleep 2; shot home-$L-2
done
adb logcat -d -t 600 | grep -iE "genesys|AndroidRuntime|FATAL" | tail -80 > $S/logcat.txt
grep -E "FATAL|AndroidRuntime" $S/logcat.txt | head -8
cd /tmp && zip -qr emu-shots${VAR:+-$VAR}.zip shots && ls -l emu-shots${VAR:+-$VAR}.zip
bash $GITHUB_WORKSPACE/ci/upload.sh /tmp/emu-shots${VAR:+-$VAR}.zip
