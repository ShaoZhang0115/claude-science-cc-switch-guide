#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE=".env"
OPEN_BROWSER=1
START_CC_SWITCH=auto
WAIT_SECONDS=180

usage() {
  cat <<'EOF'
Usage: scripts/launch-science.sh [options]

One-command launcher for Claude Science through cc-switch.

Options:
  --config FILE          Load env config from FILE. Default: .env
  --cc-switch-repo DIR   cc-switch repo path. Used to auto-start `pnpm dev`.
  --proxy-url URL        cc-switch proxy URL. Default: http://127.0.0.1:15721
  --shim-mode MODE       Science shim mode: never, always, or auto. Default: never
  --use-shim             Shortcut for --shim-mode always.
  --no-shim              Shortcut for --shim-mode never.
  --shim-url URL         Science shim listen URL. Default: http://127.0.0.1:15722
  --shim-target URL      Science shim target URL. Default: cc-switch proxy URL.
  --science-bin PATH     Claude Science CLI path. Default: ~/.claude-science/bin/claude-science
  --profile-dir DIR      Managed Science profile. Default: ~/.cc-switch/claude-science-proxy
  --no-open              Start Science but do not open the browser URL.
  --no-start-cc-switch   Do not start cc-switch if the proxy port is down.
  --wait SECONDS         Wait time for cc-switch proxy. Default: 180
  -h, --help             Show this help.

The script does not configure third-party API keys. Configure the provider in
cc-switch first, then this launcher wires Claude Science to the cc-switch proxy.
EOF
}

ARGS=("$@")

idx=0
while [ "$idx" -lt "${#ARGS[@]}" ]; do
  if [ "${ARGS[$idx]}" = "--config" ]; then
    next=$((idx + 1))
    if [ "$next" -ge "${#ARGS[@]}" ]; then
      printf 'missing --config value\n' >&2
      exit 2
    fi
    CONFIG_FILE="${ARGS[$next]}"
    break
  fi
  idx=$((idx + 1))
done

if [ -f "$CONFIG_FILE" ]; then
  set -a
  # shellcheck disable=SC1090
  . "$CONFIG_FILE"
  set +a
fi

set -- "${ARGS[@]}"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --config)
      CONFIG_FILE="${2:?missing --config value}"
      shift 2
      ;;
    --cc-switch-repo)
      CC_SWITCH_REPO="${2:?missing --cc-switch-repo value}"
      shift 2
      ;;
    --proxy-url)
      CC_SWITCH_PROXY_URL="${2:?missing --proxy-url value}"
      shift 2
      ;;
    --shim-mode)
      SCIENCE_SHIM_MODE="${2:?missing --shim-mode value}"
      shift 2
      ;;
    --use-shim)
      SCIENCE_SHIM_MODE=always
      shift
      ;;
    --no-shim)
      SCIENCE_SHIM_MODE=never
      shift
      ;;
    --shim-url)
      SCIENCE_SHIM_URL="${2:?missing --shim-url value}"
      shift 2
      ;;
    --shim-target)
      SCIENCE_SHIM_TARGET="${2:?missing --shim-target value}"
      shift 2
      ;;
    --science-bin)
      CLAUDE_SCIENCE_BIN="${2:?missing --science-bin value}"
      shift 2
      ;;
    --profile-dir)
      CC_SWITCH_SCIENCE_PROFILE="${2:?missing --profile-dir value}"
      shift 2
      ;;
    --no-open)
      OPEN_BROWSER=0
      shift
      ;;
    --no-start-cc-switch)
      START_CC_SWITCH=0
      shift
      ;;
    --wait)
      WAIT_SECONDS="${2:?missing --wait value}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf 'Unknown option: %s\n\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

