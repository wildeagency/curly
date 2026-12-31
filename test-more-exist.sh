#!/usr/bin/env bash
# A list that stops early gets one line on stderr; the body and exit code stay as they were.
# Runs real curl against a local server. Run: ./test-more-exist.sh [path-to-curly]
set -uo pipefail
CURLY="${1:-./curly}"
[ -x "$CURLY" ] || { echo "not executable: $CURLY" >&2; exit 2; }
T=$(mktemp -d); SRV=""; trap '[ -n "$SRV" ] && kill "$SRV" 2>/dev/null; rm -rf "$T"' EXIT
cat > "$T/s.py" <<'PY'
import http.server
N=('Link','</x?offset=2>; rel="next"'); P=('Link','</x?offset=0>; rel="prev"')
R={'/cut':(200,[('X-Total-Count','359'),('X-Returned-Count','105'),('X-Truncated','true'),('X-Truncated-Reason','response ceiling'),N]),
 '/page':(200,[('X-Total-Count','9'),N]),'/last':(200,[('X-Total-Count','9'),P]),'/plain':(200,[]),'/linkonly':(200,[N]),
 '/bad':(404,[]),'/redir':(302,[('X-Total-Count','9'),N,('Location','/plain')])}
class H(http.server.BaseHTTPRequestHandler):
  def do_GET(self):
    c,h=R[self.path]; self.send_response(c)
    for k,v in h: self.send_header(k,v)
    self.send_header('Content-Length','4'); self.end_headers(); self.wfile.write(b'[1]\n')
  def log_message(self,*a): pass
s=http.server.HTTPServer(('127.0.0.1',0),H); print(s.server_port,flush=True); s.serve_forever()
PY
python3 "$T/s.py" > "$T/port" & SRV=$!
for _ in $(seq 50); do [ -s "$T/port" ] && break; sleep 0.1; done
printf 'services:\n  p: { host: "http://127.0.0.1:%s", auth: none }\n' "$(cat "$T/port")" > "$T/c.yaml"
export CURLY_YAML="$T/c.yaml"
pass=0 fail=0
check() { if [ "$2" = "$3" ]; then pass=$((pass+1)); printf 'ok   %s\n' "$1"; else fail=$((fail+1)); printf 'FAIL %s — expected [%s], got [%s]\n' "$1" "$2" "$3"; fi; }
err() { { "$CURLY" p "$@" >/dev/null; } 2>&1; }
check "1 cut page names the count, the reason and the next page" 'curly: not the whole list, 105 of 359; the server cut it short (response ceiling). Next page: /x?offset=2' "$(err /cut)"
check "2 ordinary page with more after it" 'curly: not the whole list, 9 in total. Next page: /x?offset=2' "$(err /page)"
check "3 last page is silent" "" "$(err /last)"
check "4 no list headers is silent" "" "$(err /plain)"
check "5 a next link without a total is silent" "" "$(err /linkonly)"
check "6 the body is untouched" "[1]" "$("$CURLY" p /cut 2>/dev/null)"
check "7 a redirect's headers do not count" "" "$(err /redir -L)"
check "8 the caller's own -D wins" "|yes" "$(err /cut -D "$T/h")|$(grep -qi '^x-total-count: 359' "$T/h" && echo yes)"
"$CURLY" p /bad >/dev/null 2>&1; check "9 an HTTP error still exits 22" "22" "$?"
"$CURLY" p /cut >/dev/null 2>&1; check "10 a cut page still exits 0" "0" "$?"
# Codex's macOS sandbox refuses to open /dev/fd/N for writing. The notice may be lost, the answer may not.
if command -v sandbox-exec >/dev/null; then
  boxed() { sandbox-exec -p '(version 1)(allow default)(deny file-write* (regex #"^/dev/fd/"))' "$@"; }
  check "11 the sandbox used here really refuses the header pipe" "refused" "$(boxed bash -c ': > >(cat)' 2>/dev/null && echo open || echo refused)"
  for b in /bin/bash bash; do
    check "12 no header pipe: the answer still comes ($b)" "[1]|0" "$(boxed "$b" "$CURLY" p /cut 2>/dev/null)|$(boxed "$b" "$CURLY" p /cut >/dev/null 2>&1; echo $?)"
    check "13 no header pipe: an HTTP error still exits 22 ($b)" "22" "$(boxed "$b" "$CURLY" p /bad >/dev/null 2>&1; echo $?)"
    check "14 outside it the notice still comes ($b)" 'curly: not the whole list, 9 in total. Next page: /x?offset=2' "$({ "$b" "$CURLY" p /page >/dev/null; } 2>&1)"
  done
else echo "skip 11-14: no sandbox-exec here"; fi
echo "$pass passed, $fail failed"; [ "$fail" = 0 ]
