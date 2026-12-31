#!/usr/bin/env bash
# X-Created-Lane: who is calling, for protocol.supply's "Created by". Asserts the headers curly
# hands curl (a shim), so no network is involved. Run: ./test-created-lane.sh [path-to-curly]
set -uo pipefail
CURLY="${1:-./curly}"
[ -x "$CURLY" ] || { echo "not executable: $CURLY" >&2; exit 2; }
CURLY=$(cd "$(dirname "$CURLY")" && pwd)/$(basename "$CURLY")
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cat > "$T/curl" <<'SH'
#!/usr/bin/env bash
prev=""
for a in "$@"; do
  case "$prev" in -K) sed -n 's/^header = "\(.*\)"$/\1/p' "$a" ;; -H|--header) printf '%s\n' "$a" ;; esac
  case "$a" in -H?*) printf '%s\n' "${a#-H}" ;; --header=*) printf '%s\n' "${a#--header=}" ;; esac
  prev=$a
done
echo CALLED
SH
chmod +x "$T/curl"
cat > "$T/plain.yaml" <<'YAML'
services:
  protocol: { host: "https://api.protocol.supply", auth: none }
  mine:     { host: "https://api.protocol.supply", auth: none }
  other:    { host: "https://api.example.com", auth: none }
  lookalike: { host: "https://api.protocol.supply.example.com", auth: none }
YAML
cat > "$T/mapped.yaml" <<'YAML'
services:
  protocol: { host: "https://api.protocol.supply", auth: none, headers: { X-Created-Lane: "${CREATED_LANE}" } }
YAML
pass=0 fail=0
# lane <config> [VAR=value...] -- <curly args...> : the lane headers sent, joined; "none" when the call went out without one
lane() {
  local cfg=$1 vars=() out; shift
  while [ "$1" != -- ]; do vars+=("$1"); shift; done; shift
  out=$(env -u CREATED_LANE -u CLAUDECODE -u CODEX_THREAD_ID -u CODEX_SANDBOX ${vars[@]+"${vars[@]}"} \
    CURLY_YAML="$T/$cfg.yaml" PATH="$T:$PATH" "$CURLY" "$@" 2>&1)
  case "$out" in *CALLED*) ;; *) echo "curl never ran: $out"; return ;; esac
  out=$(printf '%s\n' "$out" | grep -i '^x-created-lane' | sed 's/^[^:]*: *//' | paste -sd, -)
  echo "${out:-none}"
}
is() { if [ "$2" = "$3" ]; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1: want [$2], got [$3]"; fi; }
P=(-- protocol /impulse -X POST -d '{}')

for c in plain mapped; do
  is "$c: set" dev.protocol "$(lane $c CREATED_LANE=dev.protocol "${P[@]}")"
  is "$c: set wins over the program" dev "$(lane $c CREATED_LANE=dev CLAUDECODE=1 "${P[@]}")"
  is "$c: unset inside Claude Code" claude-code "$(lane $c CLAUDECODE=1 "${P[@]}")"
  is "$c: empty inside Claude Code" claude-code "$(lane $c CREATED_LANE= CLAUDECODE=1 "${P[@]}")"
  is "$c: unset inside Codex" codex "$(lane $c CODEX_THREAD_ID=t1 "${P[@]}")"
  is "$c: Codex sandbox" codex "$(lane $c CODEX_SANDBOX=seatbelt "${P[@]}")"
  is "$c: Codex started from Claude Code" codex "$(lane $c CLAUDECODE=1 CODEX_THREAD_ID=t1 "${P[@]}")"
  is "$c: unset in a plain shell" none "$(lane $c "${P[@]}")"
  is "$c: caller -H wins, sent once" mine "$(lane $c CREATED_LANE=dev CLAUDECODE=1 "${P[@]}" -H 'X-Created-Lane: mine')"
  is "$c: caller joined -H wins" mine "$(lane $c CREATED_LANE=dev "${P[@]}" '-Hx-created-lane: mine')"
  is "$c: caller --header= wins" mine "$(lane $c CREATED_LANE=dev "${P[@]}" '--header=X-Created-Lane: mine')"
  is "$c: handle+lane, any case" dathan+dev "$(lane $c 'CREATED_LANE=@Dathan+Dev' "${P[@]}")"
  # A name the server would refuse is left out, and the call still goes.
  for bad in session:x 'a b' -dev dathan+ a+b+c 'dév' "$(printf 'a%.0s' {1..81})" $'dev\nX-Evil: 1'; do
    is "$c: unusable $(printf '%q' "${bad:0:12}")" none "$(lane $c "CREATED_LANE=$bad" CLAUDECODE=1 "${P[@]}")"
  done
  is "$c: 80 characters is fine" "$(printf 'a%.0s' {1..80})" "$(lane $c "CREATED_LANE=$(printf 'a%.0s' {1..80})" "${P[@]}")"
done
is "another service name on protocol.supply" claude-code "$(lane plain CLAUDECODE=1 -- mine /x)"
is "any other API gets nothing" none "$(lane plain CREATED_LANE=dev CLAUDECODE=1 -- other /x)"
is "a lookalike host gets nothing" none "$(lane plain CREATED_LANE=dev CLAUDECODE=1 -- lookalike /x)"
echo "$pass passed, $fail failed"; [ "$fail" = 0 ]
