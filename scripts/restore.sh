#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/helpers.sh"
load_config
parse_ssh

SELECTED="${1:-}"
if [[ -z "${SELECTED}" ]]; then
  SELECTED="$( ${SSH_RSH} "${SSH_HOST}" "bash -lc 'ls -1dt \"${REMOTE_BASE_PATH}/backups\"/* 2>/dev/null | head -1'")"
fi
[[ "${SELECTED}" =~ ^/ ]] || die "Invalid backup path: ${SELECTED}"

log "Restoring files from ${SELECTED}"
remote_run_in_base "mkdir -p '${REMOTE_BASE_PATH}/.restore_tmp' && tar -xzf '${SELECTED}/project.tar.gz' -C '${REMOTE_BASE_PATH}/.restore_tmp'"
remote_run_in_base "rsync -az --delete '${REMOTE_BASE_PATH}/.restore_tmp/' '${REMOTE_BASE_PATH}/${REMOTE_DEPLOY_FOLDER}/' && rm -rf '${REMOTE_BASE_PATH}/.restore_tmp'"

if [[ -f "${PROJECT_ROOT}/deploy/deploy.conf" ]]; then :; fi
if [[ -n "${2:-}" ]]; then :; fi

if ${SSH_RSH} "${SSH_HOST}" "bash -lc 'test -f \"${REMOTE_BASE_PATH}/${REMOTE_DEPLOY_FOLDER}/.env.prod\"'"; then
  DB_ENV_REMOTE="$(${SSH_RSH} "${SSH_HOST}" "bash -lc 'cat \"${REMOTE_BASE_PATH}/${REMOTE_DEPLOY_FOLDER}/.env.prod\"'")"
else
  DB_ENV_REMOTE=""
fi

if [[ -z "${DB_ENV_REMOTE}" && -f "${ENV_FILE_SOURCE}" ]]; then
  DB_ENV_REMOTE="$(cat "${ENV_FILE_SOURCE}")"
fi

if [[ -n "${DB_ENV_REMOTE}" ]]; then
  eval "$(parse_db_from_content "${DB_ENV_REMOTE}")"
  if [[ "${SCHEME}" =~ ^(mysql|mariadb)$ && -n "${DBHOST}" && -n "${DBUSER}" && -n "${DBNAME}" ]]; then
    log "Restoring database"
    CMD="MYSQL_PWD='$(escape_sq "${DBPASS}")' ${REMOTE_MYSQL_BIN} --binary-mode=1 -h '$(escape_sq "${DBHOST}")' -u '$(escape_sq "${DBUSER}")'"
    [[ -n "${DBPORT}" ]] && CMD="${CMD} -P '$(escape_sq "${DBPORT}")'"
    CMD="${CMD} '$(escape_sq "${DBNAME}")'"
    remote_run_in_deploy "gzip -dc '$(escape_sq "${SELECTED}")/db.sql.gz' | ${CMD}"
  else
    warn "Incomplete DB credentials; skipping DB restore"
  fi
else
  warn "No .env.prod (remote/local); skipping DB restore"
fi


ok "Restore completed"
