#!/usr/bin/env bash
# ==============================================================================
#  FLith - Tests d'intégration (bash + curl)
#
#  Lance de vrais serveurs FLith sur des ports libres et vérifie leur
#  comportement de bout en bout. Fonctionne sous Linux, macOS et Windows
#  (Git Bash / MSYS2). Les tests propres à UNIX (signaux, démon, fuites de
#  descripteurs) sont ignorés ailleurs.
#
#  Utilisation : make integration   (ou : bash tests/integration.sh [chemin/vers/flith])
# ==============================================================================

set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FLITH="${1:-}"
if [ -z "$FLITH" ]; then
    if [ -x "$ROOT/bin/flith" ]; then FLITH="$ROOT/bin/flith"; else FLITH="$ROOT/bin/flith.exe"; fi
fi
[ -x "$FLITH" ] || { echo "Exécutable introuvable : $FLITH (lancez make)"; exit 1; }

PORT=${FLITH_TEST_PORT:-18090}
BACKEND_PORT=$((PORT + 1))
DEAD_PORT=$((PORT + 2))
NUL_PORT=$((PORT + 6))
BASE="http://127.0.0.1:$PORT"
WORK="$(mktemp -d 2>/dev/null || mktemp -d -t flith)"
PASS=0
FAIL=0
UNIX=1
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) UNIX=0 ;; esac

cleanup() {
    [ -n "${SERVER_PID:-}" ] && kill "$SERVER_PID" 2>/dev/null
    [ -n "${BACKEND_PID:-}" ] && kill "$BACKEND_PID" 2>/dev/null
    [ -n "${NUL_PID:-}" ] && kill "$NUL_PID" 2>/dev/null
    [ -n "${TLS_PID:-}" ] && kill "$TLS_PID" 2>/dev/null
    [ -n "${LIM_PID:-}" ] && kill "$LIM_PID" 2>/dev/null
    if [ $UNIX -eq 0 ]; then taskkill //F //IM "$(basename "$FLITH")" >/dev/null 2>&1 || true; fi
    rm -rf "$WORK"
}
trap cleanup EXIT

# Python est facultatif : il joue les clients et backends hostiles (tests/hostile.py).
PYTHON=""
for P in python3 python; do
    "$P" -c 'import ssl, sys; sys.exit(sys.version_info < (3, 7))' >/dev/null 2>&1 && { PYTHON=$P; break; }
done
# En CI, un test ignoré est un échec : personne ne verrait qu'il ne tourne plus.
skip() {
    if [ -n "${CI:-}" ]; then ko "$1" "$2"; else printf "  --   %s (ignoré : %s)\n" "$1" "$2"; fi
}

ok()   { PASS=$((PASS + 1)); printf "  \033[32mOK\033[0m   %s\n" "$1"; }
ko()   { FAIL=$((FAIL + 1)); printf "  \033[31mÉCHEC\033[0m %s (%s)\n" "$1" "$2"; }
expect() { # expect "description" "attendu" "obtenu"
    if [ "$2" = "$3" ]; then ok "$1"; else ko "$1" "attendu '$2', obtenu '$3'"; fi
}
code() { curl -s -o /dev/null -w "%{http_code}" "$@"; }
# Fichiers identiques ? (cksum fait partie de coreutils, contrairement à cmp absent de MSYS2 de base)
same_file() { [ -f "$1" ] && [ -f "$2" ] && [ "$(cksum < "$1")" = "$(cksum < "$2")" ]; }

