#!/usr/bin/env bash

set -euo pipefail

NODE="/home/ubuntu/.nvm/versions/node/v24.24.0/bin/node"
ENV_FILE="/var/www/hiking-pet/shared/.env.production"

if [[ -f ".standalone-release" ]]; then
    echo "Starting standalone release"

    export HOSTNAME=127.0.0.1
    export PORT=3000
    export NODE_ENV=production

    exec "$NODE" --env-file="$ENV_FILE" server.js
else
    echo "Starting traditional Next.js release"

    exec "$NODE" node_modules/next/dist/bin/next start \
        --hostname 127.0.0.1 \
        --port 3000
fi
