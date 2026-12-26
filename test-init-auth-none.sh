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

# A stored token beside auth=none is a choice; only a token added now changes it.
mkdir "$t"/{f,g,h,i}
run f init protocol fake-tok $H auth=none >/dev/null
run f init protocol >/dev/null;               is "plain re-run keeps none" "$(auth f protocol)" none
run f init protocol ghost-user=u >/dev/null;  is "header-only re-run keeps none" "$(auth f protocol)" none
run f init protocol host=https://other.invalid >/dev/null; is "host change keeps none" "$(auth f protocol)" none
out=$(run d init other X-A=b); case "$out" in *"will not be sent"*) echo "FAIL warned with no token given"; fails=$((fails+1)) ;; *) echo "ok   no token given: no warning" ;; esac
run g init protocol $H auth=none >/dev/null; run g init protocol fake-tok 'X-Note=a auth=b' >/dev/null
is "auth= inside another value is not an auth choice" "$(auth g protocol)" bearer
run h init protocol $H auth=none >/dev/null; out=$(run h init protocol fake-tok auth_header=X-Key)
is "auth_header given: not guessed" "$(auth h protocol)" none
case "$out" in *"will not be sent"*) echo "ok   auth_header given: warned" ;; *) echo "FAIL auth_header given: no warning"; fails=$((fails+1)) ;; esac

# The header itself, on the wire. A stub curl records what curly hands it.
mkdir "$t/bin"
cat > "$t/bin/curl" <<'STUB'
#!/bin/sh
# curly passes headers as `-K /dev/fd/N`
while [ $# -gt 0 ]; do [ "$1" = -K ] && cat "$2" > "$HOME/sent"; shift; done
STUB
chmod +x "$t/bin/curl"
sent() { PATH="$t/bin:$PATH" run i protocol /ls >/dev/null; grep -c 'Authorization: Bearer fake-tok' "$t/i/sent"; }
run i init protocol $H auth=none >/dev/null; is "before the token: no header" "$(sent)" 0
run i init protocol fake-tok >/dev/null;     is "after the token: header sent" "$(sent)" 1

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
