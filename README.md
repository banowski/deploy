# Spruce - Build & Deploy Kit (Symfony/Sylius)

Spruce is a tiny, script-first pipeline that builds your app locally, syncs it to a remote server via rsync, runs DB migrations, and rolls back automatically on failure. It’s fast, readable, and easy to tweak.

## Folder layout

- deploy/default.conf - sane defaults (versioned)
- deploy/deploy.conf - your overrides (private per project)
- deploy/scripts/
   - build.sh
   - deploy.sh
   - migrate.sh
   - backup.sh
   - restore.sh
   - helpers.sh

## Requirements

Local (build machine)
- PHP + Composer, Node + Yarn
- ssh, rsync

Remote (server)
- SSH access (configured via SSH_CMD)
- PHP CLI (REMOTE_PHP_BIN)
- mysqldump / mysql if DB backup/restore is enabled

## Configure (deploy/deploy.conf)

- SSH & paths: SSH_CMD, REMOTE_BASE_PATH, REMOTE_DEPLOY_FOLDER
- Build: BUILD_TMP, COMPOSER_FLAGS, YARN_FLAGS, ASSETS_BUILD_CMD
- Env: ENV_FILE_SOURCE (usually .env.prod), COPY_ENV=true
- Rsync: RSYNC_EXCLUDES (never ship .env / local overrides), RSYNC_EXTRA_OPTS
- Remote bins: REMOTE_PHP_BIN, REMOTE_MYSQLDUMP_BIN, REMOTE_MYSQL_BIN
- Flow toggles: MIGRATIONS_ENABLED=true, DB_BACKUP_ENABLED=true
- Post-activate (quiet console):
   - {{REMOTE_PHP_BIN}} bin/console cache:clear --env=prod --no-warmup -q --no-ansi --no-interaction
   - {{REMOTE_PHP_BIN}} bin/console cache:warmup --env=prod -q --no-ansi --no-interaction

Note: .env.prod must include a valid DATABASE_URL (e.g. …?serverVersion=8.0.32&charset=utf8mb4).

## Quick start

1) Make scripts executable
   chmod +x deploy/scripts/*.sh

2) Build locally
   bash deploy/scripts/build.sh

3) Deploy
   bash deploy/scripts/deploy.sh

On success you’ll see “Deploy finished”. On failure Spruce auto-restores the last backup.

## What each script does

build.sh
- Rsyncs sources to BUILD_TMP (excludes vendor/node_modules, etc.)
- composer install with --no-scripts (avoid cache:clear during build)
- Ensures Composer plugins run (asserts vendor/autoload_runtime.php via dump-autoload)
- yarn install + ASSETS_BUILD_CMD
- Optionally copies .env.prod into the build dir (COPY_ENV=true)

deploy.sh
- Creates a remote backup (project + DB) if target exists; skips on first deploy
- Rsyncs BUILD_TMP/ to REMOTE_BASE_PATH/REMOTE_DEPLOY_FOLDER/
- Runs migrate.sh if MIGRATIONS_ENABLED=true
- Executes REMOTE_POST_ACTIVATE_COMMANDS
- On any error: triggers restore.sh with the fresh backup

migrate.sh
- Sanity-checks PHP/console on the server
- Runs doctrine:migrations:migrate -n --allow-no-migration --env=prod (quiet)

backup.sh
- Archives project files on the server
- Reads DB creds from remote .env.prod; on first deploy falls back to local .env.prod
- Dumps DB to backups/<timestamp>/db.sql.gz
- Prints only the backup path on the last stdout line (logs go to stderr)

restore.sh
- Restores project from a given backup
- Restores DB via “gzip -dc … | mysql --binary-mode=1”
- Validates input path

## Common commands (cheat sheet)

- Build: bash deploy/scripts/build.sh
- Deploy: bash deploy/scripts/deploy.sh
- Dry-run deploy: DRY_RUN=true bash deploy/scripts/deploy.sh
- Only migrations (remote): bash deploy/scripts/migrate.sh
- Manual backup (remote; prints path): bash deploy/scripts/backup.sh
- Manual restore (remote): bash deploy/scripts/restore.sh /remote/backup/2025MMDDhhmmss

## Behavior notes & guardrails

- First deploy: backup is skipped; DB creds may be read from the local .env.prod as a fallback.
- Auto-rollback: any deploy error restores files and DB from the backup created at the start of the deploy.
- Logs: helper logs print to stderr; the backup path is the last stdout line (safe for command substitution).
- Composer: scripts are disabled during build; plugins stay enabled (required for symfony/runtime). Build fails fast if vendor/autoload_runtime.php is missing.
- Environment: never ship .env; keep .env.prod on the server and always run console with --env=prod.
- Rsync excludes: unified across build & deploy; extend via RSYNC_EXCLUDES.
- Post-activate commands: placeholders like {{REMOTE_PHP_BIN}}, {{REMOTE_BASE_PATH}}, {{REMOTE_DEPLOY_FOLDER}} are interpolated.

## Fresh Sylius bootstrap (interactive on server)

If the DB is empty and you want to choose currency, locale, shop name, admin:

1) Enforce prod
   export APP_ENV=prod APP_DEBUG=0

2) Reset DB (optional but clean)
   php bin/console doctrine:schema:drop --full-database --force || true
   php bin/console doctrine:database:create --if-not-exists

3) Prepare metadata & migrate
   php bin/console doctrine:migrations:sync-metadata-storage
   php bin/console doctrine:migrations:version --delete --all -n
   php bin/console doctrine:migrations:migrate -n

4) Run interactive setup wizard
   php bin/console sylius:install:setup

5) Warm caches
   php bin/console cache:clear --no-warmup -q
   php bin/console cache:warmup -q
