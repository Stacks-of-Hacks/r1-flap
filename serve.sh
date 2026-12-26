#!/bin/sh
# flap for r1 — serve the game on this computer and mint a fresh creations QR for it.
#
#   ~/Projects/r1-game/serve.sh
#
# Starts a local static server and a Cloudflare quick tunnel (https), writes qr.png
# for the new address, prints both addresses, and stays up until Ctrl-C.
#
# Everything here uses only tools that ship with macOS (sh, python3, curl, lsof,
# ipconfig) plus bin/cloudflared. make_qr.py / make_icon.py are stdlib-only python,
# so no virtualenv or pip install is needed.
set -u

DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
cd "$DIR" || exit 1
PORT=${PORT:-8765}

say() { echo "$@"; }
fail() { echo "serve.sh: $*" >&2; }

# --- python3 ---------------------------------------------------------------
PY=""
if command -v python3 >/dev/null 2>&1; then
  PY=$(command -v python3)
elif [ -x /usr/bin/python3 ]; then
  PY=/usr/bin/python3
fi
if [ -z "$PY" ]; then
  fail "no python3 found. Install Apple's command line tools with:  xcode-select --install"
  exit 1
fi

# --- helpers we need -------------------------------------------------------
if [ ! -f "$DIR/make_qr.py" ]; then
  fail "helper $DIR/make_qr.py is missing, so the QR code cannot be made."
  fail "restore it (for example from a backup) and run serve.sh again."
  exit 1
fi

if [ ! -f "$DIR/bin/cloudflared" ]; then
  fail "bin/cloudflared is missing, so there is no public https address to give the r1."
  fail "run this one command to download it, then run serve.sh again:"
  fail "  mkdir -p \"$DIR/bin\" && curl -fL -o \"$DIR/bin/cloudflared.tgz\" https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-darwin-amd64.tgz && tar -xzf \"$DIR/bin/cloudflared.tgz\" -C \"$DIR/bin\" cloudflared && rm \"$DIR/bin/cloudflared.tgz\" && chmod +x \"$DIR/bin/cloudflared\""
  exit 1
fi
if [ ! -x "$DIR/bin/cloudflared" ]; then
  chmod +x "$DIR/bin/cloudflared" || { fail "bin/cloudflared is not executable and could not be made executable."; exit 1; }
fi

# --- is an older copy of this script (or its server) still around? ---------
# We only ever stop processes that clearly belong to this folder: a serve.sh in
# $DIR, a python http.server whose working directory is $DIR, or cloudflared
# started from $DIR. Anything else on port $PORT is reported, not killed.

cwd_of() {
  lsof -a -p "$1" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | head -1
}

# $$ and its parent chain (e.g. the zsh that ran "cd r1-game && ./serve.sh")
# are never treated as an "old" copy of this script.
SELF_PIDS=" $$ "
_p=$PPID
_n=0
while [ -n "$_p" ] && [ "$_p" != "0" ] && [ "$_p" != "1" ] && [ "$_n" -lt 20 ]; do
  SELF_PIDS="$SELF_PIDS$_p "
  _p=$(ps -o ppid= -p "$_p" 2>/dev/null | tr -d ' ')
  _n=$((_n + 1))
done

is_self() {
  case "$SELF_PIDS" in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

old_serve_pids() {
  ps -axo pid=,command= | while read -r pid cmd; do
    is_self "$pid" && continue
    case "$cmd" in
      *serve.sh*)
        # skip subshells of a serve.sh (their parent is serve.sh itself)
        pp=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
        pcmd=$(ps -p "$pp" -o command= 2>/dev/null || true)
        case "$pcmd" in *serve.sh*) continue ;; esac
        case "$cmd" in
          *"$DIR/serve.sh"*) echo "$pid" ;;
          *)
            c=$(cwd_of "$pid")
            if [ "$c" = "$DIR" ]; then echo "$pid"; fi
            ;;
        esac
        ;;
    esac
  done
}

port_owner_pid() {
  lsof -nP -iTCP:"$PORT" -sTCP:LISTEN -Fp 2>/dev/null | sed -n 's/^p//p' | head -1
}

owner_desc() {
  ps -p "$1" -o pid=,command= 2>/dev/null | sed 's/^ *//'
}

OLD=$(old_serve_pids | tr '\n' ' ')
OLD=$(echo "$OLD" | sed 's/^ *//; s/ *$//')
if [ -n "$OLD" ]; then
  say "Stopping the previous flap server from this folder (serve.sh pid $OLD) so two copies do not fight over port $PORT."
  for p in $OLD; do kill "$p" 2>/dev/null || true; done
  i=0
  while [ "$i" -lt 20 ]; do
    [ -z "$(old_serve_pids)" ] && [ -z "$(port_owner_pid)" ] && break
    sleep 0.25
    i=$((i + 1))
  done
fi

# leftover cloudflared that was started from this folder (e.g. old serve.sh died without cleanup)
leftover_cf_pids() {
  ps -axo pid=,command= | grep -F cloudflared | grep -v grep | while read -r pid cmd; do
    is_self "$pid" && continue
    c=$(cwd_of "$pid")
    if [ "$c" = "$DIR" ]; then echo "$pid"; fi
  done
}
leftover_cf=$(leftover_cf_pids)
CF_LIST=$(echo "$leftover_cf" | tr '\n' ' ' | sed 's/^ *//; s/ *$//')
if [ -n "$CF_LIST" ] && [ -z "$(old_serve_pids)" ]; then
  say "Stopping leftover cloudflared from this folder (pid $CF_LIST)."
  for p in $CF_LIST; do kill "$p" 2>/dev/null || true; done
  sleep 0.5