wait_up() {
    for _ in $(seq 1 50); do
        [ "$(code "http://127.0.0.1:$1/__flith/health")" = "200" ] && return 0
        sleep 0.1
    done
    return 1
}

# Envoie des octets bruts sur une connexion TCP et affiche la réponse.
raw() {
    exec 3<>"/dev/tcp/127.0.0.1/$PORT" || return 1
    printf "$1" >&3
    timeout "${2:-3}" cat <&3
    exec 3<&-
}

# Envoie un début de requête puis un morceau toutes les 0,4 s ; affiche la réponse et la durée.
dribble() { # dribble "début" "morceau"
    local t0 w
    t0=$(date +%s)
    exec 3<>"/dev/tcp/127.0.0.1/$PORT" || return 1
    printf "$1" >&3
    (for _ in $(seq 1 25); do printf "$2" >&3 || break; sleep 0.4; done) 2>/dev/null & w=$!
    timeout 9 cat <&3 2>/dev/null | head -1 | tr -d '\r'
    kill $w 2>/dev/null; wait $w 2>/dev/null
    exec 3<&-
    [ $(($(date +%s) - t0)) -le 6 ] && echo "coupé" || echo "toujours ouvert"
}

# ------------------------------------------------------------------------------
echo "Préparation dans $WORK"
mkdir -p "$WORK/site/public/docs" "$WORK/site/public/admin" "$WORK/site/public/.git" "$WORK/backend/public/api"
cd "$WORK/site" || exit 1
"$FLITH" init . >/dev/null
echo "secret" > public/.env
echo "[core]" > public/.git/config
echo "documentation" > public/docs/notes.txt
echo "<h1>Zone admin</h1>" > public/admin/index.html
echo "<h1>Page perso 404</h1>" > public/404.html
for i in $(seq 1 300); do echo "<p>Ligne $i : FLith sert des fichiers rapidement et simplement.</p>"; done > public/long.txt
head -c 200000 /dev/urandom > public/data.bin
echo '{"backend":"ok"}' > "$WORK/backend/public/api/hello.json"
printf 'PORT=%s\nACCESS_LOG=0\n' "$BACKEND_PORT" > "$WORK/backend/flith.conf"

cat > flith.conf <<EOF
PORT=$PORT
REQUEST_TIMEOUT=2
KEEPALIVE_TIMEOUT=2
MAX_BODY_SIZE=64K
AUTO_INDEX=1
SPA_FALLBACK=1
CORS_ORIGIN=*
AUTH=/admin admin:s3cret
PROXY=/api http://127.0.0.1:$DEAD_PORT, http://127.0.0.1:$BACKEND_PORT
PROXY=/py http://127.0.0.1:$NUL_PORT
HEALTH_CHECK_INTERVAL=1
LIVE_RELOAD=1
ACCESS_LOG=1
EOF

echo "== Commandes"
expect "flith version" "FLith 2.0.0" "$("$FLITH" version)"
"$FLITH" check >/dev/null 2>&1; expect "flith check (config valide)" "0" "$?"
echo "PORT=abc" > bad.conf
"$FLITH" check -c bad.conf >/dev/null 2>&1; expect "flith check (config invalide)" "1" "$?"
"$FLITH" health "$PORT" >/dev/null 2>&1; expect "flith health (serveur arrêté)" "1" "$?"

(cd "$WORK/backend" && exec "$FLITH" start > backend.log 2>&1) & BACKEND_PID=$!
"$FLITH" start > server.log 2>&1 & SERVER_PID=$!
if ! wait_up "$PORT" || ! wait_up "$BACKEND_PORT"; then
    echo "Le serveur n'a pas démarré :"; cat server.log; exit 1
fi
"$FLITH" health "$PORT" >/dev/null 2>&1; expect "flith health (serveur en marche)" "0" "$?"

echo "== Fichiers statiques"
expect "GET /" "200" "$(code "$BASE/")"
expect "HEAD /" "200" "$(code -I "$BASE/")"
expect "type MIME HTML" "text/html; charset=utf-8" "$(curl -s -o /dev/null -w '%{content_type}' "$BASE/")"
expect "404 avec page personnalisée" "<h1>Page perso 404</h1>" "$(curl -s "$BASE/absent.png")"
expect "SPA_FALLBACK sur /profil/42" "200" "$(code "$BASE/profil/42")"
expect "redirection /docs -> /docs/" "301" "$(code "$BASE/docs")"
expect "AUTO_INDEX liste notes.txt" "1" "$(curl -s "$BASE/docs/" | grep -c 'notes.txt')"
curl -s "$BASE/data.bin" -o "$WORK/dl.bin"
same_file "$WORK/dl.bin" public/data.bin && ok "fichier binaire identique" || ko "fichier binaire identique" "contenu différent"

echo "== Sécurité"
expect "fichier caché .env" "404" "$(code "$BASE/.env")"
expect "dossier caché .git" "404" "$(code "$BASE/.git/config")"
expect "remontée ../" "403" "$(code --path-as-is "$BASE/../../etc/passwd")"
expect "remontée encodée %2e%2e" "403" "$(code --path-as-is "$BASE/%2e%2e/%2e%2e/etc/passwd")"
expect "octet nul %00" "400" "$(code "$BASE/index.html%00.txt")"
expect "en-tête nosniff" "1" "$(curl -s -D - -o /dev/null "$BASE/" | grep -ci 'x-content-type-options: nosniff')"
expect "AUTH sans identifiants" "401" "$(code "$BASE/admin/")"
expect "AUTH mauvais mot de passe" "401" "$(code -u admin:faux "$BASE/admin/")"
expect "AUTH correct" "200" "$(code -u admin:s3cret "$BASE/admin/")"
for V in //admin/ /./admin/ /%2fadmin/ /%2e/admin/ /ADMIN/; do
    BODY=$(curl -s --path-as-is "$BASE$V")
    case "$BODY" in *"Zone admin"*) ko "AUTH : variante $V" "contenu protégé servi" ;; *) ok "AUTH : variante $V refusée" ;; esac