PROFILE_DIR="${CC_SWITCH_SCIENCE_PROFILE:-$HOME/.cc-switch/claude-science-proxy}"
SCIENCE_BIN="${CLAUDE_SCIENCE_BIN:-$HOME/.claude-science/bin/claude-science}"
PROXY_URL="${CC_SWITCH_PROXY_URL:-http://127.0.0.1:15721}"
SHIM_MODE="${SCIENCE_SHIM_MODE:-never}"
SHIM_URL="${SCIENCE_SHIM_URL:-http://127.0.0.1:15722}"
SHIM_TARGET="${SCIENCE_SHIM_TARGET:-$PROXY_URL}"
CONFIG_PATH="$PROFILE_DIR/config.toml"
PID_FILE="$PROFILE_DIR/cc-switch-dev.pid"
DEV_LOG="$PROFILE_DIR/logs/cc-switch-dev.log"
TODAY="$(date +%Y%m%d)"
SCIENCE_LOG="$PROFILE_DIR/logs/server-$TODAY.log"

log() {
  printf '[launch] %s\n' "$1"
}

die() {
  printf '[error] %s\n' "$1" >&2
  exit 1
}

url_port() {
  local url="$1"
  local host_port
  host_port="${url#http://}"
  host_port="${host_port#https://}"
  host_port="${host_port%%/*}"
  if [ "$host_port" = "${host_port##*:}" ]; then
    case "$url" in
      https://*) printf '443\n' ;;
      *) printf '80\n' ;;
    esac
  else
    printf '%s\n' "${host_port##*:}"
  fi
}

url_host() {
  local url="$1"
  local host_port
  host_port="${url#http://}"
  host_port="${host_port#https://}"
  host_port="${host_port%%/*}"
  printf '%s\n' "${host_port%%:*}"
}

same_endpoint() {
  [ "$(url_host "$1")" = "$(url_host "$2")" ] && [ "$(url_port "$1")" = "$(url_port "$2")" ]
}

is_port_listening() {
  local host="$1"
  local port="$2"
  if command -v lsof >/dev/null 2>&1; then
    lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1
    return $?
  fi
  if command -v nc >/dev/null 2>&1; then
    nc -z "$host" "$port" >/dev/null 2>&1
    return $?
  fi
  return 1
}

wait_for_proxy() {
  local host="$1"
  local port="$2"
  local waited=0
  while [ "$waited" -lt "$WAIT_SECONDS" ]; do
    if is_port_listening "$host" "$port"; then
      return 0
    fi
    sleep 1
    waited=$((waited + 1))
  done
  return 1
}

start_cc_switch_if_needed() {
  local host="$1"
  local port="$2"
  if is_port_listening "$host" "$port"; then
    log "cc-switch proxy already listening on $host:$port"
    return 0
  fi

  if [ "$START_CC_SWITCH" = "0" ]; then
    die "cc-switch proxy is not listening on $host:$port"
  fi
  if [ -z "${CC_SWITCH_REPO:-}" ]; then
    die "cc-switch proxy is not listening and CC_SWITCH_REPO is not set. Copy config/example.env to .env or pass --cc-switch-repo."
  fi
  if [ ! -d "$CC_SWITCH_REPO" ]; then
    die "CC_SWITCH_REPO does not exist: $CC_SWITCH_REPO"
  fi
  if [ ! -f "$CC_SWITCH_REPO/package.json" ]; then
    die "CC_SWITCH_REPO does not look like a cc-switch checkout: $CC_SWITCH_REPO"
  fi
  if ! command -v pnpm >/dev/null 2>&1; then
    die "pnpm is required to auto-start cc-switch dev"
  fi

  mkdir -p "$(dirname "$DEV_LOG")"
  log "starting cc-switch dev from $CC_SWITCH_REPO"
  (
    cd "$CC_SWITCH_REPO"
    nohup pnpm dev >"$DEV_LOG" 2>&1 &
    printf '%s\n' "$!" >"$PID_FILE"
  )
  log "cc-switch dev log: $DEV_LOG"

  if ! wait_for_proxy "$host" "$port"; then
    tail -n 80 "$DEV_LOG" >&2 || true
    die "cc-switch proxy did not listen on $host:$port within ${WAIT_SECONDS}s"
  fi
  log "cc-switch proxy is listening on $host:$port"
}

