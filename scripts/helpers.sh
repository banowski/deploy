#!/usr/bin/env bash
set -euo pipefail

# Resolve dirs
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_ROOT="$(cd "$DEPLOY_DIR/.." && pwd)"

CONF_FILE="${DEPLOY_DIR}/deploy.conf"
if [[ ! -f "$CONF_FILE" ]]; then
  echo "Missing ${CONF_FILE}. Copy default.conf.example → deploy.conf and adjust." >&2
  exit 1
fi

# shellcheck disable=SC1090
source "$CONF_FILE"

# -------- Helpers --------
log() { printf "[%s] %s\n" "$(date +'%F %T')" "$*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

require_cmd() {
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || die "Command not found: $c"
  done
}

# Try "$SSH_CMD -- '<cmd>'" first, then "$SSH_CMD '<cmd>'"
remote_run() {
  local cmd="$1"
  if ${DRY_RUN:-false}; then log "(dry-run) remote: $cmd"; return 0; fi
  set +e
  eval "$SSH_CMD -- '$cmd'"
  local rc=$?
  if [[ $rc -ne 0 ]]; then
    eval "$SSH_CMD '$cmd'"
    rc=$?
  fi
  set -e
  return $rc
}

# Upload file/dir to remote path using rsync (respect RSYNC_EXCLUDES & RSYNC_EXTRA_OPTS)
rsync_upload() {
  local src="$1"
  local dest="$2"
  local exclude_opts=()
  if [[ ${#RSYNC_EXCLUDES[@]} -gt 0 ]]; then
    for e in "${RSYNC_EXCLUDES[@]}"; do exclude_opts+=(--exclude "$e"); done
  fi
  local opts="${RSYNC_EXTRA_OPTS:-"-az"}"
  if ${DRY_RUN:-false}; then
    log "(dry-run) rsync $opts ${exclude_opts[*]} '$src' -> '$dest'"
    return 0
  fi
  rsync $opts "${exclude_opts[@]}" -e "sh -c '$SSH_CMD cat >/dev/null; true' || true" "$src" "$dest" 2>/dev/null \
    || rsync $opts "${exclude_opts[@]}" -e "$SSH_CMD" "$src" "$dest"
}

# Join array by delimiter
join_by() { local IFS="$1"; shift; echo "$*"; }

# Render simple templates: replaces {{KEY}} with value of variable KEY from current env
render_cmd() {
  local tmpl="$1"
  local out="$tmpl"
  while [[ "$out" =~ \{\{([A-Z0-9_]+)\}\} ]]; do
    local key="${BASH_REMATCH[1]}"
    local val="${!key:-}"
    out="${out//\{\{$key\}\}/$val}"
  done
  echo "$out"
}

# Compute release name if not provided
compute_release() {
  local ref="${TAG:-${REF:-HEAD}}"
  if git -C "$PROJECT_ROOT" rev-parse --verify "$ref" >/dev/null 2>&1; then
    local short; short="$(git -C "$PROJECT_ROOT" rev-parse --short "$ref")"
    echo "${short}-$(date +%Y%m%d%H%M%S)"
  else
    echo "r-$(date +%Y%m%d%H%M%S)"
  fi
}
