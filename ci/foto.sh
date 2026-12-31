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
# t59-t61 (28 dic, 0.3.4): giochi dalla A alla Z in ogni categoria, simbolo del telefono sulle locandine, locandina intera nella pagina
# del gioco. Catalogo di prova (android-catalog-next.json). Nessun codice, pass finto.
ZIP=foto-035a.zip
for k in 1 2 3 4 5 6; do   # t60: il catalogo stava venendo sostituito proprio in quel momento (risposta non JSON): si riprova
  curl -sL "https://github.com/officialtechnologytimeline-dot/genesys-downloads/releases/download/genesys-channel/android-catalog-next.json?t=$(date +%s)" -o /tmp/next.json; python3 -c "import json;json.load(open('/tmp/next.json'))['payload']" 2>/dev/null && break; log "catalogo di prova non pronto: riprovo ($k)"; sleep 15; done
python3 - <<'PY'
import json
g=json.loads(json.load(open('/tmp/next.json'))['payload'])['games']
b={x['game_id'] for x in json.loads(json.load(open('/tmp/next.json'))['payload'])['builds']}
def cat(x): return 0 if x['id'] in b or x['status']=='available' else {'soon':1,'development':2}.get(x['status'],3)
rows={}
for x in sorted(g,key=lambda x:x['order']): rows.setdefault(cat(x),[]).append(x)
json.dump({str(k):[[x['title'],bool(x.get('mobile')),x['order']+1] for x in v] for k,v in rows.items()},open('/tmp/attesi.json','w'))
print('[emu] atteso:', {k:len(v) for k,v in rows.items()}, 'smartphone:', [x['title'] for x in g if x.get('mobile')])
PY
cat > /tmp/testa.py <<'PY'
import re,sys,xml.etree.ElementTree as ET
def nodi():
    r=[]
    for n in ET.parse('/tmp/ui.xml').iter('node'):
        a,b,c,d=map(int,re.findall(r'\d+',n.get('bounds'))); r.append((a,b,c,d,n.get('text') or '',n.get('content-desc') or '',n.get('clickable')))
    return r