done
expect "AUTH : //admin/ avec mot de passe" "200" "$(code --path-as-is -u admin:s3cret "$BASE//admin/")"
expect "redirection //docs reste sur le site" "Location: /docs/" "$(curl -s -D - -o /dev/null --path-as-is "$BASE//docs" | grep -i '^location' | tr -d '\r')"
if [ $UNIX -eq 0 ]; then
    expect "Windows : nom court GIT~1 masqué" "0" "$(curl -s "$BASE/GIT~1/config" | grep -c '\[core\]')"
    expect "Windows : casse /ADMIN/ -> 401" "401" "$(code "$BASE/ADMIN/")"
fi
expect "/administrateur non protégé" "404" "$(code "$BASE/administrateur.png")"
expect "méthode POST sur fichier" "405" "$(code -X POST -d x=1 "$BASE/index.html")"
expect "méthode inconnue" "501" "$(code -X BREW "$BASE/")"

echo "== Protocole HTTP"
LONG_CT="text/$(head -c 6000 /dev/zero | tr '\0' 'a')"
curl -s -X POST -H "Content-Type: $LONG_CT" --data-binary 'x' "$BASE/__flith/echo" -o "$WORK/echo.json"
printf '{"status":"success","method":"POST","content_type":"%s","bytes_received":1}\n' "$LONG_CT" > "$WORK/echo.attendu"
same_file "$WORK/echo.json" "$WORK/echo.attendu" && ok "echo : Content-Type de 6 Ko renvoyé exactement" || ko "echo : Content-Type de 6 Ko" "réponse différente"
ETAG=$(curl -s -D - -o /dev/null "$BASE/long.txt" | grep -i '^etag:' | cut -d' ' -f2 | tr -d '\r')
expect "If-None-Match -> 304" "304" "$(code -H "If-None-Match: $ETAG" "$BASE/long.txt")"
expect "Range 0-99 -> 206" "206 100" "$(curl -s -o /dev/null -w '%{http_code} %{size_download}' -H 'Range: bytes=0-99' "$BASE/data.bin")"
expect "Range hors fichier -> 416" "416" "$(code -H 'Range: bytes=999999-' "$BASE/data.bin")"
expect "Range suffixe (-50) -> 206" "206 50" "$(curl -s -o /dev/null -w '%{http_code} %{size_download}' -H 'Range: bytes=-50' "$BASE/data.bin")"
LASTMOD=$(curl -s -D - -o /dev/null "$BASE/long.txt" | grep -i '^last-modified:' | cut -d' ' -f2- | tr -d '\r')
expect "If-Modified-Since -> 304" "304" "$(code -H "If-Modified-Since: $LASTMOD" "$BASE/long.txt")"
expect "OPTIONS (CORS préliminaire) -> 204" "204" "$(code -X OPTIONS -H 'Origin: https://a.fr' -H 'Access-Control-Request-Method: GET' "$BASE/")"
expect "en-tête CORS" "1" "$(curl -s -D - -o /dev/null "$BASE/" | grep -ci 'access-control-allow-origin: \*')"
GZ=$(curl -s -o /dev/null -w '%{size_download}' -H 'Accept-Encoding: gzip' "$BASE/long.txt")
RAWSZ=$(curl -s -o /dev/null -w '%{size_download}' "$BASE/long.txt")
[ "$GZ" -lt $((RAWSZ / 3)) ] && ok "gzip réduit la taille ($RAWSZ -> $GZ octets)" || ko "gzip" "$RAWSZ -> $GZ"
curl -s --compressed "$BASE/long.txt" -o "$WORK/long.txt"
same_file "$WORK/long.txt" public/long.txt && ok "gzip décompressé identique" || ko "gzip décompressé identique" "contenu différent"
expect "POST /__flith/echo" "21" "$(curl -s -X POST -H 'Content-Type: application/json' -d '{"test":"ci_payload"}' "$BASE/__flith/echo" | sed 's/.*"bytes_received":\([0-9]*\).*/\1/')"
head -c 70000 /dev/zero > "$WORK/big.bin"
expect "corps trop gros -> 413" "413" "$(code --data-binary @"$WORK/big.bin" "$BASE/__flith/echo")"
BIGH=$(head -c 20000 /dev/zero | tr '\0' 'a')
expect "en-têtes trop gros -> 431" "431" "$(code -H "X-Big: $BIGH" "$BASE/")"
expect "HTTP/1.1 sans Host -> 400" "HTTP/1.1 400 Bad Request" "$(raw 'GET / HTTP/1.1\r\n\r\n' | head -1 | tr -d '\r')"
expect "LF isolé dans un en-tête -> 400" "HTTP/1.1 400 Bad Request" "$(raw 'GET /api/hello.json HTTP/1.1\r\nHost: x\r\nX: a\nInjecte: 1\r\n\r\n' | head -1 | tr -d '\r')"
expect "HTTP/2.0 -> 505" "HTTP/1.1 505 HTTP Version Not Supported" "$(raw 'GET / HTTP/2.0\r\nHost: x\r\n\r\n' | head -1 | tr -d '\r')"
expect "pipelining (2 requêtes)" "2" "$(raw 'GET /__flith/health HTTP/1.1\r\nHost: x\r\n\r\nGET /__flith/health HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n' | grep -c 'HTTP/1.1 200')"
REUSE=$(curl -sv "$BASE/" "$BASE/" -o /dev/null -o /dev/null 2>&1 | grep -ci 're-using\|reusing')
[ "$REUSE" -ge 1 ] && ok "keep-alive : connexion réutilisée" || ko "keep-alive" "pas de réutilisation"
START=$(date +%s)
LINE=$(raw 'GET / HTTP/1.1\r\nHost: x\r\n' 8 | head -1 | tr -d '\r')
DUR=$(( $(date +%s) - START ))
expect "requête incomplète -> 408" "HTTP/1.1 408 Request Timeout" "$LINE"
[ "$DUR" -le 5 ] && ok "anti-slowloris : coupé en ${DUR}s" || ko "anti-slowloris" "${DUR}s"
CUT=$(printf 'HTTP/1.1 408 Request Timeout\ncoupé')
expect "en-têtes au compte-gouttes -> 408" "$CUT" "$(dribble 'GET / HTTP/1.1\r\nHost: x\r\nX: ' 'a')"
expect "corps au compte-gouttes -> 408" "$CUT" "$(dribble 'POST /__flith/echo HTTP/1.1\r\nHost: x\r\nContent-Length: 1000\r\n\r\n' 'a')"
expect "CRLF au compte-gouttes : coupé" "coupé" "$(dribble '' '\r\n')"
SLOW=$( (for _ in $(seq 1 8); do head -c 4000 /dev/zero; sleep 0.4; done) | curl -s -o /dev/null -w '%{http_code}' -X POST \
       -H 'Content-Type: application/octet-stream' -H 'Transfer-Encoding:' -H 'Content-Length: 32000' -T - "$BASE/__flith/echo")
