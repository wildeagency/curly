#!/usr/bin/env bash
# install.sh must leave `curly` reachable from a new terminal, or say how to do it.
# Hermetic: the binary comes from this checkout by file://, yq and jq from the machine.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); INSTALL=${INSTALL:-$here/install.sh}
t=$(cd "$(mktemp -d)" && pwd -P); trap 'rm -rf "$t"' EXIT
fails=0
ok() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails+1)); fi; }
inst() { h="$t/$1"; mkdir -p "$h"; out=$(cd "$h" && env -i HOME="$h" PATH="$PATH" SHELL="$2" RAW="file://$here" "${@:3}" sh "$INSTALL" </dev/null 2>&1); }
wired() { grep -qF "export PATH=\"$h/.local/bin:\$PATH\"" "$1" 2>/dev/null; }
if [ "$(uname -s)" = Darwin ]; then bashrc=.bash_profile; else bashrc=.bashrc; fi

inst zsh /bin/zsh;      ok "empty home, zsh: .zshrc created" 'wired "$h/.zshrc"'
ok "says what to do now" '[[ "$out" == *"export PATH="* ]]'
inst zsh /bin/zsh;      ok "second run adds nothing" '[ "$(grep -c "export PATH" "$h/.zshrc")" = 1 ]'
inst bash /bin/bash;    ok "empty home, bash: $bashrc created" 'wired "$h/$bashrc"'
mkdir -p "$t/other"; echo '# mine' > "$t/other/.bashrc"
inst other /bin/zsh;    ok "zsh with only a .bashrc: both wired" 'wired "$h/.zshrc" && wired "$h/.bashrc"'
ok "what was there is kept" 'grep -q "# mine" "$h/.bashrc"'
inst fish /usr/bin/fish; ok "fish: prints the exact line" '[[ "$out" == *"fish_add_path \"$h/.local/bin\""* ]]'
ok "fish: no file made" '[ ! -e "$h/.zshrc" ] && [ ! -e "$h/$bashrc" ]'
mkdir -p "$t/ro/.zshrc" # a directory: the write must fail
inst ro /bin/zsh;       ok "unwritable: prints the line, still installs" '[[ "$out" == *"not on your PATH yet"* ]] && [ -x "$h/.local/bin/curly" ]'
inst nopath /bin/zsh NO_PATH=1; ok "NO_PATH=1 leaves files alone" '[ ! -e "$h/.zshrc" ] && [ ! -e "$h/$bashrc" ]'
mkdir -p "$t/prof"; echo '# mine' > "$t/prof/.profile"
if [ "$bashrc" = .bash_profile ]; then inst prof /bin/bash; ok "bash on macOS: an existing .profile is not hidden" 'wired "$h/.profile" && [ ! -e "$h/.bash_profile" ]'; fi
[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
