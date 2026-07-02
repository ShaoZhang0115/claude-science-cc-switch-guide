#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROFILE_DIR="${CC_SWITCH_SCIENCE_PROFILE:-$HOME/.cc-switch/claude-science-proxy}"
LOG_DIR="$PROFILE_DIR/logs"
PID_FILE="$PROFILE_DIR/science-shim.pid"
LOG_FILE="$LOG_DIR/science-shim.log"
LABEL="${SCIENCE_SHIM_LABEL:-com.codex.science-shim}"
HOST="${SCIENCE_SHIM_HOST:-127.0.0.1}"
PORT="${SCIENCE_SHIM_PORT:-15722}"
TARGET="${SCIENCE_SHIM_TARGET:-http://127.0.0.1:15721}"
NODE_BIN="${NODE_BIN:-node}"

mkdir -p "$LOG_DIR"

if command -v lsof >/dev/null 2>&1 && lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  PID="$(lsof -nP -iTCP:"$PORT" -sTCP:LISTEN -t | head -n 1)"
  printf '%s\n' "$PID" >"$PID_FILE"
  printf '[science-shim] already listening on http://%s:%s (pid %s)\n' "$HOST" "$PORT" "$PID"
  exit 0
fi

launchctl remove "$LABEL" >/dev/null 2>&1 || true

launchctl submit \
  -l "$LABEL" \
  -o "$LOG_FILE" \
  -e "$LOG_FILE" \
  -- /usr/bin/env \
    "SCIENCE_SHIM_HOST=$HOST" \
    "SCIENCE_SHIM_PORT=$PORT" \
    "SCIENCE_SHIM_TARGET=$TARGET" \
    "$NODE_BIN" \
    "$SCRIPT_DIR/science-shim.mjs"

sleep 0.5
if ! command -v lsof >/dev/null 2>&1 || ! lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  printf '[science-shim] failed to start; see %s\n' "$LOG_FILE" >&2
  exit 1
fi

PID="$(lsof -nP -iTCP:"$PORT" -sTCP:LISTEN -t | head -n 1)"
printf '%s\n' "$PID" >"$PID_FILE"
printf '[science-shim] started http://%s:%s -> %s (pid %s)\n' "$HOST" "$PORT" "$TARGET" "$PID"
printf '[science-shim] log: %s\n' "$LOG_FILE"
