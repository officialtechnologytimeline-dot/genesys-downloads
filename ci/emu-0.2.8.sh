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
# 0.2.8 (16 dic): solo la Home (niente "Tutti i giochi"), libreria con mini locandine, ricerca e ordine
pos(){ dump >/dev/null; python3 - "$@" <<'PY'
import sys,re,xml.etree.ElementTree as ET
want=sys.argv[1:]; got=[]
for n in ET.parse('/tmp/ui.xml').iter('node'):
    t=n.get('text') or ''
    if t in want:
        a,b,c,d=map(int,re.findall(r'\d+',n.get('bounds'))); got.append((b//40,a,t))
print(' > '.join(t for _,_,t in sorted(got)))
PY
}
adb shell am start -W -n $ACT --es genesys_test_pass "$PASS" --es genesys_test_consent "'{\"v\":\"2026-10-15.2\",\"c\":\"IT\",\"s\":true}'"
sleep 14; shot home; texts
dump; anr; grep -q "Novità di GENESYS" /tmp/ui.xml && log "ERRORE: novità mostrate alla prima installazione" || log "prima installazione: nessuna finestra novità (giusto)"
grep -q 'TUTTI I GIOCHI' /tmp/ui.xml && log "ERRORE: la home mostra ancora TUTTI I GIOCHI" || log "home senza TUTTI I GIOCHI (giusto)"
grep -q 'content-desc="Cerca un gioco"' /tmp/ui.xml && log "ERRORE: la home ha ancora la lente" || log "home senza lente (giusto)"
grep -q 'DISPONIBILE' /tmp/ui.xml && log "home: sezione DISPONIBILE ok" || log "ERRORE: home senza DISPONIBILE"
adb shell input swipe 500 1700 500 900 500; sleep 2; shot home-file; texts
tap "=IN LAVORAZIONE" && sleep 2; dump; grep -q 'GENESYS · 30' /tmp/ui.xml && log "ERRORE: il titolo di sezione apre ancora tutti i giochi" || log "titolo di sezione non apre altre pagine (giusto)"
adb shell input swipe 500 1700 500 700 500; sleep 2; shot home-file2; texts
dump; grep -q 'PREVISTO' /tmp/ui.xml && log "home: sezione PREVISTO ok" || log "nota: PREVISTO non in questa schermata"
adb shell input swipe 500 700 500 1900 300; sleep 1; adb shell input swipe 500 700 500 1900 300; sleep 2
tap "=7TH DAY" && sleep 3; shot pagina-7th-day; texts
dump; grep -q 'PIATTAFORME' /tmp/ui.xml && grep -q 'PREZZO' /tmp/ui.xml && grep -q 'GRATIS' /tmp/ui.xml && log "pagina: riquadri ok" || log "ERRORE: riquadri della pagina"
adb shell input swipe 500 1700 500 700 500; sleep 2; shot pagina-7th-day-2; texts
grep -qi 'Scarica gratis' /tmp/ui.xml || { dump; grep -qi 'Scarica gratis' /tmp/ui.xml; } && log "pagina: tasto Scarica gratis ok" || log "ERRORE: tasto Scarica gratis non trovato"
adb shell input keyevent 4; sleep 2; shot ritorno-home
dump; grep -q 'DISPONIBILE' /tmp/ui.xml && ! grep -q 'PIATTAFORME' /tmp/ui.xml && log "indietro: di nuovo sulla home ok" || log "ERRORE: indietro non torna alla home"
tap "LA MIA LIBRERIA" && sleep 2; shot libreria-vuota; texts
dump; grep -q 'La libreria è ancora vuota.' /tmp/ui.xml && log "libreria vuota: messaggio ok" || log "ERRORE: libreria vuota senza messaggio"
tap "IMPOSTAZIONI" && sleep 2; shot impostazioni; texts
# libreria con due giochi (solo build di prova: 7TH DAY aggiornato, Minuus con un aggiornamento)
adb shell am force-stop $PKG; sleep 1
adb shell am start -W -n $ACT --es genesys_test_installed "7th-day,minuus:1"; sleep 6
tap "LA MIA LIBRERIA" && sleep 3; shot libreria; texts
dump; grep -q 'GENESYS · 2' /tmp/ui.xml && log "libreria: 2 giochi ok" || log "ERRORE: libreria senza i 2 giochi"
grep -q 'text="AGGIORNA"' /tmp/ui.xml && log "libreria: AGGIORNA su Minuus ok" || log "ERRORE: libreria senza AGGIORNA"
O=$(pos "7TH DAY" "Minuus"); [ "$O" = "7TH DAY > Minuus" ] && log "ordine A–Z ok ($O)" || log "ERRORE: ordine A–Z ($O)"
tap "Cerca un gioco" && sleep 1; adb shell input text "min"; sleep 2; shot libreria-cerca
dump; grep -q 'text="Minuus"' /tmp/ui.xml && ! grep -q 'text="7TH DAY"' /tmp/ui.xml && log "ricerca nella libreria ok" || log "ERRORE: ricerca nella libreria"
for k in 1 2 3; do adb shell input keyevent 67; done; adb shell input keyevent 4; sleep 2
tap "Titolo: A–Z" && sleep 1; shot ordine-menu; tap "=Titolo: Z–A"; sleep 2; shot libreria-za
O=$(pos "7TH DAY" "Minuus"); [ "$O" = "Minuus > 7TH DAY" ] && log "ordine Z–A ok ($O)" || log "ERRORE: ordine Z–A ($O)"
tap "Titolo: Z–A" && sleep 1; tap "=Ultimi aggiunti"; sleep 2; shot libreria-recenti
O=$(pos "7TH DAY" "Minuus"); [ "$O" = "Minuus > 7TH DAY" ] && log "ordine ultimi aggiunti ok ($O)" || log "ERRORE: ordine ultimi aggiunti ($O)"
tap "=Minuus" && sleep 3; shot pagina-minuus; adb shell input swipe 500 1700 500 700 500; sleep 2; shot pagina-minuus-2; texts
adb shell input keyevent 4; sleep 2; dump; grep -q 'GENESYS · 2' /tmp/ui.xml && log "indietro: di nuovo sulla libreria ok" || log "ERRORE: indietro non torna alla libreria"
# novità 0.2.8 una volta (da 0.2.7)
adb shell am force-stop $PKG; sleep 1
adb shell am start -W -n $ACT --es genesys_test_seen 0.2.7 --es genesys_test_language it; sleep 5; shot novita-028; texts
dump; anr; grep -q "Novità di GENESYS 0.2.8" /tmp/ui.xml && log "novità 0.2.8 mostrate: ok" || log "ERRORE: novità 0.2.8 non mostrate"
grep -q "mini locandine con riflesso" /tmp/ui.xml && log "novità 0.2.8: testo ok" || log "ERRORE: testo novità 0.2.8"
grep -q "direttamente dai giochi" /tmp/ui.xml && log "ERRORE: da 0.2.7 mostra anche 0.2.7" || log "da 0.2.7: solo 0.2.8 (giusto)"
tap "Ho capito"; sleep 2
adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT; sleep 5
dump; anr; grep -q "Novità di GENESYS" /tmp/ui.xml && log "ERRORE: novità mostrate due volte" || log "riaperta: novità non ripetute (giusto)"
for L in ar de ru ja; do
  adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT --es genesys_test_language $L --es genesys_test_installed "7th-day,minuus:1" >/dev/null; sleep 6; shot home-$L; texts
  adb shell input swipe 500 1700 500 900 500; sleep 2; shot home-$L-2
  python3 - <<'PY' > /tmp/libxy; xy=$(cat /tmp/libxy); [ -n "$xy" ] && adb shell input tap $xy; sleep 2; shot libreria-$L; texts
import re,xml.etree.ElementTree as ET
try:
    ns=[n for n in ET.parse('/tmp/ui.xml').iter('node') if n.get('text')]
    # il secondo pulsante del menu in basso = libreria (in ogni lingua)
    tabs=sorted([n for n in ns if int(re.findall(r'\d+',n.get('bounds'))[1])>1900], key=lambda n:int(re.findall(r'\d+',n.get('bounds'))[0]))
    if len(tabs)>=3:
        a,b,c,d=map(int,re.findall(r'\d+',tabs[1].get('bounds'))); print((a+c)//2,(b+d)//2)
except Exception: pass
PY
done
adb logcat -d -t 600 | grep -iE "genesys|AndroidRuntime|FATAL" | tail -80 > $S/logcat.txt
grep -E "FATAL|AndroidRuntime" $S/logcat.txt | head -8
cd /tmp && zip -qr emu-shots${VAR:+-$VAR}.zip shots && ls -l emu-shots${VAR:+-$VAR}.zip
bash $GITHUB_WORKSPACE/ci/upload.sh /tmp/emu-shots${VAR:+-$VAR}.zip
