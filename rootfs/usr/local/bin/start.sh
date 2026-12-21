#!/bin/sh
# Starts the three neutral-named components:
#   core    = Mihomo (userspace OpenVPN outbound, VLESS+WS listeners)
#   edge    = Caddy (path router + subscription feed + cover page)
#   refresh = periodic dual-source pool refresher with hot-reload
#
# Required env: UUID, FEED_TOKEN
# Optional env: PORT (default 8080), COUNTRIES (default seeds/countries.txt),
#               SITE_DOMAIN (default Render external hostname/URL)
set -eu

: "${UUID:?UUID env var is required}"
: "${FEED_TOKEN:?FEED_TOKEN env var is required}"
PORT="${PORT:-8080}"

mkdir -p /tmp/lists /etc/app/feed
for f in /etc/app/seeds/*.yaml; do
  [ -f "$f" ] || continue
  b=$(basename "$f")
  [ -f "/tmp/lists/$b" ] || cp "$f" "/tmp/lists/$b"
done

sed "s#<YOUR_UUID>#$UUID#g" /etc/app/core.yaml > /tmp/core.yaml
sed -e "s#<YOUR_FEED_TOKEN>#$FEED_TOKEN#g" -e "s#:{\$PORT:8080}#:${PORT}#g" /etc/app/edge.conf > /tmp/edge.conf

# Build the combined subscription from the public domain and active countries.
DOMAIN="${SITE_DOMAIN:-${RENDER_EXTERNAL_HOSTNAME:-}}"
if [ -z "$DOMAIN" ] && [ -n "${RENDER_EXTERNAL_URL:-}" ]; then
  DOMAIN=$(printf '%s' "$RENDER_EXTERNAL_URL" | sed -e 's#^https\?://##' -e 's#/.*##')
fi
if [ -z "${COUNTRIES:-}" ]; then
  COUNTRIES=$(tr '\n' ',' < /etc/app/seeds/countries.txt | sed 's/,$//')
fi
if [ -n "$DOMAIN" ]; then
  : > /tmp/feed.plain
  for cc in $(printf '%s' "$COUNTRIES" | tr ',' ' '); do
    cc=$(printf '%s' "$cc" | tr 'a-z' 'A-Z')
    lc=$(printf '%s' "$cc" | tr 'A-Z' 'a-z')
    printf 'vless://%s@%s:443?encryption=none&security=tls&sni=%s&fp=chrome&type=ws&host=%s&path=%%2Fch%%2F%s#%s-Home\n' \
      "$UUID" "$DOMAIN" "$DOMAIN" "$DOMAIN" "$lc" "$cc" >> /tmp/feed.plain
  done
  base64 /tmp/feed.plain | tr -d '\n' > /etc/app/feed/list.txt
else
  : > /etc/app/feed/list.txt
fi

GOMEMLIMIT=280MiB /usr/local/bin/core -d /tmp -f /tmp/core.yaml &
CORE_PID=$!
GOMEMLIMIT=48MiB /usr/local/bin/refresh &
REFRESH_PID=$!

# Render free web services sleep after 15 min without inbound traffic; keep alive.
KEEP_PID=""
if [ -n "${RENDER_EXTERNAL_URL:-}" ]; then
  (
    sleep 30
    while true; do
      curl -fsS -m 10 "$RENDER_EXTERNAL_URL/" >/dev/null 2>&1 || true
      sleep 480
    done
  ) &
  KEEP_PID=$!
fi

GOMEMLIMIT=64MiB /usr/local/bin/edge run --config /tmp/edge.conf --adapter caddyfile &
EDGE_PID=$!

cleanup() {
  trap - TERM INT
  [ -n "$EDGE_PID" ] && kill "$EDGE_PID" 2>/dev/null || true
  [ -n "$KEEP_PID" ] && kill "$KEEP_PID" 2>/dev/null || true
  [ -n "$REFRESH_PID" ] && kill "$REFRESH_PID" 2>/dev/null || true
  [ -n "$CORE_PID" ] && kill "$CORE_PID" 2>/dev/null || true
  wait 2>/dev/null || true
  exit 0
}
trap cleanup TERM INT

wait "$EDGE_PID"
cleanup
