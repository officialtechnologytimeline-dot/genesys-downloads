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
import re,xml.etree.ElementTree as ET
t=' | '.join(n.get('text') for n in ET.parse('/tmp/ui.xml').iter('node') if n.get('text'))
print(re.sub(r'GNSY[- ]?[A-Z0-9 -]*', 'GNSY-(codice nascosto)', t)[:1500])"; }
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
OK=0; KO=0
ok(){ OK=$((OK+1)); log "OK  $*"; }
ko(){ KO=$((KO+1)); log "ERRORE: $*"; }
has(){ dump >/dev/null; anr; grep -q "$1" /tmp/ui.xml; }
check(){ if has "$2"; then ok "$1"; else ko "$1 (manca: $2)"; fi; }
nocheck(){ if has "$2"; then ko "$1 (c'è ancora: $2)"; else ok "$1"; fi; }
# tap the n-th node of a class or attribute (EditText, checkable switch)
tapnode(){ dump >/dev/null; anr; local xy; xy=$(python3 - "$1" <<'PY'
import sys,re,xml.etree.ElementTree as ET
k=sys.argv[1]
for n in ET.parse('/tmp/ui.xml').iter('node'):
    if (k=='edit' and n.get('class')=='android.widget.EditText') or (k=='switch' and n.get('checkable')=='true'):
        a,b,c,d=map(int,re.findall(r'\d+',n.get('bounds'))); print((a+c)//2,(b+d)//2); break
PY
); [ -n "$xy" ] || { log "non trovato: $1"; return 1; }; adb shell input tap $xy; }
switchstate(){ dump >/dev/null; anr; python3 -c "
import xml.etree.ElementTree as ET
print(next((n.get('checked') for n in ET.parse('/tmp/ui.xml').iter('node') if n.get('checkable')=='true'),'none'))"; }
hidekb(){ adb shell dumpsys input_method | grep -q "mInputShown=true" && { adb shell input keyevent 4; sleep 1; }; return 0; }
typecode(){ local part; for part in ${1//-/ }; do adb shell input text "$part"; sleep 0.8; done; }
fieldlen(){ dump >/dev/null; anr; python3 -c "
import xml.etree.ElementTree as ET
print(next((len((n.get('text') or '').replace('-','').replace(' ','')) for n in ET.parse('/tmp/ui.xml').iter('node') if n.get('class')=='android.widget.EditText'),-1))"; }
entercode(){ local k; for k in 1 2 3; do clearfield; typecode "$1"; hidekb; [ "$(fieldlen)" = "$2" ] && { log "codice scritto per intero ($2 caratteri)"; return 0; }; log "codice scritto male ($(fieldlen) caratteri): riprovo"; done; return 1; }
clearfield(){ tapnode edit; sleep 1; adb shell input keyevent KEYCODE_MOVE_END; adb shell input keyevent $(printf "67 %.0s" $(seq 1 32)); }
# bottom menu: the three labels on the lowest row of text (t45: after scrolling, "Privacy" was taken for a tab and opened Chrome)
tab(){ dump >/dev/null; anr; local xy; xy=$(python3 - "$1" "${2:-}" <<'PY'
import sys,re,xml.etree.ElementTree as ET
ns=[]
for n in ET.parse('/tmp/ui.xml').iter('node'):
    if n.get('text'):
        a,b,c,d=map(int,re.findall(r'\d+',n.get('bounds'))); ns.append(((b+d)//2,(a+c)//2,n))
IT=['ESPLORA','LA MIA LIBRERIA','IMPOSTAZIONI']
row=sorted([(x,y) for y,x,n in ns if n.get('text') in IT and y>1700])
if len(row)!=3:
    low=max(y for y,_,_ in ns) if ns else 0
    row=sorted([(x,y) for y,x,_ in ns if abs(y-low)<40])
if sys.argv[2]=='rtl': row=row[::-1]
i=int(sys.argv[1])
if len(row)==3: print(row[i][0],row[i][1])
PY
); [ -n "$xy" ] && adb shell input tap $xy || log "menu in basso non trovato"; }

adb install -r -g /tmp/test/genesys-debug.apk || exit 1
# t44: slow emulator, "isn't responding" windows over everything (also of the system launcher): do not show them
adb shell settings put global anr_show_background 0; adb shell settings put global hide_error_dialogs 1
net
adb logcat -c; (adb logcat -v time "*:W" > /tmp/logcat-all.txt 2>/dev/null &)
# 0.2.9 (20 dic): Corona GENESYS — codice monouso nelle impostazioni, festa, numero, tema oro, segni sulle locandine,
# Closed Beta inclusa, giochi riservati alla Corona, rinuncia. Il codice di prova e il pass non vengono mai scritti nel log.
adb shell am start -W -n $ACT; sleep 6; shot lingua; tap "Italiano"; sleep 1; tap "Continua"; sleep 3; shot accesso
vault(){ local id; id=$(gh api --paginate "repos/$REPO/releases/420089377/assets?per_page=100" --jq ".[] | select(.name==\"$1\") | .id" | head -1); [ -n "$id" ] && gh api "repos/$REPO/releases/assets/$id" -H "Accept: application/octet-stream" | tr -d '\n\r '; }
PASS=$(vault ci-pass.txt); CODE=$(vault ci-crown.txt)
log "pass di prova: ${#PASS} caratteri · codice di prova: ${#CODE} caratteri"
FLAGS="minuus:crown,7th-day:alpha"
adb shell am start -W -n $ACT --es genesys_test_pass "$PASS" --es genesys_test_consent "'{\"v\":\"2026-10-15.2\",\"c\":\"IT\",\"s\":true}'" --es genesys_test_flags "$FLAGS" --es genesys_test_installed "7th-day,minuus"
unset PASS
sleep 14
for k in 1 2 3; do has "Nessuna connessione" || break; log "home senza rete: riprovo ($k)"; net; adb shell am force-stop $PKG; sleep 2
  adb shell am start -W -n $ACT --es genesys_test_flags "$FLAGS" --es genesys_test_installed "7th-day,minuus" >/dev/null; sleep 14; done
shot home; texts
check "home: segno Corona sulle locandine (Closed Beta / Solo Corona)" 'content-desc="Solo Corona"'
nocheck "home senza numero di corona (non ancora riscattata)" 'text="#[0-9]'
dump; grep -q "Novità di GENESYS" /tmp/ui.xml && ko "novità mostrate alla prima installazione" || ok "prima installazione: nessuna finestra novità"
tab 1; sleep 3; shot libreria; texts
M=$(grep -o 'content-desc="Solo Corona"' /tmp/ui.xml | wc -l); [ "$M" -ge 2 ] && ok "libreria: segno su 7TH DAY e Minuus ($M)" || ko "libreria: segni Corona $M (attesi 2)"
tap "=Minuus" && sleep 3; shot minuus-bloccato; texts
check "Minuus (solo Corona): riquadro SOLO CORONA" 'text="SOLO CORONA"'
check "Minuus: spiegazione" 'Riservato a chi ha la Corona GENESYS'
nocheck "Minuus: niente tasto Gioca senza corona" 'text="GIOCA"'
adb shell input swipe 500 1700 500 700 500; sleep 2; shot minuus-bloccato-2
tap "Hai un codice Corona?" && sleep 3; shot impostazioni-corona; texts
check "il tasto porta alle impostazioni con la Corona" 'text="Hai un codice Corona?"'
check "impostazioni: tasto RISCATTA" 'text="RISCATTA"'
check "impostazioni: nota privacy della Corona" 'Il server GENESYS conserva solo il numero della corona'
# 0.3.0: niente domanda automatica al server; senza corona c'è il tasto «Aggiorna stato» (corona presa su un altro dispositivo)
adb shell input swipe 500 1500 500 1100 400; sleep 2; shot impostazioni-aggiorna; texts
check "senza corona: tasto Aggiorna stato" 'text="Aggiorna stato"'
tap "=Aggiorna stato"; sleep 5; texts
check "Aggiorna stato senza corona: resta il campo del codice" 'text="RISCATTA"'
nocheck "Aggiorna stato senza corona: nessuna corona inventata" 'text="LA TUA CORONA"'
adb shell input swipe 500 1100 500 1500 400; sleep 2
# codice corto: errore senza chiedere al server
tapnode edit; sleep 1; adb shell input text "GNSY-AB12"; hidekb; tap "=Riscatta"; sleep 2; shot codice-corto
check "codice corto: messaggio" 'Codice non valido: controlla di averlo scritto bene.'
# codice sbagliato di 16 caratteri: risponde il server
entercode "GNSY-AAAA-BBBB-CCCC-DDDD" 20; tap "=Riscatta"; sleep 5; shot codice-sbagliato
check "codice sbagliato: il server risponde non valido" 'Codice non valido: controlla di averlo scritto bene.'
# codice di prova vero
entercode "$CODE" 20 || ko "codice di prova non scritto per intero"; unset CODE; tap "=Riscatta"; sleep 6; shot festa; texts
check "festa: numero della corona" 'text="Corona #[0-9]'
check "festa: benvenuto" 'La corona è tua, per sempre.'
sleep 2; shot festa-2
tap "=Continua"; sleep 2; shot corona-mia; texts
check "carta: la tua corona" 'text="LA TUA CORONA"'
check "carta: numero" 'text="Corona #[0-9]'
check "carta: data" 'text="dal '
check "carta: vantaggi" 'Closed Beta e demo in anteprima, senza codice invito'
nocheck "carta: niente campo del codice" 'text="RISCATTA"'
[ "$(switchstate)" = "true" ] && ok "tema oro acceso" || ko "tema oro non acceso"
adb shell input swipe 500 1600 500 900 400; sleep 2; shot corona-mia-2
check "carta: rinuncia" 'text="Rinuncia alla corona"'
tab 0; sleep 3; shot home-oro; texts
check "home: numero della corona in alto" 'text="#[0-9]'
tab 1; sleep 2; tap "=7TH DAY" && sleep 3; adb shell input swipe 500 1700 500 700 500; sleep 2; shot 7th-day-closed-beta; texts
check "7TH DAY (Closed Beta): inclusa con la corona" 'Con la tua corona la Closed Beta è inclusa.'
check "7TH DAY: tasto GIOCA" 'text="GIOCA"'
adb shell input keyevent 4; sleep 2; tap "=Minuus" && sleep 3; adb shell input swipe 500 1700 500 700 500; sleep 2; shot minuus-sbloccato; texts
nocheck "Minuus: riquadro bloccato tolto" 'text="SOLO CORONA"'
check "Minuus: tasto GIOCA con la corona" 'text="GIOCA"'
adb shell input keyevent 4; sleep 2
tab 2; sleep 3; tapnode switch; sleep 2; shot oro-spento
[ "$(switchstate)" = "false" ] && ok "tema oro spento" || ko "tema oro non si spegne"
tab 0; sleep 2; shot home-senza-oro; tab 2; sleep 2; tapnode switch; sleep 1
[ "$(switchstate)" = "true" ] && ok "tema oro riacceso" || ko "tema oro non si riaccende"
# riaperta senza pass di prova: la corona resta (è nel pass nuovo)
adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT --es genesys_test_flags "$FLAGS"; sleep 6; tab 2; sleep 3; shot riaperta
check "riaperta: corona ancora sull'account" 'text="LA TUA CORONA"'
for L in ar de ja; do
  adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT --es genesys_test_language $L --es genesys_test_flags "$FLAGS" >/dev/null; sleep 6
  shot home-$L; if [ "$L" = ar ]; then tab 2 rtl; else tab 2; fi; sleep 3; shot corona-$L; texts
done
adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT --es genesys_test_language it; sleep 6; tab 2; sleep 3
adb shell input swipe 500 1600 500 900 400; sleep 2
tap "=Rinuncia alla corona" && sleep 2; shot rinuncia-domanda; texts
check "rinuncia: domanda con il numero" 'Rinunciare per sempre alla Corona #'
tap "=Rinuncia alla corona"; sleep 6; shot rinuncia-fatta; texts
check "dopo la rinuncia: di nuovo il campo del codice" 'text="RISCATTA"'
check "dopo la rinuncia: messaggio" 'Hai rinunciato alla corona.'
tab 0; sleep 3; shot home-dopo-rinuncia
nocheck "home: numero tolto dopo la rinuncia" 'text="#[0-9]'
# 0.3.1: età e condizioni una volta per account — il consenso dato qui viene scritto sul server una volta, poi si può togliere
tab 2; sleep 3; shot impostazioni-conferma; texts
check "conferma dell'account: riga nelle impostazioni" 'text="Età e condizioni confermate con il tuo account."'
check "conferma dell'account: tasto per toglierla" 'text="Togli la conferma dal server"'
tap "=Togli la conferma dal server"; sleep 6; shot conferma-tolta; texts
check "conferma tolta: messaggio" 'Conferma tolta dal server'
nocheck "conferma tolta: tasto sparito" 'text="Togli la conferma dal server"'
check "conferma tolta: account ancora dentro (consenso dato qui)" 'text="Esci dall’account"'
tab 0; sleep 2
# novità 0.3.1 e 0.3.0 una volta (da 0.2.9)
adb shell am force-stop $PKG; sleep 1
adb shell am start -W -n $ACT --es genesys_test_seen 0.2.9 --es genesys_test_language it; sleep 5; shot novita-031; texts
check "novità 0.3.1 mostrate" 'Novità di GENESYS 0.3.1'
check "novità 0.3.1: una volta per account" 'età e condizioni si confermano una volta sola per account'
check "novità 0.3.1: tasto per togliere la conferma" 'Togli la conferma dal server'
check "novità 0.3.0 insieme" 'Novità di GENESYS 0.3.0'
nocheck "da 0.2.9: niente 0.2.9" 'Corona GENESYS: inserisci il tuo codice monouso'
tap "Ho capito"; sleep 2
adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT; sleep 5
nocheck "riaperta: novità non ripetute" 'Novità di GENESYS'
adb logcat -d -t 800 | grep -iE "genesys|AndroidRuntime|FATAL" | tail -80 > $S/logcat.txt
if grep -qE "FATAL EXCEPTION|E AndroidRuntime" $S/logcat.txt; then grep -E "FATAL EXCEPTION|E AndroidRuntime" $S/logcat.txt | head -12; ko "errori nel registro di sistema"; else ok "nessun crash nel registro"; fi
log "RISULTATO: $OK OK, $KO ERRORI"
cd /tmp && zip -qr emu-shots${VAR:+-$VAR}.zip shots && ls -l emu-shots${VAR:+-$VAR}.zip
bash $GITHUB_WORKSPACE/ci/upload.sh /tmp/emu-shots${VAR:+-$VAR}.zip
