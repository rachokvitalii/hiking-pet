## 1. Prepare the Neon staging branch

- [x] 1.1 Create a persistent Neon `staging` branch from `production` with a full data snapshot and verify its parent and ready state in Neon.
- [x] 1.2 Create or configure staging-only database credentials and verify a staging connection can read and write without using production credentials, including temporary DDL.
- [x] 1.3 Store staging-specific application secrets and the separate Vercel Blob token as an AWS SSM SecureString; set `AUTH_URL` to `https://staging.codecamp.stream` and verify the host env file is protected and absent from images/repository. The app currently uses credentials auth and has no OAuth callbacks.

## 2. Add isolated host deployment support

- [x] 2.1 Update Docker deployment scripts to require an explicit staging or production target and maintain separate ports, env files, locks, container names, and release ledgers; verify existing production deployment tests still pass.
- [x] 2.2 Add staging preflight and SSM deployment configuration that validates commits against the `staging` source branch and deploys only to staging paths; verify invalid digests and non-ancestor commits are rejected.
- [x] 2.3 Add the host Nginx HTTPS route for `staging.codecamp.stream` to `127.0.0.1:3001`; verify the staging health endpoint responds through HTTPS and production remains on port 3000.

## 3. Add staging delivery workflow

- [x] 3.1 Extend `.github/workflows/ci.yaml` to publish immutable app and migration images and deploy staging on pushes to the `staging` Git branch using staging-scoped credentials; verify pull requests do not deploy and `master` still uses only the production environment.
- [x] 3.2 Add independent staging workflow and host concurrency groups and verify simultaneous staging and production deployment requests cannot mutate each other's release state.

## 4. Check host capacity and activate staging

- [x] 4.1 Record EC2 memory, CPU load, disk headroom, and swap with read-only host commands; verify the capacity decision is documented before staging activation.
- [x] 4.2 If capacity supports it and 2 GB swap is not already configured, add it using a repeatable documented host operation; verify `swapon --show`, `free -h`, and disk headroom afterward. The host already has 2 GB swap, so no swap change was needed.
- [x] 4.3 Deploy the staging app and matching migration image to Neon `staging`; verify staging health, staging-only migration effects, and that production health and schema remain unchanged.
- [x] 4.4 Exercise a failed staging health check in the deployment test harness and verify the prior staging release is restored while the production container, env file, and release ledger remain unchanged.

## 5. Verify the change

- [x] 5.1 Run `pnpm check` and `pnpm test` and verify both complete successfully.
- [x] 5.2 Review deployment docs and host runbook for staging setup, branch refresh behavior, capacity limits, and rollback; verify they identify `staging.codecamp.stream` and Neon branch setup.
