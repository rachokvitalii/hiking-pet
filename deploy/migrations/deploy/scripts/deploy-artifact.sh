#!/usr/bin/env bash

set -euo pipefail

export PATH="/home/ubuntu/.nvm/versions/node/v24.24.0/bin:$PATH"

BASE_DIR="/var/www/hiking-pet"
REPO_DIR="$BASE_DIR/repo"
RELEASES_DIR="$BASE_DIR/releases"
SHARED_DIR="$BASE_DIR/shared"
CURRENT_LINK="$BASE_DIR/current"

LOCK_FILE="$BASE_DIR/deploy.lock"

exec 9>"$LOCK_FILE"

if ! flock -n 9; then
    echo "Another deployment is already running"
    exit 1
fi

SERVICE_NAME="hiking-pet"
HEALTH_URL="http://127.0.0.1:3000"
KEEP_RELEASES=3
SHA="${1:?Usage: deploy.sh <commit-sha>}"

if [[ ! "$SHA" =~ ^[0-9a-f]{40}$ ]]; then
    echo "Invalid commit SHA"
    exit 1
fi

RELEASE_DIR="$RELEASES_DIR/$SHA"

S3_BUCKET="hiking-pet-artifacts-rachokvitalii"
S3_REGION="eu-north-1"
S3_PREFIX="s3://$S3_BUCKET/releases/$SHA"

BUILD_IN_PROGRESS=false

cleanup() {
    if [[ "$BUILD_IN_PROGRESS" == "true" ]]; then
        echo "Cleaning up unfinished release: $RELEASE_DIR"
        rm -rf -- "$RELEASE_DIR"
    fi
}

trap cleanup EXIT

echo "Deploying commit: $SHA"
echo "Release directory: $RELEASE_DIR"
echo "Fetching repository updates..."

git -C "$REPO_DIR" fetch origin master

if ! git -C "$REPO_DIR" cat-file -e "${SHA}^{commit}"; then
    echo "Commit $SHA not found"
    exit 1
fi

if ! git -C "$REPO_DIR" merge-base --is-ancestor "$SHA" origin/master; then
    echo "Commit $SHA does not belong to master history"
    exit 1
fi

if [[ -d "$RELEASE_DIR" ]]; then
    if [[ ! -f "$RELEASE_DIR/.release-ready" ]] ||
       [[ ! -f "$RELEASE_DIR/.standalone-release" ]] ||
       [[ ! -s "$RELEASE_DIR/.next/BUILD_ID" ]] ||
       [[ ! -f "$RELEASE_DIR/server.js" ]]; then

        echo "Existing standalone release is invalid"
        exit 1
    fi

    echo "Using existing standalone release: $SHA"
else
    echo "Creating release directory..."
    mkdir "$RELEASE_DIR"
    BUILD_IN_PROGRESS=true

    DOWNLOAD_DIR="$RELEASE_DIR/.download"
    mkdir "$DOWNLOAD_DIR"

    echo "Downloading artifacts from S3..."

    for filename in \
        hiking-pet.tar.gz \
        hiking-pet.tar.gz.sha256 \
        migrations.tar.gz \
        migrations.tar.gz.sha256
    do
        /snap/bin/aws s3 cp \
            "$S3_PREFIX/$filename" \
            "$DOWNLOAD_DIR/$filename" \
            --region "$S3_REGION"
    done

    echo "Verifying checksums..."

    (
        cd "$DOWNLOAD_DIR"

        sha256sum --strict -c hiking-pet.tar.gz.sha256
        sha256sum --strict -c migrations.tar.gz.sha256
    )

    echo "Extracting application..."

    tar -xzf "$DOWNLOAD_DIR/hiking-pet.tar.gz" \
        -C "$RELEASE_DIR"

    echo "Extracting migration package..."

    mkdir "$RELEASE_DIR/migration-package"

    tar -xzf "$DOWNLOAD_DIR/migrations.tar.gz" \
        -C "$RELEASE_DIR/migration-package"

    echo "Verifying release..."

    test -f "$RELEASE_DIR/server.js"
    test -s "$RELEASE_DIR/.next/BUILD_ID"
    test -f "$RELEASE_DIR/migration-package/drizzle/meta/_journal.json"
    test -x "$RELEASE_DIR/migration-package/node_modules/.bin/drizzle-kit"

    rm -rf -- "$DOWNLOAD_DIR"

    touch "$RELEASE_DIR/.standalone-release"
    touch "$RELEASE_DIR/.release-ready"

    BUILD_IN_PROGRESS=false

    echo "Release prepared successfully: $SHA"