expect "envoi lent mais régulier (plus long que REQUEST_TIMEOUT) accepté" "200" "$SLOW"

echo "== Proxy inverse"
expect "proxy vers backend" '{"backend":"ok"}' "$(curl -s "$BASE/api/hello.json")"
expect "Upgrade: h2c ignoré (curl --http2)" '{"backend":"ok"}' \
    "$(curl -s -H 'Connection: Upgrade, HTTP2-Settings' -H 'Upgrade: h2c' -H 'HTTP2-Settings: AAMAAABkAAQAoAAAAAIAAAAA' "$BASE/api/hello.json")"
expect "WebSocket vers un backend refusé" "501" "$(code -H 'Connection: Upgrade' -H 'Upgrade: websocket' "$BASE/api/hello.json")"
ALL=$(for _ in 1 2 3 4; do printf '%s ' "$(code "$BASE/api/hello.json")"; done)
expect "bascule si un backend est mort" "200 200 200 200 " "$ALL"
if [ -n "$PYTHON" ]; then
    "$PYTHON" "$ROOT/tests/hostile.py" backend "$NUL_PORT" & NUL_PID=$!
    for _ in $(seq 1 30); do (exec 3<>"/dev/tcp/127.0.0.1/$NUL_PORT") 2>/dev/null && break; sleep 0.1; done
    sleep 1.2     # le contrôle de santé doit revoir ce backend
    expect "octet nul dans la réponse du backend -> 502" "502" "$(code -m 5 "$BASE/py/nul")"
    expect "réponses 1xx du backend : la réponse finale est transmise" "200 final" "$(curl -s -m 5 -w '%{http_code} ' -o prov.txt "$BASE/py/provisoire")$(cat prov.txt)"
    expect "103 Early Hints transmis au client" "1" "$(curl -s -i -m 5 "$BASE/py/provisoire" | grep -c '^HTTP/1.1 103')"
    expect "103 non transmis à un client HTTP/1.0" "0" "$(curl -s -i -m 5 --http1.0 "$BASE/py/provisoire" | grep -c '^HTTP/1.1 103')"
    expect "réponses 1xx sans fin -> 502" "502" "$(code -m 5 "$BASE/py/sans-fin")"
    expect "101 non demandé -> 502" "502" "$(code -m 5 "$BASE/py/101")"
    expect "réponse en morceaux pour HTTP/1.1" "salut" "$(curl -s -m 5 "$BASE/py/chunked")"
    expect "pas de morceaux pour un client HTTP/1.0" "salut" "$(curl -s -m 5 --http1.0 --raw "$BASE/py/chunked")"
    kill "$NUL_PID" 2>/dev/null; wait "$NUL_PID" 2>/dev/null; NUL_PID=""
