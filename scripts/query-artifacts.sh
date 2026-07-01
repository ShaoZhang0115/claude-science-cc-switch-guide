#!/usr/bin/env bash
set -euo pipefail

PROFILE_DIR="${CC_SWITCH_SCIENCE_PROFILE:-$HOME/.cc-switch/claude-science-proxy}"
DB_PATH="${CC_SWITCH_SCIENCE_DB:-$PROFILE_DIR/operon-cli.db}"
PATTERN="${1:-cc_switch_%}"

case "$PATTERN" in
  *[!A-Za-z0-9_%.:-]*)
    printf 'Unsupported pattern. Use only letters, numbers, _, %%, ., :, or -.\n' >&2
    exit 2
    ;;
esac

if ! command -v sqlite3 >/dev/null 2>&1; then
  printf 'sqlite3 is required.\n' >&2
  exit 1
fi

if [ ! -f "$DB_PATH" ]; then
  printf 'Claude Science DB not found: %s\n' "$DB_PATH" >&2
  exit 1
fi

sqlite3 -header -column "$DB_PATH" "
select
  a.filename,
  a.frame_id,
  a.id as artifact_id,
  v.checksum,
  v.size_bytes
from artifacts a
left join artifact_versions v on v.id = a.latest_version_id
where a.filename like '$PATTERN'
order by a.created_at desc;
"