fi

switch_release() {
    local target="$1"

    ln -sfn "$target" "$BASE_DIR/current.tmp"
    mv -Tf "$BASE_DIR/current.tmp" "$CURRENT_LINK"
}

health_check() {
    local expected_release="$1"
    local pid
    local actual_release
    local http_code

    for ((attempt=1; attempt<=15; attempt++)); do
        echo "Health check: attempt $attempt/15"

        pid=$(systemctl show -p MainPID --value "$SERVICE_NAME")

        actual_release=$(readlink -f "/proc/$pid/cwd" 2>/dev/null || true)

        http_code=$(curl -sS \
            --connect-timeout 2 \
            --max-time 3 \
            -o /dev/null \
            -w '%{http_code}' \
            "$HEALTH_URL" 2>/dev/null || true)

        if systemctl is-active --quiet "$SERVICE_NAME" &&
           [[ "$actual_release" == "$expected_release" ]] &&
           [[ "$http_code" == "200" ]]; then
            echo "Health check passed"
            return 0
        fi

        sleep 2
    done

    echo "Health check failed"
    return 1
}

cleanup_old_releases() {
    local dry_run="${1:-false}"
    local active_release
    local release
    local count=0

    active_release=$(readlink -f "$CURRENT_LINK") || return 1

    if [[ "$active_release" != "$RELEASE_DIR" ]]; then
        echo "Unexpected active release. Skipping cleanup."
        return 1
    fi

    while IFS= read -r release; do
        if [[ ! "$(basename "$release")" =~ ^[0-9a-f]{40}$ ]]; then
            continue
        fi

        if [[ ! -f "$release/.release-ready" ]]; then
            continue
        fi

        count=$((count + 1))

        if (( count <= KEEP_RELEASES )); then
            continue
        fi

        if [[ "$release" == "$active_release" ||
              "$release" == "$PREVIOUS_RELEASE" ]]; then
            continue
        fi

        if [[ "$dry_run" == "true" ]]; then
   	    echo "DRY RUN: Would remove $release"
	else
	    echo "Removing old release: $release"
	    rm -rf -- "$release" || return 1
	fi

    done < <(
        find "$RELEASES_DIR" \
            -mindepth 2 \
            -maxdepth 2 \
            -type f \
            -name '.release-ready' \
            -printf '%T@ %h\n' |
        sort -nr |
        cut -d ' ' -f2-
    )
}

PREVIOUS_RELEASE=$(readlink -f "$CURRENT_LINK")

echo "Previous release: $PREVIOUS_RELEASE"

if [[ "$PREVIOUS_RELEASE" == "$RELEASE_DIR" ]]; then
    echo "Release is already selected. Checking application health..."

    if health_check "$RELEASE_DIR"; then
        echo "Release is already deployed and healthy: $SHA"
        exit 0
    fi

    echo "Release is already selected but unhealthy: $SHA"
    exit 1
fi

echo "Running production database migrations..."

(
    cd "$RELEASE_DIR/migration-package"

    env -u DATABASE_URL -u PROD_DATABASE_URL \
        NODE_ENV=production \
        node --env-file="$SHARED_DIR/.env.production" -e '
        const { spawnSync } = require("node:child_process");

        const app = process.env.DATABASE_URL;
        const migration = process.env.PROD_DATABASE_URL;

        if (!app || !migration || app !== migration) {
            console.error("Production database URLs do not match");
            process.exit(1);
        }

        const result = spawnSync(
            "pnpm",
            ["db:migrate:prod"],
            { stdio: "inherit" }
        );

        process.exit(result.status ?? 1);
    '
)

echo "Database migrations completed successfully"

echo "Switching current to new release..."
switch_release "$RELEASE_DIR"

echo "Restarting application..."

if sudo systemctl restart "$SERVICE_NAME" &&
   health_check "$RELEASE_DIR"; then

    echo "Deployment successful: $SHA"

    echo "Cleaning up old releases..."

    if ! cleanup_old_releases; then
        echo "WARNING: Release cleanup failed"
    fi

    exit 0
fi

echo "Deployment failed. Starting rollback..."

switch_release "$PREVIOUS_RELEASE"

if sudo systemctl restart "$SERVICE_NAME" &&
   health_check "$PREVIOUS_RELEASE"; then

    echo "Rollback successful: $PREVIOUS_RELEASE"
    exit 1
fi

echo "CRITICAL: Rollback failed"
exit 2
