#!/usr/bin/env bash

set -euo pipefail

: "${AWS_ACCOUNT_ID:?AWS_ACCOUNT_ID is required}"
: "${COMMIT_SHA:?COMMIT_SHA is required}"
: "${STAGING_TAG:?STAGING_TAG is required}"

REGISTRY="$AWS_ACCOUNT_ID.dkr.ecr.eu-north-1.amazonaws.com"
APP_REPOSITORY="hiking-pet"
MIGRATION_REPOSITORY="hiking-pet-migrations"

publish_one() {
  local target="$1"
  local repository="$2"
  local target_digest="$3"
  local existing_digest
  local manifest
  local manifest_media_type
  local repository_uri="$REGISTRY/$repository"
  local describe_error
  describe_error=$(mktemp)

  if existing_digest=$(aws ecr describe-images \
    --region eu-north-1 \
    --repository-name "$repository" \
    --image-ids "imageTag=$COMMIT_SHA" \
    --query 'imageDetails[0].imageDigest' \
    --output text 2>"$describe_error"); then
    rm -f "$describe_error"
    if [[ "$existing_digest" != "$target_digest" ]]; then
      echo "Immutable $COMMIT_SHA tag in $repository has digest $existing_digest, expected $target_digest" >&2
      return 1
    fi
  else
    if ! grep -q 'ImageNotFoundException' "$describe_error"; then
      cat "$describe_error" >&2
      rm -f "$describe_error"
      return 1
    fi
    rm -f "$describe_error"

    manifest=$(aws ecr batch-get-image \
      --region eu-north-1 \
      --repository-name "$repository" \
      --image-ids "imageTag=$STAGING_TAG" \
      --query 'images[0].imageManifest' \
      --output text)
    manifest_media_type=$(aws ecr batch-get-image \
      --region eu-north-1 \
      --repository-name "$repository" \
      --image-ids "imageTag=$STAGING_TAG" \
      --query 'images[0].imageManifestMediaType' \
      --output text)

    if [[ -z "$manifest" || "$manifest" == "None" || -z "$manifest_media_type" || "$manifest_media_type" == "None" ]]; then
      echo "Staging image for $repository is missing its manifest" >&2
      return 1
    fi

    aws ecr put-image \
      --region eu-north-1 \
      --repository-name "$repository" \
      --image-tag "$COMMIT_SHA" \
      --image-manifest "$manifest" \
      --image-manifest-media-type "$manifest_media_type" >/dev/null

    existing_digest=$(aws ecr describe-images \
      --region eu-north-1 \
      --repository-name "$repository" \
      --image-ids "imageTag=$COMMIT_SHA" \
      --query 'imageDetails[0].imageDigest' \
      --output text)
    if [[ "$existing_digest" != "$target_digest" ]]; then
      echo "ECR digest verification failed for $repository:$COMMIT_SHA" >&2
      return 1
    fi
  fi

  printf -v "$target" '%s@%s' "$repository_uri" "$existing_digest"
}

docker buildx build \
  --platform linux/amd64 \
  --target app \
  --load \
  --provenance=false \
  --cache-from type=gha,scope=app \
  --cache-to type=gha,mode=max,scope=app \
  --tag "$REGISTRY/$APP_REPOSITORY:$STAGING_TAG" \
  .
docker buildx build \
  --platform linux/amd64 \
  --target migrations \
  --load \
  --provenance=false \
  --cache-from type=gha,scope=migrations \
  --cache-to type=gha,mode=max,scope=migrations \
  --tag "$REGISTRY/$MIGRATION_REPOSITORY:$STAGING_TAG" \
  .

docker push "$REGISTRY/$APP_REPOSITORY:$STAGING_TAG"
app_staging_digest=$(aws ecr describe-images \
  --region eu-north-1 \
  --repository-name "$APP_REPOSITORY" \
  --image-ids "imageTag=$STAGING_TAG" \
  --query 'imageDetails[0].imageDigest' \
  --output text)

docker push "$REGISTRY/$MIGRATION_REPOSITORY:$STAGING_TAG"
migration_staging_digest=$(aws ecr describe-images \
  --region eu-north-1 \
  --repository-name "$MIGRATION_REPOSITORY" \
  --image-ids "imageTag=$STAGING_TAG" \
  --query 'imageDetails[0].imageDigest' \
  --output text)

publish_one APP_IMAGE "$APP_REPOSITORY" "$app_staging_digest"
publish_one MIGRATION_IMAGE "$MIGRATION_REPOSITORY" "$migration_staging_digest"

{
  printf 'app_image=%s\n' "$APP_IMAGE"
  printf 'migration_image=%s\n' "$MIGRATION_IMAGE"
} >> "$GITHUB_OUTPUT"
