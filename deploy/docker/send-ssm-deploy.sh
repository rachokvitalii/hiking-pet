#!/usr/bin/env bash

set -euo pipefail

: "${INSTANCE_ID:?INSTANCE_ID is required}"
: "${APP_IMAGE:?APP_IMAGE is required}"
: "${MIGRATION_IMAGE:?MIGRATION_IMAGE is required}"
: "${DEPLOY_ENV:?DEPLOY_ENV is required: production or staging}"

case "$DEPLOY_ENV" in
  production)
    PREFLIGHT_DOCUMENT="HikingPetDockerPreflight"
    DEPLOY_DOCUMENT="HikingPetDockerDeploy"
    ;;
  staging)
    PREFLIGHT_DOCUMENT="HikingPetDockerStagingPreflight"
    DEPLOY_DOCUMENT="HikingPetDockerStagingDeploy"
    ;;
  *)
    echo "Invalid deployment environment: $DEPLOY_ENV" >&2
    exit 1
    ;;
esac

wait_for_command() {
  local command_id="$1"
  local status
  local deadline=$((SECONDS + 2400))
  echo "SSM Command ID: $command_id"
  while (( SECONDS < deadline )); do
    if status=$(aws ssm get-command-invocation \
      --command-id "$command_id" \
      --instance-id "$INSTANCE_ID" \
      --query 'Status' \
      --output text 2>&1); then
      echo "SSM status: $status"
      case "$status" in
        Success) return 0 ;;
        Pending|InProgress|Delayed|Cancelling) ;;
        *)
          echo "SSM command failed: $status" >&2
          aws ssm get-command-invocation \
            --command-id "$command_id" \
            --instance-id "$INSTANCE_ID" \
            --query 'StandardErrorContent' \
            --output text >&2 || true
          return 1
          ;;
      esac
    elif [[ "$status" != *InvocationDoesNotExist* ]]; then
      echo "$status" >&2
      return 1
    fi
    sleep 10
  done
  echo "Timed out waiting for SSM command $command_id" >&2
  return 1
}

send_command() {
  local document_name="$1"
  local command_id
  command_id=$(aws ssm send-command \
    --document-name "$document_name" \
    --instance-ids "$INSTANCE_ID" \
    --parameters "CommitSha=$GITHUB_SHA,AppImage=$APP_IMAGE,MigrationImage=$MIGRATION_IMAGE" \
    --timeout-seconds 600 \
    --query 'Command.CommandId' \
    --output text)
  wait_for_command "$command_id"
}

send_command "$PREFLIGHT_DOCUMENT"
send_command "$DEPLOY_DOCUMENT"
