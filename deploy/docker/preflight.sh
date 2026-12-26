#!/usr/bin/env bash

set -euo pipefail

BASE_DIR="/var/www/hiking-pet"
SHA="${1:?Usage: preflight.sh <sha> <app-image> <migration-image>}"
APP_IMAGE="${2:?App image is required}"
MIGRATION_IMAGE="${3:?Migration image is required}"
REGISTRY="475369997244.dkr.ecr.eu-north-1.amazonaws.com"
SMOKE_NAME="hiking-pet-preflight-${SHA:0:12}"
MIN_FREE_DISK_BYTES=$((2 * 1024 * 1024 * 1024))
MIN_FREE_RAM_BYTES=$((256 * 1024 * 1024))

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

free_ram_bytes() {
  awk '/^MemAvailable:/ { print $2 * 1024 }' /proc/meminfo
}

disk_available_bytes() {
  local docker_root
  docker_root=$(docker info --format '{{.DockerRootDir}}')
  df -Pk "$docker_root" | awk 'NR == 2 { print $4 * 1024 }'
}

image_bytes() {
  local image_ref="$1"
  local repository="$2"
  local digest="${image_ref##*@}"
  aws ecr describe-images \
    --region eu-north-1 \
    --repository-name "$repository" \
    --image-ids "imageDigest=$digest" \
    --query 'imageDetails[0].imageSizeInBytes' \
    --output text
}

echo "Checking Docker host capacity"
app_size=$(image_bytes "$APP_IMAGE" hiking-pet)
migration_size=$(image_bytes "$MIGRATION_IMAGE" hiking-pet-migrations)
available_disk=$(disk_available_bytes)
required_disk=$((4 * (app_size + migration_size) + MIN_FREE_DISK_BYTES))
available_ram=$(free_ram_bytes)
total_ram=$(awk '/^MemTotal:/ { print $2 * 1024 }' /proc/meminfo)
ram_reserve=$((total_ram / 5))
if (( ram_reserve < MIN_FREE_RAM_BYTES )); then
  ram_reserve=$MIN_FREE_RAM_BYTES
fi

echo "Disk bytes available: $available_disk; required headroom: $required_disk"
echo "RAM bytes available: $available_ram; reserved host headroom: $ram_reserve"
if (( available_disk < required_disk )); then
  echo "Insufficient disk headroom for app/migration images and rollback release" >&2
  exit 1
fi
if (( available_ram < ram_reserve )); then
  echo "Insufficient RAM headroom for production services" >&2
  exit 1
fi

systemd_was_active=false
if systemctl is-active --quiet hiking-pet; then
  systemd_was_active=true
elif ! docker ps --format '{{.Names}}' | grep -q '^hiking-pet-'; then
  echo "Neither legacy systemd nor a Docker app container is serving production" >&2
  exit 1
fi

aws ecr get-login-password --region eu-north-1 |
  docker login --username AWS --password-stdin "$REGISTRY" >/dev/null
docker pull "$APP_IMAGE"
docker pull "$MIGRATION_IMAGE"

if [[ "$(docker image inspect --format '{{.Architecture}}' "$APP_IMAGE")" != "amd64" ||
      "$(docker image inspect --format '{{.Architecture}}' "$MIGRATION_IMAGE")" != "amd64" ]]; then
  echo "Published images must target linux/amd64" >&2
  exit 1
fi

cleanup() {
  docker rm --force "$SMOKE_NAME" >/dev/null 2>&1 || true
}
trap cleanup EXIT

docker run --detach \
  --name "$SMOKE_NAME" \
  --publish 127.0.0.1:3100:3000 \
  --env NODE_ENV=production \
  --env AUTH_SECRET=preflight-placeholder-not-a-production-secret \
  --env IMAGE_READ_WRITE_TOKEN=preflight-placeholder \
  --env DATABASE_URL=postgresql://preflight:preflight@127.0.0.1:1/preflight \
  "$APP_IMAGE" >/dev/null

healthy=false
for attempt in $(seq 1 30); do
  if curl --fail --silent --max-time 3 http://127.0.0.1:3100/api/health >/dev/null; then
    healthy=true
    break
  fi
  sleep 2
done

if [[ "$healthy" != "true" ]]; then
  echo "Candidate app failed the port-3100 smoke test" >&2
  exit 1
fi
if [[ "$systemd_was_active" == "true" ]] && ! systemctl is-active --quiet hiking-pet; then
  echo "Legacy systemd service stopped during non-disruptive preflight" >&2
  exit 1
fi
if (( $(free_ram_bytes) < ram_reserve )); then
  echo "Insufficient RAM headroom while candidate app is running" >&2
  exit 1
fi

candidate_memory=$(docker stats --no-stream --format '{{.MemUsage}}' "$SMOKE_NAME" | awk '
  function bytes(value, unit) {
    if (unit == "B") return value
    if (unit == "KiB") return value * 1024
    if (unit == "MiB") return value * 1024 * 1024
    if (unit == "GiB") return value * 1024 * 1024 * 1024
    return 0
  }
  {
    value = $1
    unit = value
    sub(/[A-Za-z]+$/, "", value)
    sub(/^[0-9.]+/, "", unit)
    print bytes(value, unit)
  }
')
echo "Candidate app memory bytes: $candidate_memory; remaining host RAM: $(free_ram_bytes)"

echo "Docker preflight passed; production DB migrations were not run"
