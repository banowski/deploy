#!/usr/bin/env bash
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
set -euo pipefail

# Doctor: preflight check for deploy.conf + connectivity (local & remote)
# Usage:
#   ./spruce/scripts/doctor.sh              # full checks
#   ./spruce/scripts/doctor.sh --skip-db    # skip DB check even if .env.prod exists
#   ./spruce/scripts/doctor.sh --quick      # skip rsync dry-run & symlink test

# ---- solid path resolution ----
SCRIPT_PATH="${BASH_SOURCE[0]:-$0}"
SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_PATH")" && pwd -P)"

# shellcheck disable=SC1091
if [[ -r "$SCRIPT_DIR/helpers.sh" ]]; then
  source "$SCRIPT_DIR/helpers.sh"
else
  echo "helpers.sh not found at: $SCRIPT_DIR/helpers.sh" >&2
  exit 1
fi

# ---- args ----
SKIP_DB=false
QUICK=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-db) SKIP_DB=true; shift;;
    --quick)   QUICK=true; shift;;
    *) echo "Unknown arg: $1" >&2; exit 2;;
  esac
done

# ---- pretty output ----
GREEN="$(printf '\033[0;32m')" ; YELLOW="$(printf '\033[0;33m')" ; RED="$(printf '\033[0;31m')" ; NC="$(printf '\033[0m')"
PASS_COUNT=0; WARN_COUNT=0; FAIL_COUNT=0
_pass(){ printf "%b[OK]%b %s\n" "$GREEN" "$NC" "$*"; PASS_COUNT=$((PASS_COUNT+1)); }
_warn(){ printf "%b[WARN]%b %s\n" "$YELLOW" "$NC" "$*"; WARN_COUNT=$((WARN_COUNT+1)); }
_fail(){ printf "%b[FAIL]%b %s\n" "$RED" "$NC" "$*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

section(){ printf "\n=== %s ===\n" "$*"; }

# ---- 1) Local toolchain ----
section "Local toolchain"
LOCAL_REQ=(rsync ssh git)
OPT_REQ=(composer yarn)

ALL_OK=true
for c in "${LOCAL_REQ[@]}"; do
  if command -v "$c" >/dev/null 2>&1; then _pass "found: $c"; else _fail "missing: $c"; ALL_OK=false; fi
done
for c in "${OPT_REQ[@]}"; do
  if command -v "$c" >/dev/null 2>&1; then _pass "found: $c"; else _warn "recommended but missing: $c"; fi
done

# ---- 2) Config sanity ----
section "Config (deploy.conf)"
printf "SSH_CMD=%s\n"          "${SSH_CMD:-}"
printf "RSYNC_REMOTE=%s\n"     "${RSYNC_REMOTE:-}"
printf "RSYNC_RSH=%s\n"        "${RSYNC_RSH:-ssh}"
printf "REMOTE_BASE_PATH=%s\n" "${REMOTE_BASE_PATH:-}"
printf "RELEASES_DIR=%s\n"     "${RELEASES_DIR:-}"
printf "SHARED_DIR=%s\n"       "${SHARED_DIR:-}"
printf "CURRENT_SYMLINK=%s\n"  "${CURRENT_SYMLINK:-}"
printf "REMOTE_PHP_BIN=%s\n"   "${REMOTE_PHP_BIN:-php}"
[[ -n "${RSYNC_REMOTE:-}" ]]     && _pass "RSYNC_REMOTE set"     || { _fail "RSYNC_REMOTE is required (e.g. user@host)"; ALL_OK=false; }
[[ -n "${REMOTE_BASE_PATH:-}" ]] && _pass "REMOTE_BASE_PATH set" || { _fail "REMOTE_BASE_PATH missing"; ALL_OK=false; }

# ---- 3) SSH inline test ----
section "SSH connectivity"
if eval "$SSH_CMD -- 'echo ok'" >/dev/null 2>&1; then
  _pass "SSH_CMD supports inline commands with '--'"
elif eval "$SSH_CMD 'echo ok'" >/dev/null 2>&1; then
  _warn "SSH_CMD works only without '--' (fallback is handled, but consider fixing wrapper)"
else
  _fail "SSH_CMD failed to execute 'echo ok'"; ALL_OK=false
fi

# ---- 4) Remote FS & write ----
section "Remote filesystem"
BASE="${REMOTE_BASE_PATH}"
REL_PATH="${BASE}/${RELEASES_DIR}"
SHR_PATH="${BASE}/${SHARED_DIR}"
CUR_PATH="${BASE}/${CURRENT_SYMLINK}"
TMP_TAG="doctor_$RANDOM"
TMP_DIR="${BASE}/.${TMP_TAG}"

if remote_run "mkdir -p '$REL_PATH' '$SHR_PATH/backups' '$CUR_PATH'"; then
  _pass "Ensured releases/shared/current directories"
else
  _fail "Cannot create releases/shared/current under ${BASE}"; ALL_OK=false
fi

if remote_run "mkdir -p '$TMP_DIR' && echo test > '$TMP_DIR/ping' && rm -rf '$TMP_DIR'"; then
  _pass "Write permission OK in ${BASE}"
else
  _fail "No write permission in ${BASE}"; ALL_OK=false
fi

# ---- 5) Symlink capability (skip in quick) ----
section "Symlink test"
if $QUICK; then
  _warn "Skipped (quick mode)"
else
  if [[ "${USE_SYMLINK:-true}" == "true" ]]; then
    SYM_TGT="$(remote_path_shared)/.doctor_target_$RANDOM"
    SYM_LNK="$(remote_path_shared)/.doctor_link_$RANDOM"
    if remote_run "mkdir -p '$SYM_TGT' && ln -sfn '$SYM_TGT' '$SYM_LNK' && rm -rf '$SYM_LNK' '$SYM_TGT'"; then
      _pass "Symlinks supported"
    else
      _warn "Symlinks may be blocked; set USE_SYMLINK=false to use rename-swap"
    fi
  else
    _warn "Symlink usage disabled by config (USE_SYMLINK=false)"
  fi
fi

# ---- 6) PHP CLI & mysqldump ----
section "Remote PHP & mysqldump"
PHPV="$(remote_run "${REMOTE_PHP_BIN:-php} -r 'echo PHP_VERSION;'" || true)"
if [[ -n "${PHPV}" ]]; then
  _pass "PHP CLI: ${PHPV}"
  # parse X.Y safely (no subshell arithmetic with $(...))
  MAJOR="${PHPV%%.*}"
  REST="${PHPV#*.}"; MINOR="${REST%%.*}"
  # numeric compare
  if { [[ "$MAJOR" =~ ^[0-9]+$ ]] && [[ "$MINOR" =~ ^[0-9]+$ ]]; } && { [ "$MAJOR" -lt 8 ] || { [ "$MAJOR" -eq 8 ] && [ "$MINOR" -lt 1 ]; }; }; then
    _warn "PHP < 8.1 — may not satisfy newer Sylius requirements"
  fi
else
  _fail "Cannot run REMOTE_PHP_BIN='${REMOTE_PHP_BIN:-php}'"; ALL_OK=false
fi

if remote_run "command -v '${REMOTE_MYSQLDUMP_BIN:-mysqldump}' >/dev/null 2>&1"; then
  _pass "mysqldump found"
else
  _warn "mysqldump not found — DB backups will be disabled"
fi

# ---- 7) rsync dry-run (skip in quick) ----
section "Rsync dry-run"
if $QUICK; then
  _warn "Skipped (quick mode)"
else
  TEST_REL="doctor-${TMP_TAG}"
  DST="${REL_PATH}/${TEST_REL}"
  LOC_TMP="$(mktemp -d)"
  echo "doctor" > "${LOC_TMP}/ping.txt"

  # build exclude array without 'mapfile'
  EXS=()
  while IFS= read -r e; do
    [[ -n "$e" ]] && EXS+=("$e")
  done < <(_build_rsync_excludes)

  if rsync ${RSYNC_EXTRA_OPTS:-"-az --delete"} "${EXS[@]}" -e "${RSYNC_RSH:-ssh}" "${LOC_TMP}/" "${RSYNC_REMOTE}:${DST}/" --dry-run >/dev/null 2>&1; then
    _pass "rsync connectivity OK (${RSYNC_REMOTE})"
  else
    _fail "rsync dry-run failed (check RSYNC_REMOTE/RSYNC_RSH and auth)"; ALL_OK=false
  fi
  rm -rf "$LOC_TMP"
  remote_run "rm -rf '$DST' || true" || true
fi

# ---- 8) Optional DB connectivity ----
section "DB connectivity (optional)"
if $SKIP_DB; then
  _warn "Skipped (--skip-db)"
else
  # choose env file: shared/.env.prod or newest release's .env.prod
  ENV_PICK=""
  if [[ "$(remote_run "[ -f '$SHR_PATH/.env.prod' ] && echo yes || echo no")" == "yes" ]]; then
    ENV_PICK="$SHR_PATH/.env.prod"
  else
    LATEST_REL="$(remote_run "ls -1t '$REL_PATH' 2>/dev/null | head -n1" || true)"
    if [[ -n "$LATEST_REL" ]] && [[ "$(remote_run "[ -f '$REL_PATH/$LATEST_REL/.env.prod' ] && echo yes || echo no")" == "yes" ]]; then
      ENV_PICK="$REL_PATH/$LATEST_REL/.env.prod"
    fi
  fi

  if [[ -z "$ENV_PICK" ]]; then
    _warn "No .env.prod found on server — DB test skipped (deploy first)"
  else
    DB_TEST_RC="$(remote_run "
      set -e;
      ENVF='$ENV_PICK';
      DBURL=\$(grep -E '^DATABASE_URL=' \"\$ENVF\" | tail -n1 | cut -d= -f2- | sed -e 's/^\"//' -e 's/\"\$//');
      [ -n \"\$DBURL\" ] || { echo NO_URL; exit 0; }
      user=\$(echo \"\$DBURL\" | sed -E 's#^[a-zA-Z0-9+]+://([^:]+):.*#\1#');
      pass=\$(echo \"\$DBURL\" | sed -E 's#^[a-zA-Z0-9+]+://[^:]+:([^@]+)@.*#\1#');
      host=\$(echo \"\$DBURL\" | sed -E 's#^[a-zA-Z0-9+]+://[^@]+@([^:/?]+).*#\1#');
      port=\$(echo \"\$DBURL\" | sed -nE 's#^[a-zA-Z0-9+]+://[^@]+@[^:/?]+:([0-9]+).*#\1#p'); [ -z \"\$port\" ] && port=3306;
      db=\$(echo \"\$DBURL\" | sed -E 's#^[a-zA-Z0-9+]+://[^/]+/([^?]+).*#\1#');
      mysql -h \"\$host\" -P \"\$port\" -u \"\$user\" -p\"\$pass\" -e 'SELECT 1' \"\$db\" >/dev/null 2>&1 && echo OK || echo FAIL
    ")"
    if [[ "$DB_TEST_RC" == "OK" ]]; then
      _pass "DB connection OK (parsed from $(basename "$ENV_PICK"))"
    elif [[ "$DB_TEST_RC" == "NO_URL" ]]; then
      _warn "DATABASE_URL not found in $(basename "$ENV_PICK")"
    else
      _fail "DB connection FAILED (check host/user/pass/db)"
    fi
  fi
fi

# ---- Summary ----
section "Summary"
printf "PASS: %b%d%b  WARN: %b%d%b  FAIL: %b%d%b\n" "$GREEN" "$PASS_COUNT" "$NC" "$YELLOW" "$WARN_COUNT" "$NC" "$RED" "$FAIL_COUNT" "$NC"
if (( FAIL_COUNT > 0 )); then
  printf "%bSome checks failed. Fix them before deploying.%b\n" "$RED" "$NC"
  exit 1
fi
printf "%bAll critical checks passed.%b\n" "$GREEN" "$NC"
