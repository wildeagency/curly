#!/usr/bin/env sh
# curly install.sh: one-shot installer.
#
# Usage. Fetch it, read it, then run it. Don't pipe it into sh.
#   curl -fsSLo curly-install.sh https://raw.githubusercontent.com/wildeagency/curly/main/install.sh
#   less curly-install.sh
#   sh curly-install.sh protocol            # install, then set up protocol.supply
#   sh curly-install.sh                     # install only
#   sh curly-install.sh protocol ghost-user=user_xxx
#
# The optional trailing args are `<service> [key=value ...]` and go to
# `curly init`. That command prompts for the token with input hidden. A token
# is never an argument here: argv lands in shell history and `ps`. A bare
# second argument (no `=`) is refused for that reason.
#
# Env vars (override defaults):
#   YQ_VERSION    mikefarah yq release to install if yq v4 is missing (default pinned)
#   JQ_VERSION    jq release to install if jq is missing (default pinned)
#   PREFIX        Install dir for the curly binary (default: ~/.local/bin)
#   REPO          GitHub repo (default: wildeagency/curly)
#   BRANCH        Git branch / tag (default: main)
#   RAW           Base URL the binary is fetched from (default: built from REPO
#                 and BRANCH; file:// works, for testing a checkout)
#   NO_PATH=1     Skip adding $PREFIX to PATH in shell rc

set -eu

REPO="${REPO:-wildeagency/curly}"
BRANCH="${BRANCH:-main}"
PREFIX="${PREFIX:-$HOME/.local/bin}"
NO_PATH="${NO_PATH:-0}"
RAW="${RAW:-https://raw.githubusercontent.com/$REPO/$BRANCH}"

say() { printf '%s\n' "$*"; }
ok()  { printf '✓ %s\n' "$*"; }
warn(){ printf '! %s\n' "$*" >&2; }
die() { printf '✗ %s\n' "$*" >&2; exit 1; }
have(){ command -v "$1" >/dev/null 2>&1; }

# ─── 0. Validate args before touching anything ──────────────────────────────
SERVICE="${1:-}"
if [ -n "$SERVICE" ]; then
  case "$SERVICE" in
    *[!a-zA-Z0-9_-]*) die "bad service name '$SERVICE' (usage: sh install.sh [service [key=value ...]])" ;;
  esac
  shift
  for a in "$@"; do
    case "$a" in
      *=*) ;;
      *) die "'$SERVICE' takes key=value extras only. A bare value looks like a token, and tokens never go on the command line. curly will prompt for it with input hidden." ;;
    esac
  done
fi

# ─── 1. Dependencies ────────────────────────────────────────────────────────
# curl is the one thing we cannot fetch for you. yq (mikefarah v4) and jq are
# installed here as pinned release binaries into $PREFIX: no brew, no sudo.
# Pins: bump together with the checksum source (verified against the release's
# own checksums file, fetched over TLS from the same release).
YQ_VERSION="${YQ_VERSION:-v4.53.3}"
JQ_VERSION="${JQ_VERSION:-1.7.1}"

have curl || die "curl is required and not installed. Install it with your package manager, then re-run."

case "$(uname -s)" in
  Darwin) os=darwin; jq_os=macos ;;
  Linux)  os=linux;  jq_os=linux ;;
  *) die "unsupported OS '$(uname -s)': curly needs macOS, Linux, or WSL2 (Windows: see https://protocol.supply/@protocol/windows)" ;;
esac
case "$(uname -m)" in
  x86_64|amd64)  arch=amd64 ;;
  arm64|aarch64) arch=arm64 ;;
  *) die "unsupported CPU '$(uname -m)': need amd64 or arm64" ;;
esac

sha256_of() {
  if have sha256sum; then sha256sum "$1" | awk '{print $1}'
  elif have shasum; then shasum -a 256 "$1" | awk '{print $1}'
  else die "need sha256sum or shasum to verify downloads"; fi
}

# fetch_verified <url> <expected-sha256> <dest>
fetch_verified() {
  _t=$(mktemp)
  curl -fsSL "$1" -o "$_t" || { rm -f "$_t"; die "download failed: $1"; }
  _got=$(sha256_of "$_t")
  if [ "$_got" != "$2" ]; then
    rm -f "$_t"
    die "checksum mismatch for $1 (expected $2, got $_got). Nothing installed."
  fi
  chmod +x "$_t"
  mv "$_t" "$3"
}

# Is the yq we would run mikefarah v4? (Ubuntu's apt "yq" is the python one.)
yq_ok() {
  PATH="$PREFIX:$PATH" yq --version 2>&1 | grep -q 'mikefarah.*version v\{0,1\}4\.'
}
jq_ok() { PATH="$PREFIX:$PATH" command -v jq >/dev/null 2>&1; }

mkdir -p "$PREFIX"

if ! yq_ok; then
  base="https://github.com/mikefarah/yq/releases/download/$YQ_VERSION"
  # `checksums` lists every hash per file; `checksums_hashes_order` names the
  # columns. Take the SHA-256 one by position rather than hard-coding it.
  col=$(curl -fsSL "$base/checksums_hashes_order" | awk '$1=="SHA-256"{print NR+1}')
  [ -n "$col" ] || die "could not read yq checksums_hashes_order from $base"
  want=$(curl -fsSL "$base/checksums" | awk -v n="yq_${os}_${arch}" -v c="$col" '$1==n{print $c}')
  case "$want" in
    [0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]*) ;;
    *) die "no yq checksum for yq_${os}_${arch} in $base/checksums" ;;
  esac
  say "→ installing yq $YQ_VERSION (mikefarah) to $PREFIX"
  fetch_verified "$base/yq_${os}_${arch}" "$want" "$PREFIX/yq"
  ok "installed: $PREFIX/yq ($YQ_VERSION, sha256 verified)"
