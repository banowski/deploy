#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/helpers.sh"
load_config
parse_ssh

TS="$(ts)"
REMOTE_BACKUP_DIR="${REMOTE_BASE_PATH}/backups/${TS}"

if ! ${SSH_RSH} "${SSH_HOST}" "bash -lc 'test -d \"${REMOTE_BASE_PATH}/${REMOTE_DEPLOY_FOLDER}\"'"; then
  warn "Remote project folder missing; skipping backup"
  printf "%s\n" ""
  exit 0
fi

log "Create remote backup dir"
remote_run_in_base "mkdir -p '$(escape_sq "${REMOTE_BACKUP_DIR}")'"

log "Backup project files"
remote_run_in_deploy "tar -czf '$(escape_sq "${REMOTE_BACKUP_DIR}")/project.tar.gz' ."

if [[ "${DB_BACKUP_ENABLED}" == "true" ]]; then
  log "Resolve DB credentials"
  DB_ENV_REMOTE="$(${SSH_RSH} "${SSH_HOST}" "bash -lc 'cd \"${REMOTE_BASE_PATH}/${REMOTE_DEPLOY_FOLDER}\" 2>/dev/null && test -f .env.prod && cat .env.prod || true'" || true)"
  if [[ -n "${DB_ENV_REMOTE}" ]]; then
    PARSED="$(parse_db_from_content "${DB_ENV_REMOTE}")"
  elif [[ -f "${ENV_FILE_SOURCE}" ]]; then
    PARSED="$(parse_db_from_content "$(cat "${ENV_FILE_SOURCE}")")"
  else
    warn "No .env.prod found (remote/local); skipping DB backup"
    PARSED=""
  fi

  if [[ -n "${PARSED}" ]]; then
    eval "${PARSED}"
    if [[ "${SCHEME}" =~ ^(mysql|mariadb)$ && -n "${DBHOST}" && -n "${DBUSER}" && -n "${DBNAME}" ]]; then
      log "Backup database"
      CMD="MYSQL_PWD='$(escape_sq "${DBPASS}")' ${REMOTE_MYSQLDUMP_BIN} -h '$(escape_sq "${DBHOST}")' -u '$(escape_sq "${DBUSER}")'"
      [[ -n "${DBPORT}" ]] && CMD="${CMD} -P '$(escape_sq "${DBPORT}")'"
      CMD="${CMD} '$(escape_sq "${DBNAME}")' | gzip > '$(escape_sq "${REMOTE_BACKUP_DIR}")/db.sql.gz'"
      remote_run_in_deploy "${CMD}"
    else
      warn "Incomplete DB credentials; skipping DB backup"
    fi
  fi
fi

ok "Backup ready: ${REMOTE_BACKUP_DIR}"
printf "%s\n" "${REMOTE_BACKUP_DIR}"
