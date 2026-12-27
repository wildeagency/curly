#!/usr/bin/env bash
# `curly doctor` on a service set up without a token (auth: none): it is anonymous,
# not broken. Say so, check that the host answers, exit 0. Hermetic: curl is a stub.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); CURLY=${CURLY:-$here/curly}
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fails=0; mkdir "$t/bin"
has() { case "$2" in *"$3"*) echo "ok   $1" ;; *) echo "FAIL $1: no '$3' in: $2"; fails=$((fails+1)) ;; esac; }
is() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want '$3', got '$2'"; fails=$((fails+1)); fi; }
# Every authenticated path answers 401; the root answers 200; STUB_DOWN refuses the connection.
cat > "$t/bin/curl" <<'STUB'
#!/bin/sh
[ -n "${STUB_DOWN:-}" ] && exit 7
code=200
for a in "$@"; do case "$a" in */impulse/mine*|*/getMe|*/v1/models|*/private) code=401 ;; esac; done
printf '{}\n__CURLY_HTTP__%s' "$code"
STUB
chmod +x "$t/bin/curl"
doc() { printf '%s\n' "$1" > "$t/c.yaml"; chmod 600 "$t/c.yaml"; shift; out=$(env HOME="$t" CURLY_YAML="$t/c.yaml" PATH="$t/bin:$PATH" "$@" "$CURLY" doctor 2>&1); rc=$?; }
P='services: {protocol: {host: "https://api.protocol.supply", auth: none}}'
doc "$P" env;             has "anonymous is named" "$out" "anonymous"; has "host answered" "$out" "HTTP 200"; is "exit 0" "$rc" 0
doc "$P" env STUB_DOWN=1; has "a dead host is reported" "$out" "unreachable"
# Controls: a credential that lives outside `token` is still tested.
doc 'services: {tg: {host: "https://api.telegram.org/bot1:x", auth: none}}' env; has "token in the host" "$out" INVALID; is "exit 1" "$rc" 1
doc 'services: {an: {host: "https://api.anthropic.com", auth: none, headers: {x-api-key: k}}}' env; has "key in a header" "$out" INVALID
doc 'services: {o: {host: "https://example.invalid", auth: none, check: /private}}' env; has "a check the owner set" "$out" INVALID
doc 'services: {protocol: {host: "https://api.protocol.supply", auth: bearer, token: bad}}' env; has "a bad token" "$out" INVALID; is "exit 1 on a bad token" "$rc" 1
[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
