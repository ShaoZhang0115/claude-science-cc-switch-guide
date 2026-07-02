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

die() {
  printf '[science-shim] %s\n' "$1" >&2
  exit 1
}

pid_command() {
  ps -p "$1" -o command= 2>/dev/null || true
}

is_science_shim_pid() {
  case "$(pid_command "$1")" in
    *science-shim.mjs*) return 0 ;;
    *) return 1 ;;
  esac
}

command -v lsof >/dev/null 2>&1 || die "lsof is required to manage the shim listener"
if ! NODE_BIN="$(command -v "$NODE_BIN")"; then
  die "node is required to start the shim"
fi

if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  PID="$(lsof -nP -iTCP:"$PORT" -sTCP:LISTEN -t | head -n 1)"
  if ! is_science_shim_pid "$PID"; then
    die "port $PORT is already used by a non-shim process: pid $PID $(pid_command "$PID")"
  fi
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

attempt=0
while [ "$attempt" -lt 50 ]; do
  if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
    break
  fi
  sleep 0.1
  attempt=$((attempt + 1))
done

if ! lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  printf '[science-shim] failed to start; see %s\n' "$LOG_FILE" >&2
  exit 1
fi

PID="$(lsof -nP -iTCP:"$PORT" -sTCP:LISTEN -t | head -n 1)"
if ! is_science_shim_pid "$PID"; then
  die "port $PORT became occupied by a non-shim process: pid $PID $(pid_command "$PID")"
fi
printf '%s\n' "$PID" >"$PID_FILE"
printf '[science-shim] started http://%s:%s -> %s (pid %s)\n' "$HOST" "$PORT" "$TARGET" "$PID"
printf '[science-shim] log: %s\n' "$LOG_FILE"
