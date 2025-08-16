#!/usr/bin/env bash
set -euo pipefail

# Args
RELEASE=""
PACKAGE=""
PRUNE_ONLY=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --release) RELEASE="$2"; shift 2;;
    --package) PACKAGE="$2"; shift 2;;
    --prune-only) PRUNE_ONLY=true; shift;;
    *) echo "Unknown arg: $1" >&2; exit 2;;
  esac
done

DEPLOY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONF_FILE="${DEPLOY_DIR}/deploy.conf"
source "$CONF_FILE"

log() { printf "[%s] %s\n" "$(date +'%F %T')" "$*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

RELEASES_PATH="${REMOTE_BASE_PATH}/${RELEASES_DIR}"
SHARED_PATH="${REMOTE_BASE_PATH}/${SHARED_DIR}"
CURRENT_PATH="${REMOTE_BASE_PATH}/${CURRENT_SYMLINK}"

mkdir -p "$RELEASES_PATH" "$SHARED_PATH" "${SHARED_PATH}/backups"

# prune only
if $PRUNE_ONLY; then
  mapfile -t rels < <(ls -1t "$RELEASES_PATH" 2>/dev/null || true)
  keep=${KEEP_RELEASES:-5}
  if [[ ${#rels[@]} -gt $keep ]]; then
    for r in "${rels[@]:$keep}"; do
      log "Prune: $r"
      rm -rf "${RELEASES_PATH}/${r}"
    done
  fi
  exit 0
fi

[[ -n "$RELEASE" && -n "$PACKAGE" ]] || die "Missing --release and/or --package"

NEW_RELEASE_DIR="${RELEASES_PATH}/${RELEASE}"
mkdir -p "$NEW_RELEASE_DIR"

log "Extracting package"
tar -xzf "$PACKAGE" -C "$NEW_RELEASE_DIR"

# Shared dirs/files
log "Linking shared dirs"
for d in "${SHARED_DIRS[@]}"; do
  mkdir -p "${SHARED_PATH}/$d"
  mkdir -p "$(dirname "${NEW_RELEASE_DIR}/$d")"
  rm -rf "${NEW_RELEASE_DIR}/$d"
  ln -s "${SHARED_PATH}/$d" "${NEW_RELEASE_DIR}/$d"
done

log "Preparing shared files"
for f in "${SHARED_FILES[@]}"; do
  if [[ ! -f "${SHARED_PATH}/$f" && -f "${NEW_RELEASE_DIR}/$f" ]]; then
    cp -f "${NEW_RELEASE_DIR}/$f" "${SHARED_PATH}/$f"
  fi
  rm -f "${NEW_RELEASE_DIR}/$f"
  ln -s "${SHARED_PATH}/$f" "${NEW_RELEASE_DIR}/$f"
done

# Ensure Symfony reads prod env: link .env.local -> .env.prod if exists
if [[ -f "${NEW_RELEASE_DIR}/.env.prod" ]]; then
  ln -sfn ".env.prod" "${NEW_RELEASE_DIR}/.env.local"
fi

# DB backup (before migrations)
if [[ "${DB_BACKUP_ENABLED}" == "true" ]]; then
  log "DB backup"
  bash "${DEPLOY_DIR}/bin/remote-backup-db.sh" --release-dir "$NEW_RELEASE_DIR"
fi

# Migrations & cache
if [[ "${MIGRATIONS_ENABLED}" == "true" ]]; then
  log "Running migrations & cache ops"
  bash "${DEPLOY_DIR}/bin/migrate-and-clear.sh" --release-dir "$NEW_RELEASE_DIR"
fi

# Atomic switch
log "Switching current → $RELEASE"
if [[ "${USE_SYMLINK}" == "true" ]]; then
  ln -sfn "$NEW_RELEASE_DIR" "$CURRENT_PATH"
else
  # rename-swap fallback
  PREV="${CURRENT_PATH}.prev"
  rm -rf "$PREV"
  if [[ -e "$CURRENT_PATH" && ! -L "$CURRENT_PATH" ]]; then
    mv "$CURRENT_PATH" "$PREV"
  fi
  mv "$NEW_RELEASE_DIR" "$CURRENT_PATH"
fi

# Post-activate commands
if [[ -n "${REMOTE_POST_ACTIVATE_COMMANDS[*]}" ]]; then
  log "Post-activate commands"
  pushd "$CURRENT_PATH" >/dev/null
  for cmd in "${REMOTE_POST_ACTIVATE_COMMANDS[@]}"; do
    # replace {{REMOTE_PHP_BIN}} etc.
    eval "$(declare -p REMOTE_PHP_BIN >/dev/null 2>&1 && echo true || echo false)" >/dev/null
    RENDERED="$cmd"
    RENDERED="${RENDERED//\{\{REMOTE_PHP_BIN\}\}/$REMOTE_PHP_BIN}"
    log "→ $RENDERED"
    bash -lc "$RENDERED"
  done
  popd >/dev/null
fi

log "Activated: $RELEASE"
