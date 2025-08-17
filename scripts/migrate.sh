#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/helpers.sh"
load_config
parse_ssh

remote_run_in_deploy "$(interpolate "{{REMOTE_PHP_BIN}} -v >/dev/null 2>&1 && {{REMOTE_PHP_BIN}} bin/console about --env=prod --no-ansi")" >/dev/null

if [[ "${MIGRATIONS_ENABLED}" != "true" ]]; then
  warn "Migrations disabled"
  exit 0
fi

remote_run_in_deploy "$(interpolate "{{REMOTE_PHP_BIN}} bin/console doctrine:migrations:migrate -n --allow-no-migration --env=prod -q --no-ansi")" >/dev/null
ok "Migrations done"