else skip "réponses hostiles ou particulières du backend" "Python 3 absent"; fi
expect "404 transmis par le backend" "404" "$(code "$BASE/api/absent")"

echo "== Live reload & WebSocket"
expect "script injecté dans le HTML" "1" "$(curl -s "$BASE/" | grep -c '__flith/livereload')"
WS=$(curl -s -i -N --max-time 1 -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' \
     -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' "$BASE/__flith/livereload" | tr -d '\r')
expect "poignée de main 101" "1" "$(echo "$WS" | grep -c '101 Switching Protocols')"
expect "Sec-WebSocket-Accept (RFC 6455)" "1" "$(echo "$WS" | grep -c 's3pPLMBiTxaQ9kYGzzhZRbK+xOo=')"
# Un fichier modifié doit envoyer la trame texte "reload" (0x81, longueur 6) aux navigateurs connectés.
# Client WebSocket en bash pur : certains curl (macOS) ferment la connexion dès la réponse 101.
exec 4<>"/dev/tcp/127.0.0.1/$PORT"
printf 'GET /__flith/livereload HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n' >&4
cat <&4 > "$WORK/ws.bin" & WS_PID=$!
sleep 1.5
echo "modifié" > public/touch.txt
# On surveille le fichier plutôt que d'attendre le lecteur (wait se comporte différemment selon les bash).
GOT=0
for _ in $(seq 1 80); do
    # LC_ALL=C + -a : la trame commence par l'octet 0x81, que le grep BSD (macOS) rejette en UTF-8.
    LC_ALL=C grep -aq 'reload' "$WORK/ws.bin" 2>/dev/null && { GOT=1; break; }
    sleep 0.1
done
WS_CLIENTS=$(curl -s "$BASE/__flith/status" | sed -n 's/.*"live_reload_clients": *\([0-9]*\).*/\1/p')
kill "$WS_PID" 2>/dev/null; { wait "$WS_PID"; } 2>/dev/null
exec 4<&-
expect "live reload : modification détectée" "1" "$([ "$(grep -c 'Modification détectée' server.log)" -ge 1 ] && echo 1 || echo 0)"
if [ "$GOT" = 1 ]; then ok "live reload : trame 'reload' reçue"; else
    ko "live reload : trame 'reload' reçue" "rien reçu en 8 s"
    echo "    --- reçu par le client ($(wc -c < "$WORK/ws.bin") octets), clients live reload côté serveur : ${WS_CLIENTS:-?} ---"
    od -c "$WORK/ws.bin" | tail -4
    echo "    --- journal (live reload) ---"; grep -i 'live\|livereload\|Modification' server.log | tail -8
fi

echo "== Supervision"
expect "/__flith/status (JSON)" "1" "$(curl -s "$BASE/__flith/status" | grep -c '"version": "2.0.0"')"
WORKERS=$(curl -s "$BASE/__flith/status" | sed -n 's/.*"worker_threads": *\([0-9]*\).*/\1/p')
[ "${WORKERS:-0}" -ge 256 ] && ok "THREADS automatique : au moins 256 ($WORKERS)" || ko "THREADS automatique" "${WORKERS:-?} threads"
expect "/__flith/metrics (Prometheus)" "1" "$(curl -s "$BASE/__flith/metrics" | grep -c '^flith_info{version="2.0.0"} 1')"
expect "statut refusé si relayé par un proxy" "403" "$(code -H "X-Forwarded-For: 203.0.113.9" "$BASE/__flith/status")"
expect "journal d'accès écrit" "1" "$([ "$(grep -c '"GET / HTTP/1.1" 200' server.log)" -ge 1 ] && echo 1 || echo 0)"

