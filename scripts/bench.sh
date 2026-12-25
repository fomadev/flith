#!/usr/bin/env bash
# ==============================================================================
#  FLith - Mesures de performance (Linux, bash 5, ApacheBench)
#
#  Mesure la taille, le démarrage, la mémoire, les descripteurs, le débit et la
#  latence. Chaque valeur est la médiane de plusieurs tours. Avec un second
#  exécutable, les deux sont mesurés en alternance, sur la même machine.
#
#  Utilisation : scripts/bench.sh [flith] [flith de référence]
#  Réglages    : ROUNDS=5 SECONDS_PER_RUN=2 CONCURRENCY=50 BENCH_PORT=18990
#
#  Le client tourne sur la même machine et n'utilise qu'un cœur : ce sont des
#  valeurs pour comparer des versions, pas la limite du serveur.
# ==============================================================================

set -u
export LC_ALL=C

die() { echo "$1" >&2; exit 1; }

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NEW="$(realpath "${1:-$ROOT/bin/flith}")"
OLD="${2:+$(realpath "$2")}"
ROUNDS=${ROUNDS:-5}
DURATION=${SECONDS_PER_RUN:-2}
CONCURRENCY=${CONCURRENCY:-50}
PORT=${BENCH_PORT:-18990}
BASE="http://127.0.0.1:$PORT"

