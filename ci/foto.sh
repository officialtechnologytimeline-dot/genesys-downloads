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
IT=['ESPLORA','LA MIA LIBRERIA','IMPOSTAZIONI','EXPLORE','MY LIBRARY','SETTINGS']
row=sorted([(x,y) for y,x,n in ns if n.get('text') in IT and y>1700])
if len(row)!=3:
    low=max(y for y,_,_ in ns) if ns else 0
    row=sorted([(x,y) for y,x,_ in ns if abs(y-low)<40])
if sys.argv[2]=='rtl': row=row[::-1]
i=int(sys.argv[1])
if len(row)==3: print(row[i][0],row[i][1])
PY
); [ -n "$xy" ] && adb shell input tap $xy || log "menu in basso non trovato"; }


# Corona GENESYS in INGLESE: foto per Alessandro (codice di prova vero, poi rinuncia). Il codice non viene mai scritto nel registro.
adb install -r -g /tmp/test/genesys-debug.apk || exit 1
adb shell settings put global anr_show_background 0; adb shell settings put global hide_error_dialogs 1
net
adb shell am start -W -n $ACT; sleep 6; tap "English"; sleep 1; tap "=Continue"; sleep 3
vault(){ local id; id=$(gh api --paginate "repos/$REPO/releases/420089377/assets?per_page=100" --jq ".[] | select(.name==\"$1\") | .id" | head -1); [ -n "$id" ] && gh api "repos/$REPO/releases/assets/$id" -H "Accept: application/octet-stream" | tr -d '\n\r '; }
PASS=$(vault ci-pass.txt); CODE=$(vault ci-crown.txt); log "pass ${#PASS} · codice ${#CODE} caratteri"
FLAGS="minuus:crown,7th-day:alpha"
adb shell am start -W -n $ACT --es genesys_test_pass "$PASS" --es genesys_test_consent "'{\"v\":\"2026-10-15.2\",\"c\":\"IT\",\"s\":true}'" --es genesys_test_flags "$FLAGS" --es genesys_test_installed "7th-day,minuus" --es genesys_test_language en
unset PASS; sleep 14
for k in 1 2 3; do has "No connection" || has "Nessuna connessione" || break; net; adb shell am force-stop $PKG; sleep 2
  adb shell am start -W -n $ACT --es genesys_test_flags "$FLAGS" --es genesys_test_installed "7th-day,minuus" --es genesys_test_language en >/dev/null; sleep 14; done
shot en-home; texts
tab 1; sleep 3; shot en-library; tap "=Minuus" && sleep 3; shot en-crown-only; adb shell input swipe 500 1700 500 700 500; sleep 2; shot en-crown-only-2; texts
tap "Have a Crown code?" && sleep 3; shot en-settings-code; texts
entercode "$CODE" 20 || log "codice non scritto per intero"; unset CODE
tap "=Redeem"; sleep 3; shot en-celebration-1; sleep 3; shot en-celebration-2; texts
tap "=Continue"; sleep 2; shot en-crown-card; adb shell input swipe 500 1600 500 900 400; sleep 2; shot en-crown-card-2; texts
tab 0; sleep 3; shot en-home-gold; adb shell input swipe 500 1700 500 1000 500; sleep 2; shot en-home-gold-2
tab 1; sleep 2; shot en-library-gold; tap "=7TH DAY" && sleep 3; adb shell input swipe 500 1700 500 700 500; sleep 2; shot en-closed-beta-included; texts
adb shell input keyevent 4; sleep 2; tap "=Minuus" && sleep 3; adb shell input swipe 500 1700 500 700 500; sleep 2; shot en-minuus-unlocked
adb shell input keyevent 4; sleep 2; tab 2; sleep 3; tapnode switch; sleep 2; shot en-gold-off; tab 0; sleep 2; shot en-home-blue; tab 2; sleep 2; tapnode switch; sleep 1
adb shell am force-stop $PKG; sleep 1; adb shell am start -W -n $ACT --es genesys_test_seen 0.2.8 --es genesys_test_language en; sleep 6; shot en-whats-new; texts; tap "Got it"; sleep 2
tab 2; sleep 3; adb shell input swipe 500 1600 500 900 400; sleep 2
tap "=Give up the crown" && sleep 2; shot en-give-up-ask; tap "=Give up the crown"; sleep 6; shot en-given-up; texts
cd /tmp && zip -qr foto-corona-en.zip shots && ls -l foto-corona-en.zip
bash $GITHUB_WORKSPACE/ci/upload.sh /tmp/foto-corona-en.zip
