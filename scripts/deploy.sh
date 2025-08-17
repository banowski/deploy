#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/helpers.sh"
load_config
parse_ssh
require_cmd rsync

EXCLUDES_DEPLOY="${PROJECT_ROOT}/deploy/.rsync-excludes.deploy"
write_excludes_file "${EXCLUDES_DEPLOY}"
awk '!/^(vendor|node_modules)$/' "${EXCLUDES_DEPLOY}" > "${EXCLUDES_DEPLOY}.tmp" && mv "${EXCLUDES_DEPLOY}.tmp" "${EXCLUDES_DEPLOY}"

[[ -d "${BUILD_TMP}" ]] || die "BUILD_TMP not found"
BACKUP_PATH=""

on_error() {
  err "Deploy failed"
  if [[ -n "${BACKUP_PATH}" ]]; then
    "${SCRIPT_DIR}/restore.sh" "${BACKUP_PATH}" || true
  fi
  exit 1
}
trap on_error ERR

if [[ "${DRY_RUN}" != "true" ]]; then
  if ${SSH_RSH} "${SSH_HOST}" "bash -lc 'test -d \"${REMOTE_BASE_PATH}/${REMOTE_DEPLOY_FOLDER}\"'"; then
    BACKUP_PATH="$("${SCRIPT_DIR}/backup.sh" | tail -n1)"
  else
    warn "Skipping backup (first deploy)"
  fi
fi

log "Rsync to remote"
RSYNC_OPTS="$(rsync_common_opts "${EXCLUDES_DEPLOY}")"
rsync ${RSYNC_OPTS} -e "${SSH_RSH}" --progress "${BUILD_TMP}/" "${SSH_HOST}:${REMOTE_BASE_PATH}/${REMOTE_DEPLOY_FOLDER}/"

if [[ "${MIGRATIONS_ENABLED}" == "true" && "${DRY_RUN}" != "true" ]]; then
  "${SCRIPT_DIR}/migrate.sh"
fi

if [[ "${#REMOTE_POST_ACTIVATE_COMMANDS[@]}" -gt 0 && "${DRY_RUN}" != "true" ]]; then
  for c in "${REMOTE_POST_ACTIVATE_COMMANDS[@]}"; do
    cmd="$(interpolate "$c")"
    log "$cmd"
    remote_run_in_deploy "$cmd" > /dev/null
  done
fi

ok "Deploy finished"
