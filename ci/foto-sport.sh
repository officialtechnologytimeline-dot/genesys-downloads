#!/usr/bin/env bash
# Automatic test of GENESYS for Android on an emulator: screenshots of every step go to the private draft.
set -uo pipefail
PKG=com.technologytimeline.genesys.debug
ACT=$PKG/com.technologytimeline.genesys.MainActivity
S=/tmp/shots; mkdir -p $S; N=0
log(){ echo "[emu] $*"; }
net(){ adb shell svc wifi enable; adb shell svc data enable; sleep 3; }   # prima mancava: «net: command not found», senza danni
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
# t58 (28 dic): app 0.3.3 pubblicata, catalogo nuovo di 50 giochi (19 sport previsti) e locandine leggere WebP. Nessun codice, pass finto.
adb shell am start -W -n $ACT; sleep 6; tap "Italiano"; sleep 1; tap "Continua"; sleep 3
PASS=$(python3 -c "
import base64,json,time
b=lambda x: base64.urlsafe_b64encode(x).decode().rstrip('=')
n=int(time.time()); print('GA1.'+b(json.dumps({'v':1,'p':'google','s':'c'*32,'n':'Prova','iat':n,'exp':n+60*86400,'k':{'g':'2026-10-15.1'}}).encode())+'.'+'A'*43)")
CONS="'{\"v\":\"2026-10-15.2\",\"c\":\"IT\",\"s\":true}'"
adb shell am start -W -n $ACT --es genesys_test_pass "$PASS" --es genesys_test_consent "$CONS" --es genesys_test_installed "7th-day,minuus"; unset PASS; sleep 14
for k in 1 2 3; do has "Nessuna connessione" || break; log "home senza rete: riprovo ($k)"; net; adb shell am force-stop $PKG; sleep 2; adb shell am start -W -n $ACT --es genesys_test_installed "7th-day,minuus" >/dev/null; sleep 14; done
shot home; texts
# tutto l'elenco: si scorre fino in fondo segnando i titoli visti
: > /tmp/visti.txt
seen(){ dump >/dev/null; anr; python3 - >> /tmp/visti.txt <<'PY'
import xml.etree.ElementTree as ET
for n in ET.parse('/tmp/ui.xml').iter('node'):
    for k in ('text','content-desc'):
        t=(n.get(k) or '').strip()
        if t: print(t)
PY
}
NEW="Full Count|Endzone|VolleySpike|Ace Rivals|Table Smash|Frost Strike|HOOOP!|Golf Royal|Powerplay|Winter Flamma|Blue Rush|Final Pool|Strike X|Perfect 180|Beyond Limits|Skate Riot|Peak Riders|Ring Titans|Royal Speed"
# la home ha tre righe che scorrono di lato: prima in fondo alla pagina, poi la riga «Previsto» fino all'ultimo gioco
giu(){ local j; for j in 1 2 3; do adb shell input swipe 540 1500 540 700 400; sleep 1; done; }
rowy(){ dump >/dev/null; python3 - <<'PY'
import re,xml.etree.ElementTree as ET
ys=[]
for n in ET.parse('/tmp/ui.xml').iter('node'):
    t=n.get('text') or ''
    if t:
        a,b,c,d=map(int,re.findall(r'\d+',n.get('bounds'))); ys.append((b,t))
# titoli dei giochi della riga più in basso, sopra il menu: la locandina sta circa 250 px più su
low=[b for b,t in ys if b<2000]
print((max(low) if low else 1800)-330)
PY
}
giu; Y=$(rowy); log "riga «Previsto»: tocco a y=$Y"
k=0; last=""; same=0
while [ $k -lt 40 ]; do k=$((k+1)); seen; now=$(md5sum /tmp/ui.xml | cut -c1-12)
  if grep -qE 'text="(Full Count|VolleySpike|Table Smash|HOOOP!|Powerplay|Blue Rush|Strike X|Beyond Limits|Peak Riders|Royal Speed)"' /tmp/ui.xml; then sleep 2; shot "riga-$k"; fi
  [ "$now" = "$last" ] && same=$((same+1)) || same=0; [ $same -ge 2 ] && break; last=$now
  adb shell input swipe 950 $Y 250 $Y 500; sleep 1.5; done
log "scorrimenti: $k"; shot fondo
python3 - "$NEW" <<'PY'
import sys
seen={l.strip().lower() for l in open('/tmp/visti.txt',encoding='utf-8')}
new=sys.argv[1].split('|'); miss=[t for t in new if not any(t.lower()==s or t.lower() in s for s in seen)]
print('[emu] giochi nuovi visti nell\'elenco: %d/19%s' % (19-len(miss), '' if not miss else ' MANCANO '+', '.join(miss)))
print('[emu] stati visti:', sorted({s for s in seen if s in ('previsto','in lavorazione','disponibile','demo')}))
PY
# scheda di un gioco nuovo in italiano, poi in altre due lingue
tap "=Royal Speed" && sleep 4; shot scheda-royal-speed; texts; check "genere tradotto" "Corse di cavalli"; adb shell input keyevent 4; sleep 2
for l in ja ar; do adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT --es genesys_test_language $l >/dev/null; sleep 10; shot "home-$l"
  giu; Y=$(rowy); A=950; Z=150; [ $l = ar ] && { A=150; Z=950; }
  for q in $(seq 1 45); do dump >/dev/null; grep -q 'text="Royal Speed"' /tmp/ui.xml && break; adb shell input swipe $A $Y $Z $Y 300; sleep 0.6; done
  tap "=Royal Speed" && sleep 4; shot "scheda-$l"; texts; done
log "errori delle immagini nel registro:"; grep -iE "coil|BitmapFactory|Failed to (create image|decode)|skia.*(error|fail)" /tmp/logcat-all.txt | head -8; log "chiusure dell'app: $(grep -cE 'FATAL EXCEPTION|ANR in com.technologytimeline' /tmp/logcat-all.txt)"
log "FINE: $OK bene, $KO errori"
cd /tmp && zip -qr foto-50giochi-b.zip shots && ls -l foto-50giochi-b.zip && bash $GITHUB_WORKSPACE/ci/upload.sh /tmp/foto-50giochi-b.zip
