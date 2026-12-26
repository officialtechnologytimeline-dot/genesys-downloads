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

# grep senza maiuscole/minuscole: nella pagina del Profilo i titoli sono in maiuscolo solo per lo stile
hasi(){ dump >/dev/null; anr; grep -qi "$1" /tmp/ui.xml; }
checki(){ if hasi "$2"; then ok "$1"; else ko "$1 (manca: $2)"; fi; }
scrollup(){ adb shell input swipe 500 1600 500 700 400; sleep 2; }
# t54: alla seconda apertura del Profilo la pagina si vede (foto) ma uiautomator non ne legge subito i testi: piccoli scorrimenti e nuovi tentativi
webready(){ local i; for i in 1 2 3 4 5 6; do hasi "$1" && return 0; adb shell input swipe 540 1500 540 1380 250; sleep 1; adb shell input swipe 540 1380 540 1500 250; sleep 2; done; return 1; }
# torna alla home: indietro finché compare il menu in basso, poi Esplora
# t55: dalle impostazioni il menu in basso non si trovava (testi dietro la barra trasparente); «indietro» porta sempre a Esplora
gohome(){ local i; for i in 1 2 3 4; do sleep 2; dump >/dev/null; grep -q 'content-desc="[^"]* 1 · ' /tmp/ui.xml && return 0; adb shell input keyevent 4; done; return 0; }

