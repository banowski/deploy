#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/helpers.sh"
load_config
require_cmd rsync
require_cmd "${COMPOSER_BIN}"
require_cmd "${YARN_BIN}"

EXCLUDES_BUILD="${PROJECT_ROOT}/spruce/.rsync-excludes.build"
write_excludes_file "${EXCLUDES_BUILD}" "${RSYNC_EXCLUDES[@]}" "vendor" "node_modules" "$(basename "${BUILD_TMP}")"

log "Cleaning ${BUILD_TMP}"
rm -rf "${BUILD_TMP}"
mkdir -p "${BUILD_TMP}"

log "Sync sources → ${BUILD_TMP}"
rsync $(rsync_common_opts "${EXCLUDES_BUILD}") -e "ssh" --progress "${PROJECT_ROOT}/" "${BUILD_TMP}/"

pushd "${BUILD_TMP}" >/dev/null
export COMPOSER_NO_INTERACTION=1
export COMPOSER_MEMORY_LIMIT=${COMPOSER_MEMORY_LIMIT:--1}
export APP_ENV=${APP_ENV:-prod}
export APP_DEBUG=${APP_DEBUG:-0}
export SYMFONY_ENV=${SYMFONY_ENV:-$APP_ENV}
unset COMPOSER_DISABLE_PLUGINS
unset COMPOSER_NO_PLUGINS

[[ -f composer.lock ]] || die "composer.lock missing"

COMPOSER_FLAGS_EFF="${COMPOSER_FLAGS:-}"
COMPOSER_FLAGS_EFF="$(printf '%s' "${COMPOSER_FLAGS_EFF}" | sed 's/--no-plugins//g')"
case " ${COMPOSER_FLAGS_EFF} " in *" --no-scripts "*) : ;; *) COMPOSER_FLAGS_EFF="${COMPOSER_FLAGS_EFF} --no-scripts" ;; esac
log "composer install ${COMPOSER_FLAGS_EFF}"
${COMPOSER_BIN} install ${COMPOSER_FLAGS_EFF}

log "composer dump-autoload --no-dev --no-scripts"
${COMPOSER_BIN} dump-autoload --no-dev --no-scripts

[[ -f vendor/autoload_runtime.php ]] || die "Missing vendor/autoload_runtime.php (plugins disabled?). Check env/config and run build again."

log "yarn install ${YARN_FLAGS}"
${YARN_BIN} install ${YARN_FLAGS}

if [[ -n "${ASSETS_BUILD_CMD:-}" ]]; then
  log "${ASSETS_BUILD_CMD}"
  bash -lc "${ASSETS_BUILD_CMD}"
fi

if [[ "${COPY_ENV}" == "true" && -f "${ENV_FILE_SOURCE}" ]]; then
  if [[ "$(cd "${PROJECT_ROOT}" && realpath "${ENV_FILE_SOURCE}")" != "$(realpath ".env.prod")" ]]; then
    log "Copy env → .env.prod"
    cp -f "${ENV_FILE_SOURCE}" ".env.prod"
  fi
fi
popd >/dev/null

ok "Build ready at: ${BUILD_TMP}"
printf "%s\n" "${BUILD_TMP}"
