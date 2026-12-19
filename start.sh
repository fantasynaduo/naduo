#!/usr/bin/env bash
set -euo pipefail

TEMPLATE_CONFIG="/app/config.json"
RUNTIME_CONFIG="/tmp/config.json"

if [ -z "${UUID:-}" ]; then
  echo "[ERROR] UUID environment variable is not set or empty." >&2
  exit 1
fi

if [ -z "${ARGO_TOKEN:-}" ]; then
  echo "[ERROR] ARGO_TOKEN environment variable is not set or empty." >&2
  exit 1
fi

if [ ! -f "$TEMPLATE_CONFIG" ]; then
  echo "[ERROR] Template config not found: $TEMPLATE_CONFIG" >&2
  exit 1
fi

# Generate runtime config from template without modifying the original file
ESCAPED_UUID="${UUID//\\/\\\\}"
ESCAPED_UUID="${ESCAPED_UUID//&/\\&}"
ESCAPED_UUID="${ESCAPED_UUID//|/\\|}"
sed "s|PASTE_YOUR_UUID_HERE|${ESCAPED_UUID}|g" "$TEMPLATE_CONFIG" > "$RUNTIME_CONFIG"

SING_BOX_PID=""
CLOUDFLARED_PID=""
SHUTTING_DOWN=0

cleanup() {
  if [ "$SHUTTING_DOWN" -eq 1 ]; then
    return
  fi
  SHUTTING_DOWN=1
  echo "[INFO] Shutting down processes..."
  [ -n "$CLOUDFLARED_PID" ] && kill "$CLOUDFLARED_PID" 2>/dev/null || true
  [ -n "$SING_BOX_PID" ] && kill "$SING_BOX_PID" 2>/dev/null || true
  wait 2>/dev/null || true
}

trap cleanup SIGTERM SIGINT

echo "[INFO] Starting sing-box..."
sing-box run -c "$RUNTIME_CONFIG" &
SING_BOX_PID=$!

echo "[INFO] Starting cloudflared tunnel..."
cloudflared tunnel --no-autoupdate run --token "$ARGO_TOKEN" &
CLOUDFLARED_PID=$!

# Exit if either process stops so the container platform can restart it
set +e
wait -n "$SING_BOX_PID" "$CLOUDFLARED_PID"
EXIT_CODE=$?
set -e

if [ "$SHUTTING_DOWN" -eq 1 ]; then
  exit 0
fi

echo "[ERROR] One of the managed processes exited (code: $EXIT_CODE). Stopping remaining process." >&2
cleanup
if [ "$EXIT_CODE" -eq 0 ]; then
  exit 1
fi
exit "$EXIT_CODE"