fi

# --- port check -------------------------------------------------------------
LISTENER=$(port_owner_pid)
if [ -n "$LISTENER" ]; then
  lcwd=$(cwd_of "$LISTENER")
  if [ "$lcwd" = "$DIR" ]; then
    say "Stopping an old game server from this folder that was still holding port $PORT (pid $LISTENER)."
    kill "$LISTENER" 2>/dev/null || true
    i=0
    while [ "$i" -lt 20 ] && [ -n "$(port_owner_pid)" ]; do sleep 0.25; i=$((i + 1)); done
  fi
fi
LISTENER=$(port_owner_pid)
if [ -n "$LISTENER" ]; then
  LISTENER_DESC=$(owner_desc "$LISTENER")
  fail "port $PORT is already in use by another program, so the game server was not started:"
  fail "  $LISTENER_DESC"
  fail "stop it and run serve.sh again (  kill $LISTENER  ), or pick another port:  PORT=$((PORT + 1)) serve.sh"
  exit 1
fi

# --- start the local server -------------------------------------------------
"$PY" -m http.server "$PORT" --bind 0.0.0.0 > http.log 2>&1 &
HTTP_PID=$!

CF_PID=""
cleanup() {
  trap - EXIT INT TERM
  [ -n "$CF_PID" ] && kill "$CF_PID" 2>/dev/null || true
  kill "$HTTP_PID" 2>/dev/null || true
  wait 2>/dev/null || true
}
trap cleanup EXIT
trap 'cleanup; exit 130' INT TERM

i=0
while [ "$i" -lt 20 ]; do
  if curl -fsS -o /dev/null -m 1 "http://127.0.0.1:$PORT/" 2>/dev/null; then break; fi
  kill -0 "$HTTP_PID" 2>/dev/null || break
  sleep 0.25
  i=$((i + 1))
done
if ! curl -fsS -o /dev/null -m 2 "http://127.0.0.1:$PORT/" 2>/dev/null; then
  fail "the local web server did not start on port $PORT. Last lines of http.log:"
  tail -5 http.log >&2 || true
  exit 1
fi

# --- start the https tunnel -------------------------------------------------
./bin/cloudflared tunnel --url "http://localhost:$PORT" --no-autoupdate > tunnel.log 2>&1 &
CF_PID=$!

URL=""
i=0
while [ "$i" -lt 80 ]; do
  URL=$(grep -o 'https://[a-z0-9-]*\.trycloudflare\.com' tunnel.log 2>/dev/null | head -1 || true)
  [ -n "$URL" ] && break
  kill -0 "$CF_PID" 2>/dev/null || break
  sleep 0.5
  i=$((i + 1))
done

if [ -z "$URL" ]; then
  fail "cloudflared did not produce a public address. Last lines of $DIR/tunnel.log:"
  tail -10 tunnel.log >&2 || true
  fail "the game is still reachable on this computer at http://localhost:$PORT/ but not from the r1."
  exit 1
fi

# --- mint the QR for that address -------------------------------------------
if "$PY" "$DIR/make_qr.py" "$URL"; then
  QR_OK=1
else
  QR_OK=0
  fail "could not write qr.png. The server is still running; to retry the QR:"
  fail "  $PY \"$DIR/make_qr.py\" \"$URL\""
fi

LAN=$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null || true)

echo
echo "flap is running."
echo
echo "  this computer   http://localhost:$PORT/"
echo "  qr sheet        http://localhost:$PORT/install.html"
echo "  r1 address      $URL"
if [ "$QR_OK" = 1 ]; then
  echo "  qr code         $DIR/qr.png   (points at the r1 address above)"
else
  echo "  qr code         NOT WRITTEN — see the message above"
fi
if [ -n "$LAN" ]; then
  echo "  same network    http://$LAN:$PORT/    (plain http; the creations QR uses the https address)"
fi
echo
# quick reachability check through the public address
PUB=""
i=0
while [ "$i" -lt 4 ]; do
  CODE=$(curl -s -o /dev/null -m 10 -w '%{http_code}' "$URL/" 2>/dev/null || true)
  if [ "$CODE" = "200" ]; then PUB="yes"; break; fi
  sleep 2
  i=$((i + 1))
done
if [ "$PUB" = "yes" ]; then
  echo "  public check    $URL/ answers with HTTP 200"
elif [ -n "$CODE" ] && [ "$CODE" != "000" ]; then
  echo "  public check    $URL/ answered with HTTP $CODE (expected 200) — see $DIR/tunnel.log"
else
  echo "  public check    $URL/ did not answer from this computer yet — see $DIR/tunnel.log"
fi
echo
echo "  on the r1: open the creations card, tap \"add via QR code\", and point the camera at qr.png"
echo "  (or open the qr sheet above on this computer and hold the r1 up to the screen)."
echo
echo "  Keep this window open while you install and play — the creation loads from this address."
echo "  Ctrl-C stops it. Run this script again for a new address and a new qr.png."
echo

wait "$CF_PID"