fi

if ! jq_ok; then
  base="https://github.com/jqlang/jq/releases/download/jq-$JQ_VERSION"
  want=$(curl -fsSL "$base/sha256sum.txt" | awk -v n="jq-${jq_os}-${arch}" '$2==n{print $1}')
  case "$want" in
    [0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]*) ;;
    *) die "no jq checksum for jq-${jq_os}-${arch} in $base/sha256sum.txt" ;;
  esac
  say "→ installing jq $JQ_VERSION to $PREFIX"
  fetch_verified "$base/jq-${jq_os}-${arch}" "$want" "$PREFIX/jq"
  ok "installed: $PREFIX/jq ($JQ_VERSION, sha256 verified)"
fi

# Everything below (and curly itself) should see $PREFIX first.
ORIG_PATH="${PATH:-}"
PATH="$PREFIX:$PATH"
export PATH
yq_ok || die "yq is still not mikefarah v4 after install"
ok "deps: curl yq jq"

# ─── 2. Drop the curly binary ───────────────────────────────────────────────
mkdir -p "$PREFIX"
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT
curl -fsSL "$RAW/curly" -o "$TMP" || die "download failed: $RAW/curly"
chmod +x "$TMP"
mv "$TMP" "$PREFIX/curly"
ok "installed: $PREFIX/curly"
CURLY="$PREFIX/curly"

# ─── 3. PATH wiring ─────────────────────────────────────────────────────────
case ":${ORIG_PATH:-}:" in
  *":$PREFIX:"*) on_path=1 ;;
  *) on_path=0 ;;
esac

# The startup file a new terminal reads for this person's login shell, or
# nothing for a shell whose syntax we do not write (fish, tcsh, ...).
login_rc() {
  case "${SHELL:-}" in
    */zsh) printf '%s\n' "${ZDOTDIR:-$HOME}/.zshrc" ;;
    */bash)
      # macOS opens login shells: bash then reads only the first of these.
      if [ "$os" = darwin ]; then
        for f in "$HOME/.bash_profile" "$HOME/.bash_login" "$HOME/.profile"; do
          [ -f "$f" ] && { printf '%s\n' "$f"; return; }
        done
        printf '%s\n' "$HOME/.bash_profile"
      else
        printf '%s\n' "$HOME/.bashrc"
      fi ;;
  esac
}

# wire_path <file>: add $PREFIX to PATH there, creating the file if needed.
wire_path() {
  if [ -f "$1" ] && grep -qF "$PREFIX" "$1"; then return 0; fi
  # shellcheck disable=SC2016  # $PATH must stay literal in the rc file
  { printf '\n%s\nexport PATH="%s:$PATH"\n' '# Added by curly install.sh' "$PREFIX" >> "$1"; } 2>/dev/null || return 1
  ok "PATH wired in $1"
}

if [ "$on_path" -eq 0 ] && [ "$NO_PATH" != "1" ]; then
  login=$(login_rc)
  for rc in "$HOME/.zshrc" "$HOME/.bashrc"; do
    if [ -f "$rc" ] && [ "$rc" != "$login" ]; then
      wire_path "$rc" || warn "could not write $rc"
    fi
  done
  if [ -n "$login" ] && wire_path "$login"; then
    warn "Open a new terminal, or run this in the current one: export PATH=\"$PREFIX:\$PATH\""
  else
    warn "curly is not on your PATH yet. Add this line to your shell's startup file:"
    case "${SHELL:-}" in
      */fish) warn "  fish_add_path \"$PREFIX\"" ;;
      *)      warn "  export PATH=\"$PREFIX:\$PATH\"" ;;
    esac
  fi
fi

# ─── 4. Configure the named service (hidden token prompt) ───────────────────
# No starter YAML: `curly init` creates ~/.curly.yaml at chmod 600 with only
# the services you name. A template full of placeholders sends junk headers.
INIT_RAN=0
if [ -n "$SERVICE" ]; then
  say
  if [ "$SERVICE" = protocol ]; then
    say "To sign in from your browser instead of pasting a key, leave the prompt blank, then run: curly login protocol"
    say "Or get a key: sign in at https://protocol.supply/api-keys → New key, then copy it."
  fi
  say "→ curly init $SERVICE${1:+ $*}"
  if [ -t 0 ] && [ -t 1 ]; then
    "$CURLY" init "$SERVICE" "$@" && INIT_RAN=1
  elif [ -t 1 ] && (: </dev/tty) 2>/dev/null; then
    # stdin is not a terminal (piped in?): read the hidden prompt from the tty.
    "$CURLY" init "$SERVICE" "$@" </dev/tty && INIT_RAN=1
  else
    warn "No terminal to prompt on. Run this yourself, in a terminal you control:"
    warn "  curly init $SERVICE${1:+ $*}"
  fi
fi

# ─── 5. Doctor ──────────────────────────────────────────────────────────────
say
"$CURLY" doctor || true
say
if [ "$SERVICE" = protocol ] && [ "$INIT_RAN" -eq 1 ]; then
  say "Try:   curly protocol bootstrap"
  say "Next:  wire your agent. See https://protocol.supply/@protocol/onboarding"
elif [ -z "$SERVICE" ]; then
  say "Next:  curly init <service>   (e.g. curly init protocol; it prompts for the token, hidden)"
fi
