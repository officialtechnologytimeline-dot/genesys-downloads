#!/usr/bin/env bash
# GENESYS CINEMA for Android CI. ci/job.json says what to do: build | test | publish.
set -euo pipefail
JOB=$(jq -r .id ci/job.json); KIND=$(jq -r .kind ci/job.json)
echo "== GENESYS CINEMA CI job $JOB ($KIND) $(date -u +%FT%TZ)"
VID=420089377
[ -n "$(gh api "repos/$REPO/releases/$VID" --jq .id 2>/dev/null)" ] || { echo "cassaforte $VID non raggiungibile: mi fermo"; exit 1; }
asset_id(){ gh api --paginate "repos/$REPO/releases/$VID/assets?per_page=100" --jq ".[] | select(.name==\"$1\") | .id" | head -1; }
get(){ local id; id=$(asset_id "$1"); [ -n "$id" ] || { echo "manca $1"; return 1; }; gh api "repos/$REPO/releases/assets/$id" -H "Accept: application/octet-stream" > "$2"; }
up(){ local n; n=$(basename "$1"); for a in $(gh api --paginate "repos/$REPO/releases/$VID/assets?per_page=100" --jq ".[] | select(.name==\"$n\") | .id"); do gh api -X DELETE "repos/$REPO/releases/assets/$a"; done
  curl -sS -f -X POST -H "Authorization: Bearer $GH_TOKEN" -H "Content-Type: application/octet-stream" --data-binary @"$1" "https://uploads.github.com/repos/$REPO/releases/$VID/assets?name=$n" -o /dev/null; echo "caricato (privato) $n"; }
open_enc(){ # $1 = encrypted tar.gz, $2 = its RSA-wrapped key, $3 = destination
  umask 077; mkdir -p "$3"; [ -f /tmp/vault.key ] || get vault.key /tmp/vault.key
  openssl pkeyutl -decrypt -inkey /tmp/vault.key -pkeyopt rsa_padding_mode:oaep -pkeyopt rsa_oaep_md:sha256 -in "$2" -out /tmp/one.key
  openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -pass file:/tmp/one.key -in "$1" | tar xz -C "$3"
  rm -f /tmp/one.key; echo "aperto $1"
}
BT=$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)
# build with retries: Maven Central sometimes answers "429 Too Many Requests"; real compile errors are not retried
gb(){ local i; for i in 1 2 3 4 5; do gradle "$@" > /tmp/gradle.log 2>&1 && return 0
    grep -qE "Too Many Requests|Could not GET|Could not resolve|Could not find" /tmp/gradle.log || return 1
    echo "archivio dei componenti occupato: riprovo tra $((i*45)) s (giro $i)"; sleep $((i*45)); done; return 1; }
fail(){ grep -E "error:|^e: |FAILURE|What went wrong|^> |warning:.*deprecat" /tmp/gradle.log | grep -v deprecat | head -80; tail -40 /tmp/gradle.log; exit 1; }
case "$KIND" in
  build)
    VER=$(jq -r .version ci/job.json)
    open_enc ci/payload.enc ci/payload.key.enc /tmp/p
    open_enc ci/keys.enc ci/keys.key.enc /tmp/keys
    rm -f /tmp/vault.key
    cd /tmp/p/genesys-cinema-android
    set -a; . /tmp/keys/signing.env; set +a
    export CINEMA_KEYSTORE=/tmp/keys/genesys-cinema-android.p12
    gb --no-daemon --console=plain -PcinemaVersion="$VER" assembleRelease || fail
    grep -E "BUILD SUCCESSFUL" /tmp/gradle.log | tail -2 || true
    APK=app/build/outputs/apk/release/app-release.apk
    [ -f "$APK" ] || { echo "APK NON CREATO"; exit 1; }
    "$BT/apksigner" verify --print-certs "$APK" | grep -v "^WARNING" | head -6
    "$BT/aapt2" dump badging "$APK" | head -3
    OUT="GENESYS-CINEMA-$VER.apk"; cp "$APK" "/tmp/$OUT"; cd /tmp
    sha256sum "$OUT" | tee "$OUT.sha256"; ls -l "$OUT"
    CODE=$("$BT/aapt2" dump badging "$OUT" | sed -n "s/.*versionCode='\([0-9]*\)'.*/\1/p" | head -1)
    jq -n --arg v "$VER" --argjson c "$CODE" --arg f "$OUT" --argjson s "$(stat -c %s "$OUT")" --arg h "$(cut -d' ' -f1 "$OUT.sha256")" '{version:$v, code:$c, filename:$f, size:$s, sha256:$h}' > "cinema-android-$VER.json"; cat "cinema-android-$VER.json"
    up "$OUT"; up "$OUT.sha256"; up "cinema-android-$VER.json"
    ;;
  test)
    open_enc ci/payload.enc ci/payload.key.enc /tmp/p
    rm -f /tmp/vault.key
    cd /tmp/p/genesys-cinema-android
    gb --no-daemon --console=plain assembleDebug || fail
    mkdir -p /tmp/test && cp app/build/outputs/apk/debug/app-debug.apk /tmp/test/cinema-debug.apk && ls -l /tmp/test
    "$BT/aapt2" dump badging /tmp/test/cinema-debug.apk | head -2
    pkill -f KotlinCompileDaemon || true; pkill -f GradleDaemon || true; pkill -f GradleWorkerMain || true; sleep 2
    free -m | sed -n 1,3p
    ;;
  publish)
    VER=$(jq -r .version ci/job.json); TAG="cinema-android-v$VER"; OUT="GENESYS-CINEMA-$VER.apk"
    get "$OUT" "$OUT"; get "$OUT.sha256" "$OUT.sha256"; sha256sum -c "$OUT.sha256"
    if ! gh release view "$TAG" >/dev/null 2>&1; then
      gh release create "$TAG" --latest=false --title "GENESYS CINEMA per Android $VER" --notes-file ci/notes.md "$OUT" "$OUT.sha256"
    else gh release upload "$TAG" "$OUT" "$OUT.sha256" --clobber; fi
    echo "pubblicato $TAG"
    ;;
  *) echo "lavoro sconosciuto: $KIND"; exit 1;;
esac
echo "FINE-OK"