echo "== Limitation de débit, statut protégé, en-têtes configurables"
LIM_PORT=$((PORT + 5))
LIM_BASE="http://127.0.0.1:$LIM_PORT"
mkdir -p "$WORK/lim/public"
echo "<h1>lim</h1>" > "$WORK/lim/public/index.html"
cat > "$WORK/lim/flith.conf" <<EOF
PORT=$LIM_PORT
RATE_LIMIT=3
RATE_BURST=3
STATUS_AUTH=adm:pw
CSP=default-src 'self'
CACHE_CONTROL=max-age=60
LOG_FILE=lim.log
EOF
(cd "$WORK/lim" && exec "$FLITH" start > console.log 2>&1) & LIM_PID=$!
if wait_up "$LIM_PORT"; then
    sleep 1.1   # seau à jetons plein après la sonde de démarrage
    expect "en-tête CSP" "1" "$(curl -s -D - -o /dev/null "$LIM_BASE/" | grep -ci "content-security-policy: default-src 'self'")"
    expect "en-tête Cache-Control" "1" "$(curl -s -D - -o /dev/null "$LIM_BASE/" | grep -ci 'cache-control: max-age=60')"
    # Rafale dans un seul curl : lancer un processus par requête laisserait le seau (3 jetons/s)
    # se remplir sur une machine lente. On garde les en-têtes de la première réponse 429.
    LIMITED=$(curl -s -i "$LIM_BASE/?[1-20]" | tr -d '\r' | awk '/^HTTP\/1.1 / { if (on) exit; on = ($2 == 429) } on')
    expect "RATE_LIMIT : 429 après la rafale" "1" "$([ -n "$LIMITED" ] && echo 1 || echo 0)"
    expect "RATE_LIMIT : Retry-After" "1" "$(echo "$LIMITED" | grep -ci '^retry-after: 1')"
    sleep 1.5
    expect "STATUS_AUTH sans mot de passe -> 401" "401" "$(code "$LIM_BASE/__flith/status")"
    expect "STATUS_AUTH avec mot de passe -> 200" "200" "$(code -u adm:pw "$LIM_BASE/__flith/status")"
    expect "LOG_FILE : journal écrit dans le fichier" "1" "$([ "$(grep -c 'GET / HTTP/1.1' "$WORK/lim/lim.log")" -ge 1 ] && echo 1 || echo 0)"
else
    ko "serveur avec RATE_LIMIT" "n'a pas démarré"
fi
kill "$LIM_PID" 2>/dev/null; wait "$LIM_PID" 2>/dev/null; LIM_PID=""

echo "== HTTPS"
TLS_HTTP_PORT=$((PORT + 3))
TLS_PORT=$((PORT + 4))
TLS_BASE="https://localhost:$TLS_PORT"
mkdir -p "$WORK/tls/public/.well-known/acme-challenge"
cp public/data.bin public/long.txt public/index.html "$WORK/tls/public/"
if "$FLITH" check 2>/dev/null | grep -q "compilé sans HTTPS"; then
    # Exécutable sans TLS : HTTPS doit être refusé avec un message clair, jamais ignoré.
    printf 'TLS_PORT=%s\nTLS_CERT=c.pem\nTLS_KEY=k.pem\n' "$TLS_PORT" > "$WORK/tls/flith.conf"
    OUT=$(cd "$WORK/tls" && "$FLITH" check 2>&1); RC=$?
    expect "TLS_PORT refusé sans make TLS=1" "1" "$RC"
    expect "message : recompiler avec make TLS=1" "1" "$(echo "$OUT" | grep -c 'make TLS=1`')"
    echo "  (exécutable compilé sans HTTPS : compilez avec make TLS=1 pour les tests HTTPS complets)"
elif ! command -v openssl >/dev/null 2>&1; then
    ko "HTTPS" "openssl est nécessaire pour générer le certificat de test"
