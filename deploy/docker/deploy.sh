#!/usr/bin/env bash

set -euo pipefail

SHA="${1:?Usage: deploy.sh <sha> <app-image> <migration-image> <environment>}"
APP_IMAGE="${2:?App image is required}"
MIGRATION_IMAGE="${3:?Migration image is required}"
ENVIRONMENT="${4:?Environment is required: production or staging}"
REGISTRY="475369997244.dkr.ecr.eu-north-1.amazonaws.com"

case "$ENVIRONMENT" in
  production)
    BASE_DIR="${HIKING_PET_DEPLOY_BASE_DIR:-/var/www/hiking-pet}"
    APP_PREFIX="hiking-pet"
    APP_PORT=3000
    ENV_FILE="$BASE_DIR/shared/.env.production"
    ;;
  staging)
    BASE_DIR="${HIKING_PET_STAGING_BASE_DIR:-/var/www/hiking-pet-staging}"
    APP_PREFIX="hiking-pet-staging"
    APP_PORT=3001
    ENV_FILE="$BASE_DIR/shared/.env.staging"
    ;;
  *)
    echo "Invalid environment: $ENVIRONMENT" >&2
    exit 1
    ;;
esac

STATE_DIR="$BASE_DIR/docker-state"
LOCK_FILE="$BASE_DIR/deploy.lock"
HEALTH_URL="http://127.0.0.1:$APP_PORT/api/health"
ACTIVE_FILE="$STATE_DIR/active.json"
PREVIOUS_FILE="$STATE_DIR/previous.json"

if [[ ! "$SHA" =~ ^[0-9a-f]{40}$ ]]; then
  echo "Invalid commit SHA" >&2
  exit 1
fi
if [[ "$APP_IMAGE" != "$REGISTRY/hiking-pet@sha256:"* ||
      ! "${APP_IMAGE##*@sha256:}" =~ ^[0-9a-f]{64}$ ]]; then
  echo "Invalid application image reference" >&2
  exit 1
fi
if [[ "$MIGRATION_IMAGE" != "$REGISTRY/hiking-pet-migrations@sha256:"* ||
      ! "${MIGRATION_IMAGE##*@sha256:}" =~ ^[0-9a-f]{64}$ ]]; then
  echo "Invalid migration image reference" >&2
  exit 1
fi
if [[ ! -r "$ENV_FILE" ]]; then
  echo "$ENVIRONMENT env file is missing or unreadable by the deployment user" >&2
  exit 1
fi

mkdir -p "$STATE_DIR"
chmod 0700 "$STATE_DIR"
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
  echo "Another deployment is already running" >&2
  exit 1
fi

read_release_value() {
  python3 - "$1" "$2" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as release_file:
    release = json.load(release_file)
print(release.get(sys.argv[2], ""))
PY
}

write_release() {
  local file="$1"
  local commit_sha="$2"
  local app_image="$3"
  local migration_image="$4"
  local container_name="$5"
  local temp_file="$file.tmp.$$"
  python3 - "$commit_sha" "$app_image" "$migration_image" "$container_name" > "$temp_file" <<'PY'
import json
import sys

print(json.dumps({
    "commitSha": sys.argv[1],
    "appImage": sys.argv[2],
    "migrationImage": sys.argv[3],
    "containerName": sys.argv[4],
}, sort_keys=True))
PY
  chmod 0600 "$temp_file"
  mv -f "$temp_file" "$file"
}

health_check() {
  local expected_container="$1"
  local code
  for attempt in $(seq 1 15); do
    if [[ "$(docker inspect --format '{{.State.Running}}' "$expected_container" 2>/dev/null || true)" == "true" ]]; then
      code=$(curl --silent --show-error --connect-timeout 2 --max-time 3 \
        --output /dev/null --write-out '%{http_code}' "$HEALTH_URL" 2>/dev/null || true)
      if [[ "$code" == "200" ]]; then
        return 0
      fi
    fi
    sleep 2
  done
  return 1
}

active_sha=""
active_app=""
active_migration=""
active_container=""
older_previous_app=""
older_previous_migration=""
older_previous_container=""
if [[ -f "$PREVIOUS_FILE" ]]; then
  older_previous_app=$(read_release_value "$PREVIOUS_FILE" appImage)
  older_previous_migration=$(read_release_value "$PREVIOUS_FILE" migrationImage)
  older_previous_container=$(read_release_value "$PREVIOUS_FILE" containerName)
fi
if [[ -f "$ACTIVE_FILE" ]]; then
  active_sha=$(read_release_value "$ACTIVE_FILE" commitSha)
  active_app=$(read_release_value "$ACTIVE_FILE" appImage)
  active_migration=$(read_release_value "$ACTIVE_FILE" migrationImage)
  active_container=$(read_release_value "$ACTIVE_FILE" containerName)
  if [[ "$active_sha" == "$SHA" && "$active_app" == "$APP_IMAGE" && "$active_migration" == "$MIGRATION_IMAGE" ]]; then
    if health_check "$active_container"; then
      echo "Requested Docker release is already active and healthy: $SHA"
      exit 0
    fi
    echo "Requested release is recorded active but unhealthy; refusing to rerun migrations" >&2
    exit 1
  fi
