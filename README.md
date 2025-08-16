# Sylius Deploy — local build → SSH/rsync → atomic releases

Build everything locally (Composer + Yarn), upload via SSH/rsync to a shared host, activate a new release with optional DB backup and Doctrine migrations. Designed for shared hosting (no Composer/Yarn on server). Webroot should point to `current/public`.

## Requirements
- **Local:** PHP, Composer, Node/Yarn, rsync, git.
- **Server:** SSH, PHP 8.3 CLI, MySQL access (optional `mysqldump`), ability to create directories. Symlinks preferred (fallback to rename-swap).

## Quick start
1. Clone this `deploy/` repo into your project root.
2. Copy `default.conf.example` → `deploy.conf` and adjust paths/domains.
3. Prepare a **local** `.env.prod` (do not commit). Point `ENV_FILE_SOURCE` to it.
4. Build:
    ```bash
    TAG=v1.0 ./scripts/build-package.sh
    ```
5. Upload & activate:
    ```
    ./scripts/upload-and-release.sh ./.deploy_build/sylius-deploy-v1.0.tar.gz v1.0
    ```
6. Roll back (if needed):
    ```
    ./scripts/rollback.sh
    ```
7. What the deploy does
- Creates releases/<release> on the server and shared/ for persistent data.
- Links SHARED_DIRS and SHARED_FILES into each release.
- Optionally backs up DB (DB_BACKUP_ENABLED=true) using mysqldump.
- Optionally runs Doctrine migrations (MIGRATIONS_ENABLED=true).
- Clears and warms Symfony cache.
- Switches current → new release (symlink) or rename-swap if symlinks are blocked.
- Prunes old releases (KEEP_RELEASES).

## Configuration
See `deploy.conf.example`.

## One‑liner
```bash
  TAG=v1.0 ./scripts/build-package.sh && \
  ./scripts/upload-and-release.sh "$(ls -t ./.deploy_build/*.tar.gz | head -n1)" v1.0
```

## Config keys (short)
- `SSH_CMD` — SSH command used to connect (e.g. `bano ssh banodev` or `ssh user@host`).
- `REMOTE_BASE_PATH` — base path on the server for releases/shared/current.
- `RELEASES_DIR`, `SHARED_DIR`, `CURRENT_SYMLINK`, `WEBROOT_RELATIVE` — directory names.
- `KEEP_RELEASES` — how many releases to keep.
- `USE_SYMLINK` — `true` uses `ln -sfn`; `false` uses rename-swap.
- `SHARED_DIRS`, `SHARED_FILES` — persistent paths linked into each release.
- `BUILD_TMP`, `PACKAGE_NAME_PREFIX` — local build folder and package prefix.
- `ASSETS_BUILD_CMD`, `COMPOSER_FLAGS`, `YARN_FLAGS` — local build commands/flags.
- `RSYNC_EXCLUDES`, `RSYNC_EXTRA_OPTS` — rsync behavior.
- `REMOTE_PHP_BIN`, `REMOTE_MYSQLDUMP_BIN` — binaries on server.
- `MIGRATIONS_ENABLED`, `DB_BACKUP_ENABLED` — toggle migrations/DB backup.
- `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER` — DB connection for backup (password is taken from `.env.prod` on server or prompted).
- `ENV_FILE_SOURCE`, `COPY_ENV_TO_SHARED` — local env file path and whether to copy it into `shared/` if missing.
- `REMOTE_POST_ACTIVATE_COMMANDS` — commands run in new release after activation.
- `DRY_RUN` — if supported by scripts, avoids destructive actions.

