#!/usr/bin/env bash
# Pull-based CI/CD for the standalone Compose server. No GitHub Actions, no
# paid service: the server itself polls GitHub and runs the checks.
#
# Run every minute by tool-tracker-deploy.timer. When `main` on GitHub has a new
# commit, this runs the backend tests and the frontend tests + typecheck in
# throwaway node containers (CI). If they pass it backs up the database, checks
# the commit out, rebuilds with `docker compose up -d --build` and waits for the
# health check. If the new version is not healthy it goes back to the previous
# commit. A commit that fails is not retried until a newer one is pushed.
# Nothing on the internet can push to this server; it only reads the repository.
#
# Config (optional) in /etc/tool-tracker-deploy.env:
#   APP_DIR, BRANCH, HEALTH_URL, KEEP_BACKUPS, NODE_IMAGE
set -Eeuo pipefail

[ -f /etc/tool-tracker-deploy.env ] && . /etc/tool-tracker-deploy.env
APP_DIR="${APP_DIR:-/opt/tool-tracker/app}"
BRANCH="${BRANCH:-main}"
HEALTH_URL="${HEALTH_URL:-http://127.0.0.1:8081/api/health}"
KEEP_BACKUPS="${KEEP_BACKUPS:-14}"
NODE_IMAGE="${NODE_IMAGE:-node:22-bookworm-slim}"
STATE_DIR=/var/lib/tool-tracker-deploy
BACKUP_DIR="${BACKUP_DIR:-/opt/tool-tracker/backups}"

mkdir -p "$STATE_DIR" "$BACKUP_DIR"
exec 9>"$STATE_DIR/lock"
flock -n 9 || exit 0

log() { echo "[$(date -Is)] $*"; }
cd "$APP_DIR"

remote_sha="$(git ls-remote origin "refs/heads/$BRANCH" | cut -f1)"
[ -n "$remote_sha" ] || { log "could not read origin/$BRANCH"; exit 1; }
deployed_sha="$(cat "$STATE_DIR/deployed" 2>/dev/null || git rev-parse HEAD)"
[ "$remote_sha" = "$deployed_sha" ] && exit 0
[ "$remote_sha" = "$(cat "$STATE_DIR/rejected" 2>/dev/null || true)" ] && exit 0

# --- CI on this server: test the new commit in a separate folder ---
git fetch --quiet origin "$BRANCH"
ci_dir="$STATE_DIR/ci"
rm -rf "$ci_dir" && mkdir -p "$ci_dir"
git archive "$remote_sha" backend frontend | tar -x -C "$ci_dir"
log "CI for ${remote_sha:0:7}: running tests"
# Same npm registry as the image builds (NPM_REGISTRY in the app's .env), for networks that block npmjs.org.
npm_registry="$(sed -n 's/^NPM_REGISTRY=//p' .env 2>/dev/null | tail -1)"
ci() {  # ci <folder> <commands>: runs in a throwaway container, npm cache kept between runs
  docker run --rm -v "$ci_dir/$1:/src" -v tool-tracker-npm-cache:/root/.npm -w /src \
    -e npm_config_registry="${npm_registry:-https://registry.npmjs.org}" \
    -e NEXT_TELEMETRY_DISABLED=1 -e NEXT_PUBLIC_API_URL=/api "$NODE_IMAGE" bash -c "$2"
}
if ! { ci backend 'npm ci --no-audit --no-fund && npm test' &&
       ci frontend 'npm ci --no-audit --no-fund && npm test && npx tsc --noEmit'; } \
     > "$STATE_DIR/ci-${remote_sha:0:7}.log" 2>&1; then
  log "CI FAILED for ${remote_sha:0:7}; not deploying it (log: $STATE_DIR/ci-${remote_sha:0:7}.log)"
  echo "$remote_sha" > "$STATE_DIR/rejected"
  rm -rf "$ci_dir"
  exit 1
fi
rm -rf "$ci_dir"
ls -1t "$STATE_DIR"/ci-*.log 2>/dev/null | tail -n +21 | xargs -r rm -f
log "CI passed for ${remote_sha:0:7}; deploying (was ${deployed_sha:0:7})"

# --- Backup the database before changing anything ---
if docker compose ps --status running --services 2>/dev/null | grep -qx mongo; then
  backup="$BACKUP_DIR/tooltracker-$(date +%F-%H%M%S)-${deployed_sha:0:7}.archive.gz"
  docker compose exec -T mongo bash -c \
    'mongodump --quiet --username root --password "$MONGO_INITDB_ROOT_PASSWORD" --authenticationDatabase admin --archive --gzip' \
    > "$backup.part" && mv "$backup.part" "$backup" && log "backup $backup"
  ls -1t "$BACKUP_DIR"/tooltracker-*.archive.gz 2>/dev/null | tail -n +"$((KEEP_BACKUPS + 1))" | xargs -r rm -f
fi

wait_healthy() {
  for _ in $(seq 1 60); do
    if curl -fsS "$HEALTH_URL" 2>/dev/null | grep -q '"database":"connected"'; then return 0; fi
    sleep 5
  done
  return 1
}

release() {
  git fetch --quiet origin "$BRANCH"
  git checkout --quiet --force --detach "$1"
  docker compose up -d --build --remove-orphans
}

if release "$remote_sha" && wait_healthy; then
  echo "$remote_sha" > "$STATE_DIR/deployed"
  docker image prune -f >/dev/null 2>&1 || true
  log "deployed ${remote_sha:0:7}"
else
  log "${remote_sha:0:7} is not healthy; rolling back to ${deployed_sha:0:7}"
  echo "$remote_sha" > "$STATE_DIR/rejected"
  release "$deployed_sha" && wait_healthy && log "rolled back to ${deployed_sha:0:7}" || log "ROLLBACK FAILED, check: docker compose ps"
  exit 1
fi
