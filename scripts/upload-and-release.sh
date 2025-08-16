#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/helpers.sh"

require_cmd rsync tar

PKG_PATH="${1:-}"
RELEASE="${2:-$(compute_release)}"
[[ -f "$PKG_PATH" ]] || die "Usage: $0 /path/to/package.tar.gz <release>"

REMOTE_DEPLOY_DIR="${REMOTE_BASE_PATH}/.deploy"
REMOTE_BIN_DIR="${REMOTE_DEPLOY_DIR}/bin"
REMOTE_CONF_PATH="${REMOTE_DEPLOY_DIR}/deploy.conf"
REMOTE_TMP_DIR="${REMOTE_BASE_PATH}/tmp_deploy"
REMOTE_PKG_PATH="${REMOTE_TMP_DIR}/${PACKAGE_NAME_PREFIX:-sylius-deploy}-${RELEASE}.tar.gz"

log "Release: $RELEASE"
log "Uploading remote scripts & config"
remote_run "mkdir -p '$REMOTE_BIN_DIR' '$REMOTE_TMP_DIR'"
# push remote scripts
rsync_upload "${SCRIPT_DIR}/remote-activate.sh" "${REMOTE_BIN_DIR}/"
rsync_upload "${SCRIPT_DIR}/remote-backup-db.sh" "${REMOTE_BIN_DIR}/"
rsync_upload "${SCRIPT_DIR}/migrate-and-clear.sh" "${REMOTE_BIN_DIR}/"
# push deploy.conf (non-secret)
rsync_upload "${DEPLOY_DIR}/deploy.conf" "${REMOTE_CONF_PATH}"

log "Uploading package → ${REMOTE_PKG_PATH}"
if ${DRY_RUN:-false}; then
  log "(dry-run) skip package upload"
else
  # Use rsync over SSH wrapper
  rsync ${RSYNC_EXTRA_OPTS:-"-az"} "${PKG_PATH}" "$REMOTE_PKG_PATH" -e "$SSH_CMD"
fi

log "Activating release on server"
remote_run "bash '$REMOTE_BIN_DIR/remote-activate.sh' --release '$RELEASE' --package '$REMOTE_PKG_PATH'"

log "Pruning old releases"
remote_run "bash '$REMOTE_BIN_DIR/remote-activate.sh' --prune-only"

log "Done."
