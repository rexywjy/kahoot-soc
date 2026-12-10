#!/usr/bin/env bash
# Run the quiz as a public demo through a Cloudflare Tunnel.
#
#   npm run demo                      # quick tunnel: random https://*.trycloudflare.com URL, no account
#   CLOUDFLARE_TUNNEL_TOKEN=... DEMO_URL=https://quiz.example.org npm run demo
#                                     # named tunnel from your Cloudflare dashboard (stable URL)
#
# Options (environment variables):
#   ADMIN_PASSWORD   Admin password. Random if unset (printed at startup).
#   PORT             Local port (default 3000).
#   DEMO_DATA_DIR    Quiz storage for the demo (default ./data-demo, seeded once from ./data/quizzes.json),
#                    so testers editing quizzes never touch your real library. Set to ./data to use it.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT=$PWD
PORT=${PORT:-3000}
DATA_DIR=${DEMO_DATA_DIR:-$ROOT/data-demo}
LOG_DIR=$(mktemp -d "${TMPDIR:-/tmp}/soc-quiz-demo.XXXXXX")
SERVER_PID='' TUNNEL_PID='' TAIL_PID=''

bold=$'\e[1m' green=$'\e[32m' yellow=$'\e[33m' red=$'\e[31m' reset=$'\e[0m'
die() { echo "${red}✖ $*${reset}" >&2; exit 1; }

cleanup() {
  trap - EXIT INT TERM
  echo
  echo "Stopping demo…"
  [[ -n $TAIL_PID ]] && kill "$TAIL_PID" 2>/dev/null || true
  [[ -n $TUNNEL_PID ]] && kill "$TUNNEL_PID" 2>/dev/null || true
  [[ -n $SERVER_PID ]] && kill "$SERVER_PID" 2>/dev/null || true
  wait 2>/dev/null || true
  rm -rf "$LOG_DIR"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# --- Preflight ---------------------------------------------------------------
command -v node >/dev/null || die "Node.js is not installed (need 22+)."
(( $(node -p 'process.versions.node.split(".")[0]') >= 22 )) || die "Node.js 22+ is required (found $(node --version))."
if ! command -v cloudflared >/dev/null; then
  cat >&2 <<'EOF'
✖ cloudflared is not installed. Install it once, then run this script again:

  # Debian/Ubuntu (.deb, x86_64)
  curl -fLO https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64.deb
  sudo dpkg -i cloudflared-linux-amd64.deb

  # macOS
  brew install cloudflared

More: https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/downloads/
EOF
  exit 1
fi
if command -v ss >/dev/null && ss -ltnH "sport = :$PORT" | grep -q .; then
  die "Port $PORT is already in use. Stop the other server or run with PORT=3001."
fi

# --- Demo data ---------------------------------------------------------------
mkdir -p "$DATA_DIR"
if [[ ! -e $DATA_DIR/quizzes.json && -e $ROOT/data/quizzes.json && $DATA_DIR != "$ROOT/data" ]]; then
  cp "$ROOT/data/quizzes.json" "$DATA_DIR/quizzes.json"
  echo "Seeded $DATA_DIR from data/quizzes.json"
fi

ADMIN_PASSWORD=${ADMIN_PASSWORD:-$(node -e 'console.log(require("crypto").randomBytes(9).toString("base64url"))')}

# --- Start the app (loopback only: the tunnel is the only way in) -------------
ADMIN_PASSWORD=$ADMIN_PASSWORD PORT=$PORT HOST=127.0.0.1 DATA_DIR=$DATA_DIR COOKIE_SECURE=true \
  node server.js >"$LOG_DIR/server.log" 2>&1 &
SERVER_PID=$!

for _ in $(seq 50); do
  curl -fsS -o /dev/null "http://127.0.0.1:$PORT/" 2>/dev/null && break
  kill -0 "$SERVER_PID" 2>/dev/null || { cat "$LOG_DIR/server.log" >&2; die "The server exited during startup."; }
  sleep 0.2
done
curl -fsS -o /dev/null "http://127.0.0.1:$PORT/" || die "The server did not answer on port $PORT."

# --- Start the tunnel ---------------------------------------------------------
if [[ -n ${CLOUDFLARE_TUNNEL_TOKEN:-} ]]; then
  cloudflared tunnel --no-autoupdate run --token "$CLOUDFLARE_TUNNEL_TOKEN" >"$LOG_DIR/tunnel.log" 2>&1 &
  TUNNEL_PID=$!
  URL=${DEMO_URL:-'(the public hostname you configured for this tunnel in Cloudflare)'}
  for _ in $(seq 60); do
    grep -q 'Registered tunnel connection' "$LOG_DIR/tunnel.log" && break
    kill -0 "$TUNNEL_PID" 2>/dev/null || { cat "$LOG_DIR/tunnel.log" >&2; die "cloudflared exited."; }
    sleep 0.5
  done
else
  cloudflared tunnel --no-autoupdate --url "http://127.0.0.1:$PORT" >"$LOG_DIR/tunnel.log" 2>&1 &
  TUNNEL_PID=$!
  URL=''
  for _ in $(seq 60); do
    URL=$(grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' "$LOG_DIR/tunnel.log" | head -1 || true)
    [[ -n $URL ]] && break
    kill -0 "$TUNNEL_PID" 2>/dev/null || { cat "$LOG_DIR/tunnel.log" >&2; die "cloudflared exited."; }
    sleep 0.5
  done
  [[ -n $URL ]] || { cat "$LOG_DIR/tunnel.log" >&2; die "Timed out waiting for the trycloudflare.com URL."; }
fi

cat <<EOF

${green}${bold}✔ Demo is live${reset}

  Share with testers:  ${bold}$URL${reset}
  Admin password:      ${bold}$ADMIN_PASSWORD${reset}   (keep this to yourself)
  Local:               http://localhost:$PORT
  Quiz data:           $DATA_DIR

EOF
if command -v qrencode >/dev/null && [[ $URL == https://* ]]; then qrencode -t ANSIUTF8 "$URL"; echo; fi
if [[ -z ${CLOUDFLARE_TUNNEL_TOKEN:-} ]]; then
  echo "${yellow}Quick tunnel: the URL changes every run and has no uptime guarantee. Live updates fall back to${reset}"
  echo "${yellow}polling every second, so screens may change up to ~1s late. Fine for testing.${reset}"
  echo
fi
echo "Press Ctrl+C to stop. Live logs below."
echo "────────────────────────────────────────────────────────────"

tail -n +1 -F "$LOG_DIR/server.log" 2>/dev/null &
TAIL_PID=$!
# Exit (and clean up) as soon as either process dies.
wait -n "$SERVER_PID" "$TUNNEL_PID" || true
kill -0 "$SERVER_PID" 2>/dev/null || echo "${red}✖ The server stopped.${reset}"
kill -0 "$TUNNEL_PID" 2>/dev/null || { echo "${red}✖ cloudflared stopped:${reset}"; tail -n 20 "$LOG_DIR/tunnel.log"; }