detect_native_science_rewrite() {
  if [ -z "${CC_SWITCH_REPO:-}" ] || [ ! -d "$CC_SWITCH_REPO" ]; then
    printf 'unknown\n'
    return 0
  fi

  if command -v rg >/dev/null 2>&1; then
    if rg -q \
      -g '!node_modules/**' \
      -g '!target/**' \
      -g '!dist/**' \
      -g '!build/**' \
      -g '!.git/**' \
      'Claude Science|claude-science|Thinking mode does not support this tool_choice|reasoning_effort|thinking.*tool_choice|tool_choice.*thinking|thinking.*adaptive' \
      "$CC_SWITCH_REPO" 2>/dev/null; then
      printf 'yes\n'
    else
      printf 'no\n'
    fi
    return 0
  fi

  printf 'unknown\n'
}

should_use_shim() {
  case "$SHIM_MODE" in
    never)
      return 1
      ;;
    always)
      return 0
      ;;
    auto)
      if same_endpoint "$PROXY_URL" "$SHIM_URL"; then
        log "shim auto mode selected because proxy URL points at the shim listener"
        return 0
      fi

      local native
      native="$(detect_native_science_rewrite)"
      if [ "$native" = "yes" ]; then
        log "native cc-switch Science rewrite detected; shim not needed"
        return 1
      fi
      if [ "$native" = "no" ]; then
        log "native cc-switch Science rewrite not detected; enabling shim in auto mode"
        return 0
      fi

      log "cannot inspect cc-switch native Science rewrite; use SCIENCE_SHIM_MODE=always for old DeepSeek builds"
      return 1
      ;;
    *)
      die "SCIENCE_SHIM_MODE must be never, always, or auto; got: $SHIM_MODE"
      ;;
  esac
}

start_science_shim() {
  local shim_host="$1"
  local shim_port="$2"
  [ -x "$SCRIPT_DIR/start-science-shim.sh" ] || die "Science shim launcher is not executable: $SCRIPT_DIR/start-science-shim.sh"

  if same_endpoint "$SHIM_URL" "$SHIM_TARGET"; then
    die "Science shim URL and target are the same ($SHIM_URL); set SCIENCE_SHIM_TARGET to the cc-switch proxy URL"
  fi

  log "starting Science shim $SHIM_URL -> $SHIM_TARGET"
  CC_SWITCH_SCIENCE_PROFILE="$PROFILE_DIR" \
  SCIENCE_SHIM_HOST="$shim_host" \
  SCIENCE_SHIM_PORT="$shim_port" \
  SCIENCE_SHIM_TARGET="$SHIM_TARGET" \
    "$SCRIPT_DIR/start-science-shim.sh"

  if ! wait_for_proxy "$shim_host" "$shim_port"; then
    die "Science shim did not listen on $shim_host:$shim_port within ${WAIT_SECONDS}s"
  fi
}