else
    # Certificat auto-signé jetable : généré ici, supprimé avec $WORK, jamais commité.
    (cd "$WORK/tls" && MSYS_NO_PATHCONV=1 openssl req -x509 -newkey rsa:2048 -nodes -days 2 \
        -keyout key.pem -out cert.pem -subj "/CN=localhost" \
        -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" >/dev/null 2>&1)
    [ -s "$WORK/tls/cert.pem" ] && ok "certificat de test généré" || ko "certificat de test" "openssl a échoué"
    echo "pas un certificat" > "$WORK/tls/bad.pem"
    cat > "$WORK/tls/flith.conf" <<EOF
PORT=$TLS_HTTP_PORT
TLS_PORT=$TLS_PORT
TLS_CERT=cert.pem
TLS_KEY=key.pem
TLS_REDIRECT=1
HSTS=600
REQUEST_TIMEOUT=2
LIVE_RELOAD=1
PROXY=/api http://127.0.0.1:$BACKEND_PORT
EOF
    sed 's/^TLS_KEY=.*/TLS_KEY=bad.pem/' "$WORK/tls/flith.conf" > "$WORK/tls/bad.conf"
    (cd "$WORK/tls" && "$FLITH" check >/dev/null 2>&1); expect "flith check (certificat valide)" "0" "$?"
    (cd "$WORK/tls" && "$FLITH" check -c bad.conf >/dev/null 2>&1); expect "flith check (clé invalide)" "1" "$?"

    (cd "$WORK/tls" && exec "$FLITH" start > server.log 2>&1) & TLS_PID=$!
    if ! wait_up "$TLS_HTTP_PORT"; then
        ko "serveur HTTPS" "n'a pas démarré"; cat "$WORK/tls/server.log"
    else
        CA="--cacert $WORK/tls/cert.pem"
        expect "GET https:// (certificat vérifié)" "200 0" "$(curl -s $CA -o /dev/null -w '%{http_code} %{ssl_verify_result}' "$TLS_BASE/")"
        curl -s -o /dev/null "$TLS_BASE/"; expect "certificat inconnu refusé par le client" "60" "$?"
        expect "ALPN http/1.1" "1" "$(curl -sv $CA -o /dev/null "$TLS_BASE/" 2>&1 | grep -ci 'ALPN.*accepted.*http/1.1')"
        expect "TLS 1.2 accepté" "200" "$(code $CA --tlsv1.2 --tls-max 1.2 "$TLS_BASE/")"
        expect "en-tête HSTS en HTTPS" "1" "$(curl -s $CA -D - -o /dev/null "$TLS_BASE/" | grep -ci 'strict-transport-security: max-age=600')"
        expect "pas de HSTS en HTTP" "0" "$(curl -s -D - -o /dev/null "http://127.0.0.1:$TLS_HTTP_PORT/__flith/health" | grep -ci 'strict-transport-security')"
        expect "TLS_REDIRECT : GET -> 301" "301 https://localhost:$TLS_PORT/docs?x=1" \
            "$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' "http://localhost:$TLS_HTTP_PORT/docs?x=1")"
        expect "TLS_REDIRECT : POST -> 308" "308" "$(code -X POST -d a=1 "http://localhost:$TLS_HTTP_PORT/__flith/echo")"
        expect "TLS_REDIRECT : santé reste en HTTP" "200" "$(code "http://127.0.0.1:$TLS_HTTP_PORT/__flith/health")"
        expect "TLS_REDIRECT : ACME reste en HTTP" "404" "$(code "http://127.0.0.1:$TLS_HTTP_PORT/.well-known/acme-challenge/jeton")"
        expect "TLS_REDIRECT : Host invalide -> 400" "400" "$(code -H 'Host: a"b' "http://127.0.0.1:$TLS_HTTP_PORT/")"
        expect "redirection suivie jusqu'en HTTPS" "200 $TLS_BASE/" "$(curl -sL $CA -o /dev/null -w '%{http_code} %{url_effective}' "http://localhost:$TLS_HTTP_PORT/")"
        curl -s $CA "$TLS_BASE/data.bin" -o "$WORK/tls-dl.bin"
        same_file "$WORK/tls-dl.bin" public/data.bin && ok "HTTPS : fichier binaire identique" || ko "HTTPS : fichier binaire" "contenu différent"
        expect "HTTPS : Range 0-99 -> 206" "206 100" "$(curl -s $CA -o /dev/null -w '%{http_code} %{size_download}' -H 'Range: bytes=0-99' "$TLS_BASE/data.bin")"
        curl -s $CA --compressed "$TLS_BASE/long.txt" -o "$WORK/tls-long.txt"
        same_file "$WORK/tls-long.txt" public/long.txt && ok "HTTPS : gzip décompressé identique" || ko "HTTPS : gzip" "contenu différent"
        head -c 50000 /dev/zero > "$WORK/tls-body.bin"
        expect "HTTPS : POST 50 Ko" "50000" "$(curl -s $CA --data-binary @"$WORK/tls-body.bin" "$TLS_BASE/__flith/echo" | sed 's/.*"bytes_received":\([0-9]*\).*/\1/')"
        REUSE=$(curl -sv $CA "$TLS_BASE/" "$TLS_BASE/" -o /dev/null -o /dev/null 2>&1 | grep -ci 're-using\|reusing')
        [ "$REUSE" -ge 1 ] && ok "HTTPS : keep-alive" || ko "HTTPS : keep-alive" "pas de réutilisation"
        expect "HTTPS : proxy vers backend" '{"backend":"ok"}' "$(curl -s $CA "$TLS_BASE/api/hello.json")"
        WSS=$(curl -s $CA -i -N --max-time 1 -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' \
              -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' "$TLS_BASE/__flith/livereload" | tr -d '\r')
        expect "HTTPS : WebSocket (wss://) 101" "1" "$(echo "$WSS" | grep -c 's3pPLMBiTxaQ9kYGzzhZRbK+xOo=')"
        expect "HTTP en clair sur le port HTTPS : rejeté" "000" "$(curl -s -m 3 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$TLS_PORT/")"
        START=$(date +%s)
        (exec 3<>"/dev/tcp/127.0.0.1/$TLS_PORT" && printf '\026\003\001' >&3 && timeout 8 cat <&3 >/dev/null; exec 3<&-) 2>/dev/null
        DUR=$(( $(date +%s) - START ))
        [ "$DUR" -le 5 ] && ok "HTTPS anti-slowloris : poignée de main coupée en ${DUR}s" || ko "HTTPS anti-slowloris" "${DUR}s"
        if [ -n "$PYTHON" ]; then
            expect "HTTPS : données après close_notify, connexion fermée" "fermé" "$("$PYTHON" "$ROOT/tests/hostile.py" tls-close "$TLS_PORT")"
        else skip "HTTPS : données après close_notify" "Python 3 absent"; fi
        expect "serveur HTTPS toujours en vie" "200" "$(code $CA "$TLS_BASE/__flith/health")"
    fi
    kill "$TLS_PID" 2>/dev/null; wait "$TLS_PID" 2>/dev/null; TLS_PID=""
