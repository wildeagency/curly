#!/usr/bin/env bash
# Default User-Agent: curly/<version> (<caller>) unless the service config or the caller
# sets one. Asserts the argv curly hands curl (a shim), so no network is involved.
# Run: ./test-user-agent.sh [path-to-curly]   (defaults to ./curly)
set -uo pipefail
CURLY="${1:-./curly}"
[ -x "$CURLY" ] || { echo "not executable: $CURLY" >&2; exit 2; }
CURLY=$(cd "$(dirname "$CURLY")" && pwd)/$(basename "$CURLY")
SHIM=$(mktemp -d); trap 'rm -rf "$SHIM"' EXIT
printf '#!/usr/bin/env bash\nprev=""; for a in "$@"; do [ "$prev" = "-A" ] && echo "UA:$a"; prev=$a; done\n' > "$SHIM/curl"; chmod +x "$SHIM/curl"
cat > "$SHIM/curly.yaml" <<YAML
services:
  p: { host: "http://127.0.0.1:1", auth: bearer, token: "tok_SENTINEL" }
  u: { host: "http://127.0.0.1:1", auth: bearer, token: "tok_SENTINEL", user_agent: "svc-agent/9" }
YAML
run() { CURLY_YAML="$SHIM/curly.yaml" PATH="$SHIM:$PATH" "$@" 2>/dev/null; }
pass=0 fail=0
check() { if [ "$2" = "$3" ]; then pass=$((pass+1)); printf 'ok   %s\n' "$1"; else fail=$((fail+1)); printf 'FAIL %s — expected [%s], got [%s]\n' "$1" "$2" "$3"; fi; }
V=$(sed -n 's/^CURLY_VERSION="\([^"]*\)".*/\1/p' "$CURLY")

# A caller script: its basename names the caller, even when run through bash.
printf '#!/usr/bin/env bash\n"$@"\n' > "$SHIM/review-done-rows.sh"; chmod +x "$SHIM/review-done-rows.sh"
check "1 script caller is named" "UA:curly/$V (review-done-rows.sh)" "$(run bash "$SHIM/review-done-rows.sh" "$CURLY" p /x)"
check "2 CURLY_UA wins over the parent" "UA:curly/$V (my-job)" "$(CURLY_UA=my-job run bash "$SHIM/review-done-rows.sh" "$CURLY" p /x)"
check "3 CURLY_UA is sanitised" "UA:curly/$V (a_b_c)" "$(CURLY_UA='a b;c' run "$CURLY" p /x)"
check "4 service user_agent wins" "UA:svc-agent/9" "$(run "$CURLY" u /x)"
check "5 caller -A wins (only the caller's)" "UA:mine/1" "$(run "$CURLY" p /x -A mine/1)"
check "6 caller -H User-Agent wins" "" "$(run "$CURLY" p /x -H 'user-agent: mine/1')"
check "7 --user-agent= wins" "" "$(run "$CURLY" p /x --user-agent=mine/1)"
check "8 exactly one -A by default" "1" "$(run "$CURLY" p /x | grep -c '^UA:')"
# A sandbox that denies ps (rc 126) must not kill the call: the caller falls back to "shell".
mkdir -p "$SHIM/nops"; printf '#!/usr/bin/env bash\nexit 126\n' > "$SHIM/nops/ps"; chmod +x "$SHIM/nops/ps"
check "9 ps denied still calls curl" "UA:curly/$V (shell)" "$(CURLY_YAML="$SHIM/curly.yaml" PATH="$SHIM/nops:$SHIM:$PATH" "$CURLY" p /x 2>/dev/null)"
echo "$pass passed, $fail failed"; [ "$fail" = 0 ]
