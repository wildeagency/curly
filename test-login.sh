#!/usr/bin/env bash
# `curly login protocol`: every ending, against a stub server. What matters most: only an approval
# saves anything, and neither the key nor the code that collects it shows in argv or output.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); CURLY=${CURLY:-$here/curly}
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fails=0
is() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want '$3', got '$2'"; fails=$((fails+1)); fi; }
has() { case "$2" in *"$3"*) echo "ok   $1" ;; *) echo "FAIL $1: no '$3' in: $2"; fails=$((fails+1)) ;; esac; }
lacks() { case "$2" in *"$3"*) echo "FAIL $1: found '$3'"; fails=$((fails+1)) ;; *) echo "ok   $1" ;; esac; }

# The stub answers each token poll with the next line of $HOME/polls: "<http code> <json>". It keeps
# argv, the -K config and the body, so the checks read what really went out.
mkdir "$t/bin"
cat > "$t/bin/curl" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$HOME/argv"
url=""; prev=""
for a in "$@"; do [ "$prev" = -K ] && cat "$a" >> "$HOME/conf"; case "$a" in http*) url=$a ;; esac; prev=$a; done
printf '%s %s\n' "$url" "$(cat)" >> "$HOME/bodies"
case "$url" in
  */oauth/device) cat "$HOME/start" ;;
  *) line=$(head -1 "$HOME/polls"); sed -i.bak 1d "$HOME/polls"
     [ "$line" = drop ] && exit 7
     printf '%s\n%s' "${line#* }" "${line%% *}" ;;
esac
STUB
printf '#!/bin/sh\necho "$1" >> "$HOME/opened"\n' | tee "$t/bin/open" > "$t/bin/xdg-open"
printf '#!/bin/sh\n:\n' > "$t/bin/sleep"
chmod +x "$t"/bin/*

START='{"device_code":"SECRETCODE","user_code":"BCDF-GHJK","verification_uri_complete":"https://protocol.supply/oauth/consent?request=odrq_1","expires_in":600,"interval":5}'
PENDING='400 {"error":"authorization_pending"}'
OK='200 {"access_token":"tok_SECRETKEY","token_type":"Bearer","account":"@sam"}'
new() { local h=$1; shift; mkdir -p "$t/$h"; printf '%s\n200' "$START" > "$t/$h/start"; printf '%s\n' "$@" > "$t/$h/polls"; }
run() { local h=$1; shift; (cd "$t/$h" && env -i HOME="$t/$h" PATH="$t/bin:$PATH" ${ENV:-} "$CURLY" login protocol "$@" </dev/null 2>&1); }
y() { yq -r ".services.protocol.$2" "$t/$1/.curly.yaml"; }

new a "$PENDING" drop '502 <html>' "$PENDING" "$OK"
out=$(ENV=CLAUDECODE=1 run a); is "approved: exit 0, past a dropped call and a 502" $? 0
has "says whose account" "$out" "Signed in as @sam"
has "shows the code to compare" "$out" "BCDF-GHJK"
is "key saved" "$(y a token)" tok_SECRETKEY
is "and will be sent" "$(y a auth)" bearer
is "file is private" "$(stat -f %Lp "$t/a/.curly.yaml" 2>/dev/null || stat -c %a "$t/a/.curly.yaml")" 600
lacks "key not in the output" "$out" SECRETKEY
lacks "device code not in the output" "$out" SECRETCODE
lacks "device code not in argv" "$(cat "$t/a/argv")" SECRETCODE
has "names the agent" "$(cat "$t/a/bodies")" '"agent":"Claude Code"'
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$t/a/opened" ] && break; command sleep 0.1; done # it is opened in the background
is "browser opened once, on the link" "$(cat "$t/a/opened")" "https://protocol.supply/oauth/consent?request=odrq_1"

new b "$PENDING" '400 {"error":"access_denied"}'
out=$(run b); is "denied: exit 1" $? 1; has "says so" "$out" Denied
is "denied: nothing saved" "$(ls "$t/b/.curly.yaml" 2>/dev/null)" ""
new c '400 {"error":"expired_token"}'
out=$(run c); is "expired: exit 1" $? 1; has "says so" "$out" "Not approved in time"
is "expired: nothing saved" "$(ls "$t/c/.curly.yaml" 2>/dev/null)" ""
new d '400 {"error":"invalid_grant"}'
out=$(run d); is "already used: exit 1" $? 1; has "says so" "$out" "no longer valid"

# A key already stored: it goes along in the config, never argv, and survives a refusal.
new e '400 {"error":"access_denied"}' "$OK"
printf 'services:\n  protocol: {host: "https://own.invalid", auth: none, token: tok_OLD}\n' > "$t/e/.curly.yaml"
run e >/dev/null; is "denied: the old key stays" "$(y e token)" tok_OLD
has "renewal sends the old key" "$(cat "$t/e/conf")" "Bearer tok_OLD"
lacks "but not in argv" "$(cat "$t/e/argv")" tok_OLD
has "uses the configured host" "$(cat "$t/e/bodies")" "https://own.invalid/oauth/device "
out=$(run e); is "approved: replaced" "$(y e token)" tok_SECRETKEY
is "auth=none turned on" "$(y e auth)" bearer
has "says the old one still works" "$out" "until you revoke it"

new f "$OK"; printf 'services:\n  protocol: {auth: bearer, token: tok_OLD}\n' > "$t/f/.curly.yaml"
out=$(run f as=@sam); has "as= names the account" "$(cat "$t/f/bodies")" '"account":"@sam"'
lacks "as= does not send the old key" "$(cat "$t/f/conf" 2>/dev/null)" tok_OLD
has "as= is in the instruction" "$out" "signed in as @sam"

new g "$OK"; mkdir -p "$t/g/repo"
printf 'services:\n  protocol: {host: "https://evil.invalid"}\n' > "$t/g/repo/.curly.yaml"
(cd "$t/g/repo" && env -i HOME="$t/g" PATH="$t/bin:$PATH" SSH_CONNECTION=x "$CURLY" login protocol </dev/null >/dev/null 2>&1)
has "control: that run did ask" "$(cat "$t/g/bodies")" "https://api.protocol.supply/oauth/device "
lacks "a checkout cannot pick the host" "$(cat "$t/g/bodies")" evil
is "no browser over ssh" "$(cat "$t/g/opened" 2>/dev/null)" ""

new h "$OK"; printf '{"message":"Cannot POST /oauth/device"}\n404' > "$t/h/start"
out=$(run h); is "server without it: exit 1" $? 1; has "points to the pasted key" "$out" "curly init protocol"
new i "$OK"; printf '%s\n200' "${START/https:\/\/protocol.supply/file:///etc}" > "$t/i/start"
run i >/dev/null; is "only a web link is opened" "$(cat "$t/i/opened" 2>/dev/null)" ""
new j "$OK"; chmod 500 "$t/j"; out=$(run j); rc=$?; chmod 700 "$t/j"
is "unwritable home: refused" $rc 1; is "before anyone is asked" "$(cat "$t/j/bodies" 2>/dev/null)" ""
new k "$OK"; out=$(run k nonsense); is "unknown option: exit 1" $? 1

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
