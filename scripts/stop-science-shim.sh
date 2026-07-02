#!/usr/bin/env bash
set -euo pipefail

PROFILE_DIR="${CC_SWITCH_SCIENCE_PROFILE:-$HOME/.cc-switch/claude-science-proxy}"
PID_FILE="$PROFILE_DIR/science-shim.pid"
LABEL="${SCIENCE_SHIM_LABEL:-com.codex.science-shim}"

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

if [ ! -f "$PID_FILE" ]; then
  launchctl remove "$LABEL" >/dev/null 2>&1 || true
  printf '[science-shim] no pid file: %s\n' "$PID_FILE"
  exit 0
fi

PID="$(cat "$PID_FILE" 2>/dev/null || true)"
if [ -z "$PID" ]; then
  launchctl remove "$LABEL" >/dev/null 2>&1 || true
  printf '[science-shim] empty pid file: %s\n' "$PID_FILE"
  rm -f "$PID_FILE"
  exit 0
fi

VALIDATED_SHIM=0
if kill -0 "$PID" >/dev/null 2>&1; then
  if ! is_science_shim_pid "$PID"; then
    die "refusing to stop non-shim pid $PID: $(pid_command "$PID")"
  fi
  VALIDATED_SHIM=1
fi

launchctl remove "$LABEL" >/dev/null 2>&1 || true

attempt=0
while [ "$VALIDATED_SHIM" -eq 1 ] && [ "$attempt" -lt 30 ] && kill -0 "$PID" >/dev/null 2>&1; do
  sleep 0.1
  attempt=$((attempt + 1))
done

if kill -0 "$PID" >/dev/null 2>&1; then
  if [ "$VALIDATED_SHIM" -ne 1 ]; then
    die "refusing to stop unvalidated pid $PID: $(pid_command "$PID")"
  fi
  kill "$PID"
  printf '[science-shim] stopped pid %s\n' "$PID"
else
  printf '[science-shim] pid %s is not running\n' "$PID"
fi

rm -f "$PID_FILE"
