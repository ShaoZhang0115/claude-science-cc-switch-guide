#!/usr/bin/env bash
set -u

STRICT=0
if [ "${1:-}" = "--strict" ]; then
  STRICT=1
elif [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  cat <<'EOF'
Usage: scripts/doctor.sh [--strict]

Read-only diagnostics for Claude Science via cc-switch.

Environment:
  CLAUDE_SCIENCE_BIN            Claude Science CLI path
  CC_SWITCH_PROXY_URL           cc-switch proxy URL, default http://127.0.0.1:15721
  CC_SWITCH_SCIENCE_PROFILE     managed profile dir, default ~/.cc-switch/claude-science-proxy
  CC_SWITCH_SCIENCE_LOG         Science server log file

EOF
  exit 0
fi

PROFILE_DIR="${CC_SWITCH_SCIENCE_PROFILE:-$HOME/.cc-switch/claude-science-proxy}"
SCIENCE_BIN="${CLAUDE_SCIENCE_BIN:-$HOME/.claude-science/bin/claude-science}"
PROXY_URL="${CC_SWITCH_PROXY_URL:-http://127.0.0.1:15721}"
TODAY="$(date +%Y%m%d)"
SCIENCE_LOG="${CC_SWITCH_SCIENCE_LOG:-$PROFILE_DIR/logs/server-$TODAY.log}"
DB_PATH="$PROFILE_DIR/operon-cli.db"
CONFIG_PATH="$PROFILE_DIR/config.toml"
TOKEN_PATH="$PROFILE_DIR/.oauth-tokens/local-dev.enc"
KEY_PATH="$PROFILE_DIR/encryption.key"
ACTIVE_ORG_PATH="$PROFILE_DIR/active-org.json"
FAILURES=0

if [ -f "$ACTIVE_ORG_PATH" ]; then
  ORG_UUID="$(sed -n 's/.*"org_uuid"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$ACTIVE_ORG_PATH" | head -n 1)"
  if [ -n "$ORG_UUID" ] && [ -f "$PROFILE_DIR/orgs/$ORG_UUID/operon-cli.db" ]; then
    DB_PATH="$PROFILE_DIR/orgs/$ORG_UUID/operon-cli.db"
  fi
fi

ok() {
  printf '[ok] %s\n' "$1"
}

warn() {
  printf '[warn] %s\n' "$1"
  FAILURES=$((FAILURES + 1))
}

info() {
  printf '[info] %s\n' "$1"
}

proxy_port() {
  local host_port
  host_port="${PROXY_URL#http://}"
  host_port="${host_port#https://}"
  host_port="${host_port%%/*}"
  printf '%s\n' "${host_port##*:}"
}

printf 'Claude Science via cc-switch diagnostics\n'
printf 'Profile: %s\n' "$PROFILE_DIR"
printf 'Proxy:   %s\n\n' "$PROXY_URL"

if [ -x "$SCIENCE_BIN" ]; then
  ok "Claude Science CLI found: $SCIENCE_BIN"
else
  warn "Claude Science CLI not executable: $SCIENCE_BIN"
fi

if [ -f "$CONFIG_PATH" ]; then
  ok "managed config exists: $CONFIG_PATH"
else
  warn "managed config missing: $CONFIG_PATH"
fi

if [ -f "$KEY_PATH" ]; then
  ok "managed encryption key exists"
else
  warn "managed encryption key missing: $KEY_PATH"
fi

if [ -f "$TOKEN_PATH" ]; then
  ok "managed proxy OAuth token exists"
else
  warn "managed proxy OAuth token missing: $TOKEN_PATH"
fi

PORT="$(proxy_port)"
if command -v lsof >/dev/null 2>&1 && [ -n "$PORT" ] && [ "$PORT" != "$PROXY_URL" ]; then
  if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
    ok "local proxy port is listening: $PORT"
  else
    warn "local proxy port is not listening: $PORT"
  fi
else
  info "lsof unavailable or proxy port could not be parsed; skipped port check"
fi

if [ -x "$SCIENCE_BIN" ] && [ -f "$CONFIG_PATH" ]; then
  STATUS_OUTPUT="$("$SCIENCE_BIN" status --data-dir "$PROFILE_DIR" --config "$CONFIG_PATH" 2>&1)"
  STATUS_CODE=$?
  if [ "$STATUS_CODE" -eq 0 ]; then
    ok "Claude Science managed-profile status command succeeded"
    printf '%s\n' "$STATUS_OUTPUT" | sed 's/^/  /'
  else
    warn "Claude Science managed-profile status command failed"
    printf '%s\n' "$STATUS_OUTPUT" | sed 's/^/  /'
  fi
else
  info "Science status skipped because CLI or managed config is missing"
fi

if [ -f "$SCIENCE_LOG" ]; then
  COUNT="$(grep -c 'Thinking mode does not support this tool_choice' "$SCIENCE_LOG" || true)"
  ok "Science log exists: $SCIENCE_LOG"
  info "tool_choice thinking error count: $COUNT"
else
  warn "Science log missing for today: $SCIENCE_LOG"
fi

if [ -f "$DB_PATH" ]; then
  ok "Science DB exists: $DB_PATH"
  if command -v sqlite3 >/dev/null 2>&1; then
    ARTIFACT_COUNT="$(sqlite3 "$DB_PATH" 'select count(*) from artifacts;' 2>/dev/null || printf 'unknown')"
    info "artifact count: $ARTIFACT_COUNT"
  else
    info "sqlite3 unavailable; skipped DB query"
  fi
else
  warn "Science DB missing: $DB_PATH"
fi

if [ "$STRICT" -eq 1 ] && [ "$FAILURES" -gt 0 ]; then
  printf '\nDiagnostics completed with %s warning(s) in strict mode.\n' "$FAILURES" >&2
  exit 1
fi

printf '\nDiagnostics completed with %s warning(s).\n' "$FAILURES"
