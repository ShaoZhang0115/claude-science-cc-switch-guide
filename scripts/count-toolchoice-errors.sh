#!/usr/bin/env bash
set -euo pipefail

PROFILE_DIR="${CC_SWITCH_SCIENCE_PROFILE:-$HOME/.cc-switch/claude-science-proxy}"
TODAY="$(date +%Y%m%d)"
LOG_FILE="${1:-${CC_SWITCH_SCIENCE_LOG:-$PROFILE_DIR/logs/server-$TODAY.log}}"
NEEDLE="Thinking mode does not support this tool_choice"

if [ ! -f "$LOG_FILE" ]; then
  printf '0\t%s\tmissing\n' "$LOG_FILE"
  exit 0
fi

COUNT="$(grep -c "$NEEDLE" "$LOG_FILE" || true)"
printf '%s\t%s\n' "$COUNT" "$LOG_FILE"