fi

if [ $UNIX -eq 1 ]; then
    echo "== Spécifique UNIX"
    FD1=$(ls /proc/$SERVER_PID/fd 2>/dev/null | wc -l)
    for _ in $(seq 1 30); do code "$BASE/" >/dev/null; code "$BASE/api/hello.json" >/dev/null; done
    sleep 1
    FD2=$(ls /proc/$SERVER_PID/fd 2>/dev/null | wc -l)
    if [ -d /proc/$SERVER_PID ]; then
        [ "$FD2" -le $((FD1 + 3)) ] && ok "aucune fuite de descripteurs ($FD1 -> $FD2)" || ko "fuite de descripteurs" "$FD1 -> $FD2"
    fi
    if command -v ab >/dev/null 2>&1; then
        ab -q -k -n 2000 -c 50 "$BASE/index.html" >/dev/null 2>&1 && kill -0 $SERVER_PID 2>/dev/null \
            && ok "charge ApacheBench 2000 req / 50 concurrentes" || ko "charge ApacheBench" "le serveur a échoué"
    fi
    kill -TERM $SERVER_PID
    for _ in $(seq 1 50); do kill -0 $SERVER_PID 2>/dev/null || break; sleep 0.1; done
    if kill -0 $SERVER_PID 2>/dev/null; then ko "arrêt propre (SIGTERM)" "toujours en vie"; else
        wait $SERVER_PID; expect "arrêt propre (SIGTERM, code 0)" "0" "$?"; fi
    SERVER_PID=""
    grep -q "FLith est arrêté" server.log && ok "message d'arrêt dans le journal" || ko "message d'arrêt" "absent"

    # Port occupé par le backend : -d doit échouer, dire pourquoi et ne pas laisser de fichier PID.
    BUSY=$("$FLITH" start "$BACKEND_PORT" -d 2>&1); expect "mode démon : port occupé -> code 1" "1" "$?"
    case "$BUSY" in *"$BACKEND_PORT est déjà utilisé"*) ok "mode démon : raison de l'échec affichée" ;; *) ko "mode démon : raison de l'échec" "$BUSY" ;; esac
    [ ! -f flith.pid ] && ok "mode démon : pas de fichier PID après un échec" || ko "fichier PID" "laissé après un échec"

    # Aucune attente : quand la commande rend la main, le serveur répond déjà.
    "$FLITH" start -d > /dev/null 2>&1; expect "mode démon : démarrage" "0" "$?"
    "$FLITH" health "$PORT" > /dev/null 2>&1 && ok "mode démon : serveur joignable" || ko "mode démon" "injoignable"
    [ -f flith.pid ] && ok "fichier PID créé" || ko "fichier PID" "absent"
    "$FLITH" stop >/dev/null 2>&1; expect "flith stop" "0" "$?"
    [ ! -f flith.pid ] && ok "fichier PID supprimé" || ko "fichier PID" "toujours présent"
fi

echo
echo "Résultat : $PASS réussi(s), $FAIL échec(s)"
[ $FAIL -eq 0 ] || { echo "--- journal du serveur ---"; tail -40 "$WORK/site/server.log" 2>/dev/null; exit 1; }
