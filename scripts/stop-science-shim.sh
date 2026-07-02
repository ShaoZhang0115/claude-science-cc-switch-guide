#!/usr/bin/env bash
set -euo pipefail

PROFILE_DIR="${CC_SWITCH_SCIENCE_PROFILE:-$HOME/.cc-switch/claude-science-proxy}"
PID_FILE="$PROFILE_DIR/science-shim.pid"
LABEL="${SCIENCE_SHIM_LABEL:-com.codex.science-shim}"

launchctl remove "$LABEL" >/dev/null 2>&1 || true

if [ ! -f "$PID_FILE" ]; then
  printf '[science-shim] no pid file: %s\n' "$PID_FILE"
  exit 0
fi

PID="$(cat "$PID_FILE" 2>/dev/null || true)"
if [ -z "$PID" ]; then
  printf '[science-shim] empty pid file: %s\n' "$PID_FILE"
  exit 0
fi

if kill -0 "$PID" >/dev/null 2>&1; then
  kill "$PID"
  printf '[science-shim] stopped pid %s\n' "$PID"
else
  printf '[science-shim] pid %s is not running\n' "$PID"
fi

rm -f "$PID_FILE"
