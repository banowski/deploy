#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/helpers.sh"

RELEASES_PATH="${REMOTE_BASE_PATH}/${RELEASES_DIR}"
CURRENT_PATH="${REMOTE_BASE_PATH}/${CURRENT_SYMLINK}"

log "Fetching releases on server"
remote_run "ls -1t '$RELEASES_PATH' > '$RELEASES_PATH/.list'"

# Pull list locally
TMP="$(mktemp)"
if ${DRY_RUN:-false}; then
  log "(dry-run) would fetch $RELEASES_PATH/.list"
else
  eval "$SSH_CMD -- 'cat \"$RELEASES_PATH/.list\"'" > "$TMP" 2>/dev/null || eval "$SSH_CMD 'cat \"$RELEASES_PATH/.list\"'" > "$TMP"
fi

mapfile -t rels < "$TMP" || true
rm -f "$TMP"

[[ ${#rels[@]} -ge 2 ]] || die "Not enough releases to rollback."
TARGET="${rels[1]}"

log "Rolling back to: $TARGET"
if [[ "${USE_SYMLINK}" == "true" ]]; then
  remote_run "ln -sfn '$RELEASES_PATH/$TARGET' '$CURRENT_PATH'"
else
  remote_run "rm -rf '${CURRENT_PATH}.prev'; mv '$CURRENT_PATH' '${CURRENT_PATH}.prev'; mv '$RELEASES_PATH/$TARGET' '$CURRENT_PATH'"
fi

log "Rollback complete → $TARGET"