adb install -r -g /tmp/test/genesys-debug.apk || exit 1
adb shell settings put global anr_show_background 0; adb shell settings put global hide_error_dialogs 1
net
adb logcat -c; (adb logcat -v time "*:W" > /tmp/logcat-all.txt 2>/dev/null &)
# 0.3.3 (27 dic): livello dell'account in alto nella home (esagono col numero, apre il Profilo; livello calcolato dalla pagina
# del Profilo aperta senza mostrarla, nessuna richiesta al server). Il resto come la 0.3.2. Il pass di prova non viene mai scritto nel log.
adb shell am start -W -n $ACT; sleep 6; shot lingua; tap "Italiano"; sleep 1; tap "Continua"; sleep 3; shot accesso
vault(){ local id; id=$(gh api --paginate "repos/$REPO/releases/420089377/assets?per_page=100" --jq ".[] | select(.name==\"$1\") | .id" | head -1); [ -n "$id" ] && gh api "repos/$REPO/releases/assets/$id" -H "Accept: application/octet-stream" | tr -d '\n\r '; }
# pass FINTO (firma falsa): l'app controlla solo forma e scadenza; il server lo rifiuta (401), quindi «Attiva» deve mostrare
# l'errore. Il pass vero della cassaforte (21 dic) è scaduto e si rinnova solo dal Mac.
PASS=$(python3 -c "
import base64,json,time
b=lambda x: base64.urlsafe_b64encode(x).decode().rstrip('=')
n=int(time.time()); print('GA1.'+b(json.dumps({'v':1,'p':'google','s':'c'*32,'n':'Prova','iat':n,'exp':n+60*86400,'k':{'g':'2026-10-15.1'}}).encode())+'.'+'A'*43)")
log "pass finto: ${#PASS} caratteri"
adb shell am start -W -n $ACT --es genesys_test_pass "$PASS" --es genesys_test_consent "'{\"v\":\"2026-10-15.2\",\"c\":\"IT\",\"s\":true}'" --es genesys_test_installed "7th-day,minuus"
unset PASS
sleep 14
for k in 1 2 3; do has "Nessuna connessione" || break; log "home senza rete: riprovo ($k)"; net; adb shell am force-stop $PKG; sleep 2
  adb shell am start -W -n $ACT --es genesys_test_installed "7th-day,minuus" >/dev/null; sleep 14; done
shot home; texts
dump; grep -q "Novità di GENESYS" /tmp/ui.xml && ko "novità mostrate alla prima installazione" || ok "prima installazione: nessuna finestra novità"
# 0.3.3: chip del livello in alto nella home
sleep 4; dump >/dev/null
check "home: chip del livello in alto" 'content-desc="Livello 1 · Profilo"'
python3 - <<'PY'
import re,xml.etree.ElementTree as ET
ns=[n for n in ET.parse('/tmp/ui.xml').iter('node') if (n.get('content-desc') or '').startswith('Livello ')]
for n in ns[:1]:
    a,b,c,d=map(int,re.findall(r'\d+',n.get('bounds'))); print('[emu] chip: %dx%d px a (%d,%d), toccabile=%s' % (c-a,d-b,a,b,n.get('clickable')))
PY
tap "Livello 1 · Profilo"; sleep 6; shot profilo-dalla-home; texts
checki "chip: apre il Profilo" 'Attiva su tutti i dispositivi'
check "Profilo dalla home: indietro verso Esplora" 'ESPLORA'
adb shell input keyevent 4; sleep 3; shot home-dopo-profilo
check "indietro: di nuovo la home col chip" 'content-desc="Livello'
# impostazioni: scheda Profilo prima della Corona, testo onesto sui dati
tab 2; sleep 3; shot impostazioni; texts
check "impostazioni: scheda Profilo" 'text="Profilo"'
check "impostazioni: livello e medaglie" 'text="Livello 1 · Medaglie [0-9]*/50"'
check "impostazioni: tasto Vedi tutte" 'text="Vedi tutte"'
nocheck "testo vecchio sui dati tolto" 'GENESYS non salva dati sui suoi server'
# pagina del Profilo (stessa pagina di sito, PC e CINEMA)
tap "=Vedi tutte"; sleep 6; webready 'Attiva su tutti i dispositivi'; shot profilo; texts
checki "Profilo: livello" 'LIVELLO'
checki "Profilo: medaglia Benvenuto sbloccata (apertura di oggi contata)" 'Benvenuto'
checki "Profilo: tasto Attiva su tutti i dispositivi" 'Attiva su tutti i dispositivi'
checki "Profilo: XP solo per divertimento" 'solo per divertimento'
checki "Profilo: tasto indietro" 'Impostazioni'
scrollup; shot profilo-2; scrollup; scrollup; shot profilo-3; texts
checki "Profilo: categoria CINEMA" 'Prima visione'
checki "Profilo: badge Corona (Solo Corona)" 'Solo Corona'
adb shell input swipe 500 600 500 2000 300; adb shell input swipe 500 600 500 2000 300; sleep 2
tap "Attiva su tutti i dispositivi"; sleep 8; shot profilo-attiva; texts
if hasi 'Aggiornamento non riuscito'; then ok "Attiva con pass finto: il server rifiuta e il Profilo lo dice (nessun dato inventato)"
elif hasi 'Cancella i progressi dal server'; then ko "Attiva: accettato con un pass finto"
else ko "Attiva: nessuna risposta visibile"; fi
checki "dopo l'errore: di nuovo il tasto Attiva" 'Attiva su tutti i dispositivi'
adb shell input keyevent 4; sleep 3; shot impostazioni-dopo; texts
check "indietro: di nuovo le impostazioni" 'text="Vedi tutte"'
check "impostazioni: medaglie aggiornate dal Profilo" 'Medaglie [1-9]'
check "conferma dell'account: tasto per toglierla (0.3.1)" 'text="Togli la conferma dal server"'
# lingue: arabo da destra a sinistra, giapponese, tedesco
for L in ar ja de; do
  adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT --es genesys_test_language $L >/dev/null; sleep 6
  if [ "$L" = ar ]; then tab 2 rtl; else tab 2; fi; sleep 3; shot impostazioni-$L; texts
  P=$(python3 -c "import json;d=json.load(open('/tmp/p/genesys-android/app/src/main/assets/i18n.json'))['dict']['$L'];print(d['p.seeAll'])" 2>/dev/null)
  [ -n "$P" ] && tap "=$P" && sleep 6; shot profilo-$L; texts
  if [ "$L" = ar ]; then gohome rtl; else gohome; fi; shot home-$L
  LV=$(python3 -c "import json;d=json.load(open('/tmp/p/genesys-android/app/src/main/assets/i18n.json'))['dict']['$L'];print(d['p.level']+' ')" 2>/dev/null)
  check "home $L: chip con la parola Livello nella lingua" "content-desc=\"$LV"
done
# novità 0.3.3 una volta (da 0.3.2)
adb shell am force-stop $PKG; sleep 1
adb shell am start -W -n $ACT --es genesys_test_seen 0.3.2 --es genesys_test_language it; sleep 5; shot novita-033; texts
check "novità 0.3.3 mostrate" 'Novità di GENESYS 0.3.3'
check "novità 0.3.3: livello in alto nella home" 'il livello del tuo account in alto nella schermata principale'
nocheck "da 0.3.2: niente 0.3.2" 'Profilo con XP e livelli da 1 a 50'
tap "Ho capito"; sleep 2
adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT; sleep 5
nocheck "riaperta: novità non ripetute" 'Novità di GENESYS'
adb logcat -d -t 800 | grep -iE "genesys|AndroidRuntime|FATAL|chromium" | tail -80 > $S/logcat.txt
if grep -qE "FATAL EXCEPTION|E AndroidRuntime" $S/logcat.txt; then grep -E "FATAL EXCEPTION|E AndroidRuntime" $S/logcat.txt | head -12; ko "errori nel registro di sistema"; else ok "nessun crash nel registro"; fi
grep -iE "Uncaught|Content Security Policy" $S/logcat.txt | head -5 && ko "errori nella pagina del Profilo" || ok "pagina del Profilo senza errori"
log "RISULTATO: $OK OK, $KO ERRORI"
cd /tmp && zip -qr emu-shots${VAR:+-$VAR}.zip shots && ls -l emu-shots${VAR:+-$VAR}.zip
bash $GITHUB_WORKSPACE/ci/upload.sh /tmp/emu-shots${VAR:+-$VAR}.zip