prepare_science_profile() {
  command -v node >/dev/null 2>&1 || die "node is required to create the encrypted Claude Science managed profile"
  mkdir -p "$PROFILE_DIR"
  node - "$PROFILE_DIR" <<'NODE'
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const profile = process.argv[2];
const tokenDir = path.join(profile, '.oauth-tokens');
const configPath = path.join(profile, 'config.toml');
const keyPath = path.join(profile, 'encryption.key');
const tokenPath = path.join(tokenDir, 'local-dev.enc');
const activeOrgPath = path.join(profile, 'active-org.json');
const accountUuid = '00000000-0000-4000-8000-000000000001';
const orgUuid = '00000000-0000-4000-8000-000000000002';
const orgName = 'cc-switch proxy';
const requiredKeys = [
  'ANTHROPIC_API_KEY_ENCRYPTION_KEY',
  'OAUTH_ENCRYPTION_KEY',
  'JWT_SIGNING_SECRET',
  'USER_SECRET_ENCRYPTION_KEY',
];

function parseKeyFile(content) {
  const out = new Map();
  for (const raw of content.split(/\r?\n/)) {
    const line = raw.trim();
    if (!line || line.startsWith('#')) continue;
    const idx = line.indexOf('=');
    if (idx === -1) continue;
    out.set(line.slice(0, idx).trim(), line.slice(idx + 1).trim());
  }
  return out;
}

function renderKeyFile(keys) {
  const lines = [];
  for (const key of requiredKeys) {
    if (keys.has(key)) lines.push(`${key}=${keys.get(key)}`);
  }
  for (const [key, value] of keys.entries()) {
    if (!requiredKeys.includes(key)) lines.push(`${key}=${value}`);
  }
  return `${lines.join('\n')}\n`;
}

function tomlString(value) {
  return JSON.stringify(value);
}

fs.mkdirSync(tokenDir, { recursive: true, mode: 0o700 });
fs.chmodSync(profile, 0o700);
fs.chmodSync(tokenDir, 0o700);

fs.writeFileSync(configPath, `[paths]\nauth_dir = ${tomlString(profile)}\n`);
fs.chmodSync(configPath, 0o600);
fs.writeFileSync(activeOrgPath, JSON.stringify({
  org_uuid: orgUuid,
  org_name: orgName,
  account_uuid: accountUuid,
}, null, 2) + '\n');
fs.chmodSync(activeOrgPath, 0o600);

let keys = new Map();
if (fs.existsSync(keyPath)) {
  keys = parseKeyFile(fs.readFileSync(keyPath, 'utf8'));
}
for (const key of requiredKeys) {
  if (!keys.has(key)) keys.set(key, crypto.randomBytes(32).toString('base64'));
}
const oauthKeyB64 = keys.get('OAUTH_ENCRYPTION_KEY');
const oauthKey = Buffer.from(oauthKeyB64, 'base64');
if (oauthKey.length !== 32) {
  throw new Error(`OAUTH_ENCRYPTION_KEY must decode to 32 bytes, got ${oauthKey.length}`);
}
fs.writeFileSync(keyPath, renderKeyFile(keys));
fs.chmodSync(keyPath, 0o600);

const expiresAt = new Date(Date.now() + 30 * 24 * 60 * 60 * 1000).toISOString();
const token = {
  access_token: 'PROXY_MANAGED',
  refresh_token: null,
  api_key: null,
  token_expires_at: expiresAt,
  provider: 'claude_ai',
  scopes: 'openid profile email user:inference user:file_upload user:profile user:mcp_servers user:plugins',
  email: 'cc-switch-proxy@local.invalid',
  account_uuid: accountUuid,
  org_uuid: orgUuid,
  org_name: orgName,
  subscription_type: 'pro',
  rate_limit_tier: null,
  seat_tier: null,
  allow_safety_feedback: false,
  billing_type: null,
  has_extra_usage_enabled: null,
  tier_unmappable: false,
  billing_resolved: true,
};

const derived = crypto.hkdfSync(
  'sha256',
  oauthKey,
  Buffer.alloc(0),
  Buffer.from('operon:aes-256-gcm:oauth'),
  32,
);
const nonce = crypto.randomBytes(12);
const cipher = crypto.createCipheriv('aes-256-gcm', Buffer.from(derived), nonce);
cipher.setAAD(Buffer.from('v2:oauth'));
const ciphertext = Buffer.concat([
  cipher.update(Buffer.from(JSON.stringify(token))),
  cipher.final(),
  cipher.getAuthTag(),
]);
const encrypted = `v2:${Buffer.concat([nonce, ciphertext]).toString('base64')}`;
fs.writeFileSync(tokenPath, encrypted);
fs.chmodSync(tokenPath, 0o600);

console.log(`prepared ${profile}`);
NODE
}

science_status() {
  "$SCIENCE_BIN" status --data-dir "$PROFILE_DIR" --config "$CONFIG_PATH"
}

status_port() {
  printf '%s\n' "$1" | sed -n 's/.*"port"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n 1
}

daemon_health_ok() {
  local port="$1"
  [ -n "$port" ] || return 1
  command -v curl >/dev/null 2>&1 || return 1
  curl --noproxy '*' -fsS --max-time 2 "http://127.0.0.1:$port/health" >/dev/null 2>&1
}

latest_logged_url() {
  [ -f "$SCIENCE_LOG" ] || return 1
  sed -n 's/.*Web UI → \(http[^[:space:]]*\).*/\1/p' "$SCIENCE_LOG" | tail -n 1
}