[ -r /proc/self/status ] && [ -n "${EPOCHREALTIME:-}" ] || die "Linux et bash 5 sont nécessaires."
command -v ab >/dev/null || die "ApacheBench est nécessaire (paquet apache2-utils)."
for B in "$NEW" $OLD; do [ -x "$B" ] || die "Exécutable introuvable : $B (lancez make)"; done
(exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null && die "Le port $PORT est occupé (BENCH_PORT=... pour en changer)."

WORK="$(mktemp -d)"
PID=""
stop() { [ -n "$PID" ] && kill "$PID" 2>/dev/null && wait "$PID" 2>/dev/null; PID=""; }
trap 'stop; rm -rf "$WORK"' EXIT

mkdir -p "$WORK/public"
printf 'PORT=%s\nACCESS_LOG=0\n' "$PORT" > "$WORK/flith.conf"
head -c 1024 /dev/zero | tr '\0' 'a' > "$WORK/public/1k.html"
head -c 1048576 /dev/urandom > "$WORK/public/1m.bin"
cd "$WORK" || exit 1

now_us() { local t=$EPOCHREALTIME; echo "${t/./}"; }
note()   { echo "$2" >> "$WORK/$1"; }                 # note fichier valeur
median() { [ -s "$WORK/$1" ] && sort -n "$WORK/$1" | awk '{ v[NR] = $1 } END { print v[int((NR + 1) / 2)] }'; }
status() { awk -v k="$1:" '$1 == k { print $2 }' "/proc/$PID/status"; }

start() { # start exécutable clé
    local t0; t0=$(now_us)
    "$1" start > "$WORK/server.log" 2>&1 & PID=$!
    until (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null; do
        kill -0 "$PID" 2>/dev/null || { cat "$WORK/server.log" >&2; die "Le serveur n'a pas démarré."; }
    done
    note "$2.start" "$(( $(now_us) - t0 ))"
}

load() { # load clé scénario options... url
    local key=$1 name=$2; shift 2
    ab -q -r -t "$DURATION" -n 5000000 -c "$CONCURRENCY" -e "$WORK/pct.csv" "$@" > "$WORK/ab.txt" 2>&1 \
        || { cat "$WORK/ab.txt" >&2; die "ApacheBench a échoué ($name)."; }
    local bad; bad=$(awk '/^Failed requests:/ { f = $3 } /^Non-2xx responses:/ { n = $3 } END { print f + n }' "$WORK/ab.txt")
    [ "$bad" = 0 ] || note "$key.errors" "$bad"
    note "$key.$name.rps" "$(awk '/^Requests per second:/ { print $4 }' "$WORK/ab.txt")"
    note "$key.$name.p50" "$(awk -F, '$1 == 50 { print $2 }' "$WORK/pct.csv")"
    note "$key.$name.p99" "$(awk -F, '$1 == 99 { print $2 }' "$WORK/pct.csv")"
}

round() { # round exécutable clé
    start "$1" "$2"
    sleep 0.2
    note "$2.idle" "$(status VmRSS)"
    local fds; fds=$(ls "/proc/$PID/fd" | wc -l)
    load "$2" ka    -k "$BASE/1k.html"
    load "$2" close    "$BASE/1k.html"
    load "$2" big   -k "$BASE/1m.bin"
    note "$2.peak" "$(status VmHWM)"
    sleep 0.3
    note "$2.fds" "$(( $(ls "/proc/$PID/fd" | wc -l) - fds ))"
    stop
}

for R in $(seq 1 "$ROUNDS"); do
    echo "Tour $R/$ROUNDS..." >&2
    # L'ordre change à chaque tour, pour ne favoriser aucun des deux exécutables.
    if [ -n "$OLD" ] && [ $((R % 2)) -eq 0 ]; then round "$OLD" old; fi
    round "$NEW" new
    if [ -n "$OLD" ] && [ $((R % 2)) -eq 1 ]; then round "$OLD" old; fi
done

row() { # row libellé fichier diviseur unité
    local v
    v() { median "$1.$2" | awk -v d="$3" -v u="$4" '{ printf (d == 1 && $1 == int($1) || $1 / d >= 100) ? "%.0f %s" : "%.2f %s", $1 / d, u }'; }
    if [ -n "$OLD" ]; then echo "| $1 | $(v old "$2" "$3" "$4") | $(v new "$2" "$3" "$4") |"
    else echo "| $1 | $(v new "$2" "$3" "$4") |"; fi
}

for K in new old; do
    B=$NEW; [ $K = old ] && B=$OLD
    [ -n "$B" ] && { cp "$B" "$WORK/bin"; strip "$WORK/bin" 2>/dev/null; note "$K.size" "$(stat -c %s "$WORK/bin")"; }
done

echo
echo "- Machine : $(awk -F': ' '/^model name/ { print $2; exit }' /proc/cpuinfo), $(nproc) cœurs, Linux $(uname -r)"
echo "- Version : $("$NEW" version | head -1)"
echo "- Méthode : médiane de $ROUNDS tours, $DURATION s par mesure, $CONCURRENCY connexions, client sur la même machine"
echo
if [ -n "$OLD" ]; then printf '| Mesure | Référence | Actuel |\n|---|---|---|\n'; else printf '| Mesure | Valeur |\n|---|---|\n'; fi
row "Exécutable (sans symboles)"        size      1000 "Ko"
row "Démarrage"                         start     1000 "ms"
row "Mémoire au repos"                  idle      1024 "Mio"
row "Mémoire maximale en charge"        peak      1024 "Mio"
row "Descripteurs restés ouverts"       fds       1    ""
row "1 Kio, keep-alive : débit"         ka.rps    1    "req/s"
row "1 Kio, keep-alive : p50"           ka.p50    1    "ms"
row "1 Kio, keep-alive : p99"           ka.p99    1    "ms"
row "1 Kio, une connexion par requête : débit" close.rps 1 "req/s"
row "1 Kio, une connexion par requête : p99"   close.p99 1 "ms"
row "1 Mio, keep-alive : débit"         big.rps   1    "req/s"
row "1 Mio, keep-alive : p99"           big.p99   1    "ms"

for K in new old; do
    [ -s "$WORK/$K.errors" ] && { echo; echo "ATTENTION : requêtes en erreur ($K) : $(paste -sd' ' "$WORK/$K.errors")"; RC=1; }
done
exit "${RC:-0}"
