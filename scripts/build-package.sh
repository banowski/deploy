#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/helpers.sh"

require_cmd git tar composer yarn

RELEASE="${RELEASE:-$(compute_release)}"
BUILD_ROOT="${BUILD_TMP:-${DEPLOY_DIR}/.deploy_build}"
BUILD_DIR="${BUILD_ROOT}/${RELEASE}"
PACKAGE_NAME="${PACKAGE_NAME_PREFIX:-sylius-deploy}-${RELEASE}.tar.gz"
PACKAGE_PATH="${BUILD_ROOT}/${PACKAGE_NAME}"

log "Release: $RELEASE"
mkdir -p "$BUILD_DIR"

# Export source with git archive
REF="${TAG:-${REF:-HEAD}}"
log "Exporting source from ref: $REF"
git -C "$PROJECT_ROOT" rev-parse --verify "$REF" >/dev/null 2>&1 || die "Git ref not found: $REF"
git -C "$PROJECT_ROOT" archive "$REF" | tar -x -C "$BUILD_DIR"

# Composer (local)
pushd "$BUILD_DIR" >/dev/null
log "composer install ${COMPOSER_FLAGS:-}"
composer install ${COMPOSER_FLAGS:-}

# Yarn build (local)
log "yarn install ${YARN_FLAGS:-}"
yarn install ${YARN_FLAGS:-}
log "${ASSETS_BUILD_CMD:-yarn build}"
bash -lc "${ASSETS_BUILD_CMD:-yarn build}"

# Include env file if configured
if [[ -n "${ENV_FILE_SOURCE:-}" && -f "${ENV_FILE_SOURCE}" ]]; then
  log "Copy env → .env.prod"
  cp -f "${ENV_FILE_SOURCE}" ".env.prod"
fi

popd >/dev/null

# Create tar.gz
mkdir -p "$BUILD_ROOT"
log "Packaging → ${PACKAGE_PATH}"
tar -C "$BUILD_DIR" -czf "$PACKAGE_PATH" .

log "Done. Package at: ${PACKAGE_PATH}"
