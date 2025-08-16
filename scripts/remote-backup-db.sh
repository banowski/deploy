#!/usr/bin/env bash
set -euo pipefail

RELEASE_DIR=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --release-dir) RELEASE_DIR="$2"; shift 2;;
    *) echo "Unknown arg: $1" >&2; exit 2;;
  esac
done
[[ -n "$RELEASE_DIR" ]] || { echo "Missing --release-dir"; exit 2; }

DEPLOY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${DEPLOY_DIR}/deploy.conf"

log() { printf "[%s] %s\n" "$(date +'%F %T')" "$*"; }

# Try parse from env file if DB_* not set
parse_db_from_env() {
  local envf="${RELEASE_DIR}/.env.prod"
  [[ -f "$envf" ]] || return 0
  local line url
  line="$(grep -E '^DATABASE_URL=' "$envf" | tail -n1 || true)"
  [[ -n "$line" ]] || return 0
  url="${line#DATABASE_URL=}"
  url="${url%\"}"; url="${url#\"}"
  # mysql://user:pass@host:port/dbname?opt
  local u p h pr d
  u="$(echo "$url" | sed -E 's#^[a-zA-Z0-9+]+://([^:]+):.*#\1#')"
  p="$(echo "$url" | sed -E 's#^[a-zA-Z0-9+]+://[^:]+:([^@]+)@.*#\1#')"
  h="$(echo "$url" | sed -E 's#^[a-zA-Z0-9+]+://[^@]+@([^:/?]+).*#\1#')"
  pr="$(echo "$url" | sed -nE 's#^[a-zA-Z0-9+]+://[^@]+@[^:/?]+:([0-9]+).*#\1#p')"
  d="$(echo "$url" | sed -E 's#^[a-zA-Z0-9+]+://[^/]+/([^?]+).*#\1#')"
  [[ -z "${DB_USER:-}" ]] && DB_USER="$u" || true
  [[ -z "${DB_HOST:-}" ]] && DB_HOST="$h" || true
  [[ -z "${DB_PORT:-}" ]] && DB_PORT="${pr:-3306}" || true
  [[ -z "${DB_NAME:-}" ]] && DB_NAME="$d" || true
  export DB_PASS="$p"
}

parse_db_from_env

BACKUP_DIR="${SHARED_DIR:+${REMOTE_BASE_PATH}/${SHARED_DIR}/backups}"
mkdir -p "$BACKUP_DIR"

STAMP="$(date +%Y%m%d-%H%M%S)"
OUT="${BACKUP_DIR}/${DB_NAME:-db}_${STAMP}.sql.gz"

log "mysqldump → ${OUT}"
if [[ -n "${DB_PASS:-}" ]]; then
  "${REMOTE_MYSQLDUMP_BIN:-mysqldump}" -h "${DB_HOST:-localhost}" -P "${DB_PORT:-3306}" -u "${DB_USER:-root}" -p"${DB_PASS}" "${DB_NAME}" | gzip -c > "$OUT"
else
  # prompt password interactively if not available
  read -rs -p "DB password: " DB_PASS; echo
  "${REMOTE_MYSQLDUMP_BIN:-mysqldump}" -h "${DB_HOST:-localhost}" -P "${DB_PORT:-3306}" -u "${DB_USER:-root}" -p"${DB_PASS}" "${DB_NAME}" | gzip -c > "$OUT"
fi

log "Backup done."
