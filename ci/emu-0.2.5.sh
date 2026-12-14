#!/usr/bin/env bash
# Automatic test of GENESYS for Android on an emulator: screenshots of every step go to the private draft.
set -uo pipefail
PKG=com.technologytimeline.genesys.debug
ACT=$PKG/com.technologytimeline.genesys.MainActivity
S=/tmp/shots; mkdir -p $S; N=0
log(){ echo "[emu] $*"; }
shot(){ N=$((N+1)); local f=$(printf "%s/%02d-%s.png" $S $N "$1"); adb exec-out screencap -p > "$f"; log "foto $f"; }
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
match=(lambda v: v==want) if exact else (lambda v: want in v)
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
# 0.2.5 (14 dic): etichetta DEMO accanto allo stato (PRIMAL Dominion, SPECTRE), novità 0.2.5, MARS 2049 in tedesco intero
adb shell am start -W -n $ACT; sleep 6; tap "Italiano"; sleep 1; tap "Continua"; sleep 3
VID=$(echo 420089377)
AID=$(gh api --paginate "repos/$REPO/releases/$VID/assets?per_page=100" --jq '.[] | select(.name=="ci-pass.txt") | .id' | head -1)
PASS=$(gh api "repos/$REPO/releases/assets/$AID" -H "Accept: application/octet-stream" | tr -d '\n\r ')
log "pass di prova: ${#PASS} caratteri"
adb shell am start -W -n $ACT --es genesys_test_pass "$PASS" --es genesys_test_consent "'{\"v\":\"2026-10-15.2\",\"c\":\"IT\",\"s\":true}'"
sleep 12; shot esplora; texts
dump; anr; grep -q "Novità di GENESYS" /tmp/ui.xml && log "ERRORE: novità mostrate alla prima installazione" || log "prima installazione: nessuna finestra novità (giusto)"
# lista: DEMO accanto allo stato di PRIMAL Dominion
found=0; for k in 1 2 3 4 5 6 7 8; do dump; if grep -q 'text="DEMO"' /tmp/ui.xml; then found=1; break; fi; adb shell input swipe 500 1600 500 800 400; sleep 2; done
[ $found = 1 ] && { log "lista: DEMO visibile ($(grep -o 'text="DEMO"' /tmp/ui.xml | wc -l) sullo schermo)"; shot lista-demo; } || log "ERRORE: DEMO non trovato nella lista"
python3 - <<'PY'
import xml.etree.ElementTree as ET,re
n=list(ET.parse('/tmp/ui.xml').iter('node'))
for x in n:
    if x.get('text')=='DEMO': print('[emu] DEMO a', x.get('bounds'))
PY
opengame(){ adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT >/dev/null; sleep 5
  for k in 1 2 3 4 5 6 7 8; do tap "=$1" && return 0; adb shell input swipe 500 1500 500 800 400; sleep 1; done; return 1; }
for g in "Primal Dominion" "SPECTRE"; do
  if opengame "$g"; then sleep 3; dump; shot "pagina-$(echo $g | tr ' A-Z' '-a-z')"; texts
    grep -q 'text="DEMO"' /tmp/ui.xml && log "$g: DEMO nella pagina ok" || log "ERRORE: $g senza DEMO nella pagina"
  else log "ERRORE: $g non trovato nella lista"; fi
done
if opengame "Minuus"; then sleep 3; dump; grep -q 'text="DEMO"' /tmp/ui.xml && log "ERRORE: Minuus con DEMO" || log "Minuus: senza DEMO (giusto)"; fi
# tedesco: etichetta DEMO e descrizione intera di MARS 2049
adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT --es genesys_test_language de >/dev/null; sleep 5
for k in 1 2 3 4 5 6 7 8 9 10; do tap "=MARS 2049" && break; adb shell input swipe 500 1500 500 700 400; sleep 1; done
sleep 3; dump; shot mars-de; texts
grep -q "führen die beiden wieder zusammen" /tmp/ui.xml && log "MARS 2049 tedesco: descrizione intera ok" || log "ERRORE: descrizione tedesca di MARS 2049"
# giapponese: 体験版
adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT --es genesys_test_language ja >/dev/null; sleep 5
for k in 1 2 3 4 5 6 7 8; do dump; grep -q 'text="体験版"' /tmp/ui.xml && break; adb shell input swipe 500 1600 500 800 400; sleep 2; done
grep -q 'text="体験版"' /tmp/ui.xml && { log "giapponese: 体験版 ok"; shot lista-ja; } || log "ERRORE: 体験版 non trovato"
# novità 0.2.5 una volta (da 0.2.4), poi niente
adb shell am force-stop $PKG; sleep 1
adb shell am start -W -n $ACT --es genesys_test_seen 0.2.4 --es genesys_test_language it; sleep 5; shot novita-025; texts
dump; anr; grep -q "Novità di GENESYS 0.2.5" /tmp/ui.xml && log "novità 0.2.5 mostrate: ok" || log "ERRORE: novità 0.2.5 non mostrate"
grep -q "MARS 2049" /tmp/ui.xml && grep -q "Final K" /tmp/ui.xml && log "novità 0.2.5: 3 voci ok" || log "ERRORE: testo novità 0.2.5"
grep -q "Groundstrike Zero" /tmp/ui.xml && log "ERRORE: da 0.2.4 mostra anche 0.2.4" || log "da 0.2.4: solo 0.2.5 (giusto)"
tap "Ho capito"; sleep 2
adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT; sleep 5
dump; anr; grep -q "Novità di GENESYS" /tmp/ui.xml && log "ERRORE: novità mostrate due volte" || log "riaperta: novità non ripetute (giusto)"
adb shell am force-stop $PKG; sleep 1
adb shell am start -W -n $ACT --es genesys_test_seen 0.2.4 --es genesys_test_language ar; sleep 5; shot novita-arabo; texts
tap "حسنًا" || true; sleep 2
for k in 1 2 3 4 5 6 7 8; do dump; grep -q 'text="نسخة تجريبية"' /tmp/ui.xml && break; adb shell input swipe 500 1600 500 800 400; sleep 2; done
grep -q 'text="نسخة تجريبية"' /tmp/ui.xml && { log "arabo: etichetta ok"; shot lista-arabo; } || log "ERRORE: etichetta araba non trovata"
adb logcat -d -t 400 | grep -iE "genesys|AndroidRuntime|FATAL" | tail -60 > $S/logcat.txt
grep -E "FATAL|AndroidRuntime" $S/logcat.txt | head -5
cd /tmp && zip -qr emu-shots.zip shots && ls -l emu-shots.zip
source ci/lib.sh 2>/dev/null || true
bash $GITHUB_WORKSPACE/ci/upload.sh /tmp/emu-shots.zip
