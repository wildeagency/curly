#!/usr/bin/env bash
# A token added to a service that was set up with auth=none must be sent.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); CURLY=${CURLY:-$here/curly}
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fails=0
run() { (cd "$t/$1" && env -i HOME="$t/$1" PATH="$PATH" "$CURLY" "${@:2}" </dev/null 2>&1); }
auth() { yq -r ".services.\"$2\".auth" "$t/$1/.curly.yaml"; }
is() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want '$3', got '$2'"; fails=$((fails+1)); fi; }
mkdir "$t"/{a,b,c,d,e}
H=host=https://example.invalid
run a init protocol $H auth=none >/dev/null
is "no token: stays anonymous" "$(auth a protocol)" none
run a init protocol fake-tok >/dev/null
is "token added later: auth switches on" "$(auth a protocol)" bearer
run b init protocol $H auth=none >/dev/null; run b init protocol token=fake-tok >/dev/null
is "token=... form too" "$(auth b protocol)" bearer
run c init protocol fake-tok $H auth=none >/dev/null
is "auth=none asked for in the same call is kept" "$(auth c protocol)" none
run d init other $H auth=none >/dev/null; out=$(run d init other fake-tok)
is "unknown service: not guessed" "$(auth d other)" none
case "$out" in *"will not be sent"*) echo "ok   unknown service: warned" ;; *) echo "FAIL unknown service: no warning: $out"; fails=$((fails+1)) ;; esac
run e init protocol $H auth=header auth_header=X-Key >/dev/null; run e init protocol fake-tok >/dev/null
is "another auth kind is left alone" "$(auth e protocol)" header
[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