def testa(ns,nome):
    num=[(x[1]+x[3])//2 for x in ns if re.match(r'^\d\d$',x[4])]
    for x in ns:
        if x[4]==nome and any(abs((x[1]+x[3])//2-y)<40 for y in num): return x
PY
adb shell am start -W -n $ACT; sleep 6; tap "Italiano"; sleep 1; tap "Continua"; sleep 3
PASS=$(python3 -c "
import base64,json,time
b=lambda x: base64.urlsafe_b64encode(x).decode().rstrip('=')
n=int(time.time()); print('GA1.'+b(json.dumps({'v':1,'p':'google','s':'c'*32,'n':'Prova','iat':n,'exp':n+60*86400,'k':{'g':'2026-10-15.1'}}).encode())+'.'+'A'*43)")
CONS="'{\"v\":\"2026-10-15.2\",\"c\":\"IT\",\"s\":true}'"
adb shell am start -W -n $ACT --es genesys_test_pass "$PASS" --es genesys_test_consent "$CONS" --es genesys_test_installed "7th-day,minuus"; unset PASS; sleep 14
for k in 1 2 3; do has "Nessuna connessione" || break; log "home senza rete: riprovo ($k)"; net; adb shell am force-stop $PKG; sleep 2; adb shell am start -W -n $ACT --es genesys_test_installed "7th-day,minuus" >/dev/null; sleep 14; done
shot home; texts
W=$(adb shell wm size | grep -o '[0-9]*x[0-9]*' | tail -1); log "schermo $W, densità $(adb shell wm density | grep -o '[0-9]*' | tail -1)"
giu(){ local j; for j in 1 2 3; do adb shell input swipe 540 1500 540 700 400; sleep 1; done; }
su(){ local j; for j in 1 2 3; do adb shell input swipe 540 700 540 1500 300; sleep 0.8; done; }
# riga di una categoria: si legge da sinistra a destra (titoli e simboli del telefono con la loro posizione), scorrendo fino in fondo
riga(){ # $1 = titolo della categoria come appare, $2 = categoria attesa
  : > /tmp/riga.txt; local k=0 same=0 last="" now Y
  for k in 1 2 3 4 5 6; do dump >/dev/null; anr; Y=$(python3 - "$1" <<'PY'
import sys; sys.path.insert(0,'/tmp')
from testa import *
x=testa(nodi(),sys.argv[1])
if x: print(x[3]+260)
PY
); [ -n "$Y" ] && [ "$Y" -lt 1750 ] && break; adb shell input swipe 540 1400 540 1000 400; sleep 1.2; done
  [ -n "$Y" ] || { ko "riga $1 non trovata"; return; }
  shot "riga-$2-inizio"
  for k in $(seq 1 40); do dump >/dev/null; anr; python3 - "$1" >> /tmp/riga.txt <<'PY'
import json,sys; sys.path.insert(0,'/tmp')
from testa import *
ns=nodi(); top=testa(ns,sys.argv[1])
if top:
    y0=top[3]; T={t for v in json.load(open('/tmp/attesi.json')).values() for t,_,_ in v}
    tit=sorted((x[0],x[4],x[2]) for x in ns if x[4] in T and y0<x[1]<y0+700)
    mk=[(x[0],x[2],x[1],x[3]) for x in ns if x[5]=='Anche per smartphone' and y0<x[1]<y0+700]
    for a,t,c in tit: print(json.dumps([t, any(a-30<=m[0] and m[1]<=a+340 for m in mk), a]))
PY
    now=$(md5sum /tmp/ui.xml | cut -c1-12); [ "$now" = "$last" ] && same=$((same+1)) || same=0; [ $same -ge 1 ] && break; last=$now
    adb shell input swipe 900 $Y 330 $Y 1000; sleep 1.4; done
  python3 - "$1" "$2" <<'PY'
import json,sys
vis=[json.loads(l) for l in open('/tmp/riga.txt')]; att=json.load(open('/tmp/attesi.json'))[sys.argv[2]]
ord_=[]; tel={}
for t,m,a in vis:
    if t not in ord_: ord_.append(t)
    if a>40 and a<760: tel[t]=tel.get(t,False) or m
want=[t for t,_,_ in att]; wm={t:m for t,m,_ in att}
bad=[t for t in tel if tel[t]!=wm[t]]
print('[emu] %s %s: %d giochi, ordine %s; simbolo del telefono %s' % ('OK ' if ord_==want and not bad else 'ERRORE:', sys.argv[1], len(ord_), 'giusto (A-Z)' if ord_==want else 'DIVERSO: %s' % ord_, 'giusto (%s)' % ', '.join(t for t in tel if tel[t]) if not bad else 'SBAGLIATO in %s' % bad))
PY
  shot "riga-$2-fine"; }
riga "DISPONIBILE" 0; riga "IN LAVORAZIONE" 2; riga "PREVISTO" 3
# pagina del gioco: locandina intera sotto la barra di stato, freccia fuori dalla locandina, NESSUNA icona sulla locandina;
# telefono (se c'è) e computer nella riga dello stato, sotto (Alessandro, 28 dic 17:37)
pagina(){ # $1 titolo, $2 nome foto, $3 = si|no smartphone
  tap "=$1" && sleep 5; shot "$2"; texts
  python3 - "$1" "$3" <<'PY'
import re,sys,xml.etree.ElementTree as ET
ns=[]
for n in ET.parse('/tmp/ui.xml').iter('node'):
    a,b,c,d=map(int,re.findall(r'\d+',n.get('bounds'))); ns.append((a,b,c,d,n.get('text') or '',n.get('content-desc') or '',n.get('clickable')))
p=[x for x in ns if x[5]==sys.argv[1] and (x[3]-x[1])>500]; sopra=[x for x in ns if x[5] in ('Anche per smartphone','スマートフォンにも対応','للهاتف الذكي أيضًا')]
back=[x for x in ns if x[6]=='true' and x[1]<420 and (x[2]-x[0])<220]
if not p: print('[emu] ERRORE: locandina non trovata nella pagina'); sys.exit()
a,b,c,d=p[0][:4]; r=(d-b)/(c-a); k=back[0] if back else None
free=bool(k) and (k[3]<=b or k[2]<=a or k[0]>=c)
tel=[x for x in ns if x[5] in ('Smartphone','スマホ','الهاتف الذكي') and x[1]>=d]; pc=[x for x in ns if x[5] in ('PC','الكمبيوتر') and x[1]>=d]
gen=[x for x in ns if re.match(r'^GEN / \d+$',x[4])]; mid=lambda x:(x[1]+x[3])/2; W=max(x[2] for x in ns)
riga=len(pc)==1 and len(gen)==1 and all(abs(mid(x)-mid(gen[0]))<12 for x in pc+tel) and all(x[2]<=gen[0][0]-6 or x[0]>=gen[0][2]+6 for x in pc+tel) and all(x[0]>=30 and x[2]<=W-30 for x in pc+tel)
ok=abs(r-1.5)<0.03 and free and b>=100 and not sopra and riga and len(tel)==(1 if sys.argv[2]=='si' else 0)
print('[emu] %s pagina %s: locandina %dx%d (rapporto %.2f) a y=%d, freccia fuori: %s, icone sulla locandina: %d, sotto: telefono %s, computer %s, riga in ordine: %s' % ('OK ' if ok else 'ERRORE:', sys.argv[1], c-a, d-b, r, b, free, len(sopra), [x[:4] for x in tel], [x[:4] for x in pc], riga))
PY
  adb shell input keyevent 4; sleep 2; }
adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT >/dev/null; sleep 9
pagina "7TH DAY" gioco-7thday si; pagina "Gran Prix Redline" gioco-gpr no
for l in ja ar; do adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT --es genesys_test_language $l >/dev/null; sleep 10; shot "home-$l"; pagina "7TH DAY" "gioco-$l" si; done
# t67 (31 dic, 0.3.5): locandine tenute sul telefono e viste senza connessione
N=$(python3 -c "import json;print(len(json.loads(json.load(open('/tmp/next.json'))['payload'])['games']))")
for k in $(seq 1 30); do C=$(adb shell run-as $PKG ls files/posters 2>/dev/null | tr -d '\r' | grep -c '\.1$'); [ "$C" -ge "$N" ] && break; sleep 5; done
[ "$C" -ge "$N" ] && ok "locandine sul telefono: $C su $N" || ko "locandine sul telefono: $C su $N"; log "spazio: $(adb shell run-as $PKG du -sk files/posters | tr -d '\r')"
adb shell svc wifi disable; adb shell svc data disable; adb shell cmd connectivity airplane-mode enable 2>/dev/null; sleep 4
adb shell ping -c1 -W3 1.1.1.1 >/dev/null 2>&1 && ko "la rete è ancora attiva" || ok "rete spenta"
adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT --es genesys_test_language it >/dev/null; sleep 9; shot offline-home
for k in 1 2 3 4; do adb shell input swipe 540 1500 540 900 400; sleep 2; shot "offline-$k"; adb shell input swipe 900 1100 200 1100 500; sleep 2; shot "offline-$k-dopo"; done
adb shell cmd connectivity airplane-mode disable 2>/dev/null; adb shell svc wifi enable; adb shell svc data enable; sleep 6; net
# novità 0.3.5 una volta (da 0.3.4)
adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT --es genesys_test_seen 0.3.4 --es genesys_test_language it; sleep 6; shot novita-035; texts
check "novità 0.3.5 mostrate" 'Novità di GENESYS 0.3.5'; check "novità: locandine senza connessione" 'anche senza connessione'
nocheck "da 0.3.4: niente 0.3.4" 'dalla A alla Z'
tap "Ho capito"; sleep 2; adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT; sleep 5; nocheck "riaperta: novità non ripetute" 'Novità di GENESYS'
tab 1; sleep 3; shot libreria; texts
log "errori delle immagini nel registro:"; grep -iE "coil|BitmapFactory|Failed to (create image|decode)|skia.*(error|fail)" /tmp/logcat-all.txt | head -8; log "chiusure dell'app: $(grep -cE 'FATAL EXCEPTION|ANR in com.technologytimeline' /tmp/logcat-all.txt)"
log "FINE: $OK bene, $KO errori"
cd /tmp && zip -qr $ZIP shots && ls -l $ZIP && bash $GITHUB_WORKSPACE/ci/upload.sh /tmp/$ZIP