launch_science() {
  [ -x "$SCIENCE_BIN" ] || die "Claude Science CLI is not executable: $SCIENCE_BIN"

  "$SCIENCE_BIN" stop --data-dir "$PROFILE_DIR" --config "$CONFIG_PATH" >/dev/null 2>&1 || true

  log "starting Claude Science managed profile"
  ANTHROPIC_BASE_URL="$PROXY_URL" \
  ANTHROPIC_AUTH_TOKEN="PROXY_MANAGED" \
  ANTHROPIC_API_KEY="PROXY_MANAGED" \
    "$SCIENCE_BIN" serve \
      --port 0 \
      --detached \
      --no-browser \
      --no-auto-update \
      --data-dir "$PROFILE_DIR" \
      --config "$CONFIG_PATH" >/dev/null

  local attempt=0
  local science_port=""
  while [ "$attempt" -lt 80 ]; do
    if STATUS_JSON="$(science_status 2>/dev/null)"; then
      if printf '%s' "$STATUS_JSON" | grep -q '"running"[[:space:]]*:[[:space:]]*true'; then
        printf '%s\n' "$STATUS_JSON" >"$PROFILE_DIR/last-status.json"
        break
      fi
      science_port="$(status_port "$STATUS_JSON")"
      if daemon_health_ok "$science_port"; then
        printf '%s\n' "$STATUS_JSON" >"$PROFILE_DIR/last-status.json"
        log "Claude Science health endpoint is ready on port $science_port"
        break
      fi
    fi
    sleep 0.25
    attempt=$((attempt + 1))
  done

  if [ "$attempt" -ge 80 ]; then
    science_status >&2 || true
    die "Claude Science did not report running"
  fi

  SCIENCE_URL=""
  if URL_OUTPUT="$("$SCIENCE_BIN" url --data-dir "$PROFILE_DIR" --config "$CONFIG_PATH" 2>/dev/null)"; then
    SCIENCE_URL="$(printf '%s\n' "$URL_OUTPUT" | grep -E '^https?://' | head -n 1)"
  fi
  if [ -z "$SCIENCE_URL" ]; then
    SCIENCE_URL="$(latest_logged_url || true)"
  fi
  if [ -z "$SCIENCE_URL" ]; then
    die "Claude Science URL command did not return a URL"
  fi

  log "Claude Science URL: $SCIENCE_URL"
  if [ "$OPEN_BROWSER" -eq 1 ]; then
    if command -v open >/dev/null 2>&1; then
      open "$SCIENCE_URL"
    else
      log "open command unavailable; open the URL manually"
    fi
  fi
}

SHIM_ACTIVE=0
if should_use_shim; then
  SHIM_ACTIVE=1
fi

if [ "$SHIM_ACTIVE" -eq 1 ] && same_endpoint "$PROXY_URL" "$SHIM_URL" && [ -z "${SCIENCE_SHIM_TARGET:-}" ]; then
  SHIM_TARGET="http://127.0.0.1:15721"
fi

if [ "$SHIM_ACTIVE" -eq 1 ]; then
  HOST="$(url_host "$SHIM_TARGET")"
  PORT="$(url_port "$SHIM_TARGET")"
  SCIENCE_PROXY_URL="$SHIM_URL"
  SHIM_HOST="$(url_host "$SHIM_URL")"
  SHIM_PORT="$(url_port "$SHIM_URL")"
else
  HOST="$(url_host "$PROXY_URL")"
  PORT="$(url_port "$PROXY_URL")"
  SCIENCE_PROXY_URL="$PROXY_URL"
fi

log "profile: $PROFILE_DIR"
log "cc-switch proxy: $PROXY_URL"
if [ "$SHIM_ACTIVE" -eq 1 ]; then
  log "Science shim:    $SHIM_URL -> $SHIM_TARGET"
  log "Science proxy:   $SCIENCE_PROXY_URL"
else
  log "Science proxy:   $SCIENCE_PROXY_URL"
fi

prepare_science_profile
start_cc_switch_if_needed "$HOST" "$PORT"
if [ "$SHIM_ACTIVE" -eq 1 ]; then
  start_science_shim "$SHIM_HOST" "$SHIM_PORT"
fi
PROXY_URL="$SCIENCE_PROXY_URL"
launch_science

log "ready"
