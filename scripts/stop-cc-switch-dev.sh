#!/usr/bin/env bash
set -euo pipefail

PROFILE_DIR="${CC_SWITCH_SCIENCE_PROFILE:-$HOME/.cc-switch/claude-science-proxy}"
PID_FILE="$PROFILE_DIR/cc-switch-dev.pid"

if [ ! -f "$PID_FILE" ]; then
  printf 'No cc-switch dev pid file found: %s\n' "$PID_FILE"
  exit 0
fi

PID="$(cat "$PID_FILE")"
if [ -z "$PID" ]; then
  rm -f "$PID_FILE"
  exit 0
fi

if kill -0 "$PID" >/dev/null 2>&1; then
  printf 'Stopping cc-switch dev pid %s\n' "$PID"
  kill "$PID" || true
else
  printf 'cc-switch dev pid %s is not running\n' "$PID"
fi

rm -f "$PID_FILE"

