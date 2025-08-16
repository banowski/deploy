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

cd "$RELEASE_DIR"

"${REMOTE_PHP_BIN:-php}" bin/console doctrine:migrations:migrate -n --env=prod
"${REMOTE_PHP_BIN:-php}" bin/console cache:clear --env=prod --no-warmup
"${REMOTE_PHP_BIN:-php}" bin/console cache:warmup --env=prod