fi

env_file_meta=$(stat -c '%U:%G:%a' "$ENV_FILE")
env_file_owner_group="${env_file_meta%:*}"
file_mode="${env_file_meta##*:}"
if [[ "$env_file_owner_group" != "ubuntu:ubuntu" && "$env_file_owner_group" != "root:ubuntu" ]] ||
   (( (8#$file_mode & 007) != 0 )); then
  echo "$ENVIRONMENT env file must not be readable by other users" >&2
  exit 1
fi

aws ecr get-login-password --region eu-north-1 |
  docker login --username AWS --password-stdin "$REGISTRY" >/dev/null
docker pull "$APP_IMAGE"
docker pull "$MIGRATION_IMAGE"

# Docker parses the host env file and passes values to the non-root process; it is not mounted.
docker run --rm \
  --env-file "$ENV_FILE" \
  --entrypoint node \
  "$APP_IMAGE" \
  -e 'const required=["AUTH_SECRET","IMAGE_READ_WRITE_TOKEN","DATABASE_URL","PROD_DATABASE_URL"]; for (const key of required) if (!process.env[key]) { console.error(`Missing ${key}`); process.exit(1); } if (process.env.DATABASE_URL !== process.env.PROD_DATABASE_URL) { console.error("Migration and app DB URL values do not match"); process.exit(1); } console.log("Runtime env file parsed and required values reached the non-root process");'

migration_name="${APP_PREFIX}-migrate-${SHA:0:12}"
if docker ps -a --format '{{.Names}}' | grep -Fxq "$migration_name"; then
  echo "Stale migration container exists; removing it before retry"
  docker rm --force "$migration_name" >/dev/null
fi
docker run --rm \
  --name "$migration_name" \
  --env-file "$ENV_FILE" \
  "$MIGRATION_IMAGE"

candidate_name="${APP_PREFIX}-${SHA:0:12}"
if docker ps -a --format '{{.Names}}' | grep -Fxq "$candidate_name"; then
  echo "Candidate container name already exists outside active release ledger" >&2
  exit 1
fi

if [[ -n "$active_container" ]]; then
  if ! docker stop "$active_container" >/dev/null; then
    docker start "$active_container" >/dev/null 2>&1 || true
    echo "Could not stop the active Docker release safely" >&2
    exit 1
  fi
fi

if ! docker run --detach \
  --name "$candidate_name" \
  --restart unless-stopped \
  --publish "127.0.0.1:$APP_PORT:3000" \
  --env-file "$ENV_FILE" \
  "$APP_IMAGE" >/dev/null; then
  docker rm --force "$candidate_name" >/dev/null 2>&1 || true
  if [[ -n "$active_container" ]]; then
    docker start "$active_container" >/dev/null
    if ! health_check "$active_container"; then
      echo "CRITICAL: active Docker release could not be restored after candidate start failure" >&2
      exit 2
    fi
  fi
  echo "Candidate Docker container could not be created" >&2
  exit 1
fi

if health_check "$candidate_name"; then
  if [[ -n "$active_sha" ]]; then
    write_release "$PREVIOUS_FILE" "$active_sha" "$active_app" "$active_migration" "$active_container"
  fi
  write_release "$ACTIVE_FILE" "$SHA" "$APP_IMAGE" "$MIGRATION_IMAGE" "$candidate_name"
  if [[ -n "$older_previous_container" &&
        "$older_previous_container" != "$active_container" &&
        "$older_previous_container" != "$candidate_name" ]]; then
    docker rm --force "$older_previous_container" >/dev/null 2>&1 || true
  fi
  for stale_image in "$older_previous_app" "$older_previous_migration"; do
    if [[ -n "$stale_image" && "$stale_image" != "$APP_IMAGE" &&
          "$stale_image" != "$MIGRATION_IMAGE" && "$stale_image" != "$active_app" &&
          "$stale_image" != "$active_migration" ]]; then
      docker image rm "$stale_image" >/dev/null 2>&1 || true
    fi
  done
  echo "Docker deployment successful: $SHA ($APP_IMAGE)"
  exit 0
fi

echo "Candidate Docker release failed health check" >&2
docker rm --force "$candidate_name" >/dev/null 2>&1 || true
if [[ -n "$active_container" ]]; then
  docker start "$active_container" >/dev/null
  if health_check "$active_container"; then
    echo "Automatic Docker rollback succeeded: $active_sha"
  else
    echo "CRITICAL: automatic Docker rollback failed" >&2
    exit 2
  fi
else
  echo "No previous healthy Docker release is recorded for automatic rollback" >&2
fi
exit 1
