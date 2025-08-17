#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

if [[ -t 1 ]]; then BOLD=$'\033[1m'; DIM=$'\033[2m'; RESET=$'\033[0m'; RED=$'\033[31m'; GREEN=$'\033[32m'; YELLOW=$'\033[33m'; BLUE=$'\033[34m'; else BOLD=''; DIM=''; RESET=''; RED=''; GREEN=''; YELLOW=''; BLUE=''; fi
log()  { printf "%s%s%s\n" "${BLUE}"  "$*" "${RESET}" >&2; }
ok()   { printf "%s%s%s\n" "${GREEN}" "$*" "${RESET}" >&2; }
warn() { printf "%s%s%s\n" "${YELLOW}" "$*" "${RESET}" >&2; }
err()  { printf "%s%s%s\n" "${RED}"   "$*" "${RESET}" >&2; }
die() { err "$*"; exit 1; }
require_cmd() { command -v "$1" >/dev/null 2>&1 || die "Missing command: $1"; }
ts() { date +"%Y%m%d%H%M%S"; }
load_config() { source "${PROJECT_ROOT}/deploy/default.conf"; source "${PROJECT_ROOT}/deploy/deploy.conf"; }
parse_ssh() { [[ -n "${SSH_CMD:-}" ]] || die "SSH_CMD not set"; SSH_HOST="${SSH_CMD##* }"; SSH_RSH="${SSH_CMD% *}"; }
write_excludes_file() { local file="$1"; : > "$file"; shift || true; local arr=("$@"); if [[ ${#arr[@]} -eq 0 ]]; then arr=("${RSYNC_EXCLUDES[@]}"); fi; for e in "${arr[@]}"; do printf "%s\n" "$e" >> "$file"; done; }
rsync_common_opts() { local drv=""; [[ "${DRY_RUN}" == "true" ]] && drv="--dry-run -v"; printf "%s %s --exclude-from=%s" "${RSYNC_EXTRA_OPTS}" "${drv}" "$1"; }
interpolate() { local s="$1"; for v in REMOTE_PHP_BIN REMOTE_BASE_PATH REMOTE_DEPLOY_FOLDER; do local val="${!v:-}"; s="${s//\{\{$v\}\}/$val}"; done; printf "%s" "$s"; }
remote_run_in_base() { ${SSH_RSH} "${SSH_HOST}" "bash -lc 'cd \"${REMOTE_BASE_PATH}\" && $1'"; }
remote_run_in_deploy() { ${SSH_RSH} "${SSH_HOST}" "bash -lc 'cd \"${REMOTE_BASE_PATH}/${REMOTE_DEPLOY_FOLDER}\" && $1'"; }
escape_sq() { printf "%s" "$1" | sed "s/'/'\\\\''/g"; }

parse_db_from_content() {
  local content="$1"
  local url appenv scheme rest userpass hostdb user pass hostport dbq dbname host port
  url="$(printf "%s\n" "$content" | grep -E '^DATABASE_URL=' | head -n1 | sed 's/^DATABASE_URL=//; s/^"//; s/"$//')"
  appenv="$(printf "%s\n" "$content" | grep -E '^APP_ENV=' | head -n1 | awk -F= '{print $2}')"
  [[ -z "${appenv:-}" ]] && appenv="prod"
  [[ -z "${url:-}" ]] && { echo "SCHEME="; echo "DBUSER="; echo "DBPASS="; echo "DBHOST="; echo "DBPORT="; echo "DBNAME="; return; }
  scheme="${url%%://*}"; rest="${url#*://}"
  userpass="${rest%@*}"; hostdb="${rest#*@}"
  user="${userpass%%:*}"; pass="${userpass#*:}"; pass="${pass%%@*}"
  hostport="${hostdb%%/*}"; dbq="${hostdb#*/}"
  dbname="${dbq%%\?*}"; dbname="${dbname//%kernel.environment%/${appenv}}"
  host="${hostport%%:*}"; port="${hostport#*:}"; [[ "$port" == "$host" ]] && port=""
  echo "SCHEME=$scheme"; echo "DBUSER=$user"; echo "DBPASS=$pass"; echo "DBHOST=$host"; echo "DBPORT=$port"; echo "DBNAME=$dbname"
}

parse_db_url_snippet='
set -euo pipefail
url="$(grep -E "^DATABASE_URL=" .env.prod | head -n1 | sed "s/^DATABASE_URL=//; s/^\\\"//; s/\\\"$//")"
appenv="$(grep -E "^APP_ENV=" .env.prod | head -n1 | awk -F= "{print \$2}"; true)"
[[ -z "${appenv:-}" ]] && appenv="prod"
scheme="${url%%://*}"
rest="${url#*://}"
userpass="${rest%@*}"
hostdb="${rest#*@}"
user="${userpass%%:*}"
pass="${userpass#*:}"; pass="${pass%%@*}"
hostport="${hostdb%%/*}"
dbq="${hostdb#*/}"
dbname="${dbq%%\?*}"
dbname="${dbname//%kernel.environment%/${appenv}}"
host="${hostport%%:*}"
port="${hostport#*:}"; if [[ "$port" == "$host" ]]; then port=""; fi
echo "SCHEME=$scheme"
echo "DBUSER=$user"
echo "DBPASS=$pass"
echo "DBHOST=$host"
echo "DBPORT=$port"
echo "DBNAME=$dbname"
'
