## Context

See proposal.md for motivation and scope. Production currently deploys immutable images from GitHub Actions through SSM to `/var/www/hiking-pet`, runs the app on `127.0.0.1:3000`, and stores release state and production configuration on the EC2 host. The current SSM documents validate releases against `origin/master`; production migration and activation are handled by `deploy/docker/deploy.sh`.

## Goals / Non-Goals

**Goals:**
- Give staging independent deploy, runtime, data, and release state on the current EC2 host.
- Reuse the existing immutable Docker image and SSM delivery model.
- Keep production behavior and rollback independent from staging.

**Non-Goals:**
- Provision another EC2 instance or managed database as part of this change.
- Create per-PR preview environments.
- Copy production data into staging.

## Decisions

### Keep staging on the existing host, with a separate loopback port

Run the staging application on `127.0.0.1:3001` and route `staging.codecamp.stream` to it through host Nginx. This fits the requested single-host approach and avoids exposing the app port publicly. A second EC2 host would give stronger resource isolation but adds cost and provisioning work.

### Keep runtime files and release ledgers separate

Use a staging-specific env file and state directory, plus distinct container names, locks, and health checks. Deployment scripts must accept or define an explicit environment so staging cannot accidentally select production paths or port 3000. Keep production defaults and paths unchanged. This costs some deployment wiring but makes independent rollback and concurrent deployment behavior clear.

### Reuse immutable ECR repositories and separate deploy authorization paths

Publish staging commit images to the existing immutable ECR repositories and pass resolved image digests to a staging-specific SSM deployment path. Add a staging workflow trigger for a dedicated Git `staging` branch; do not deploy staging on pull requests. The existing Git `develop` branch is 45 commits behind `master`, so it is not a suitable release-candidate source. Keep SSM commit ancestry validation tied to `origin/staging` and production validation tied to `origin/master`. Separate SSM documents or equivalently strict environment parameters prevent a staging request from targeting production state. A second ECR repository pair would isolate repository permissions further but adds duplicated registry configuration without changing runtime isolation.

### Use a persistent Neon staging branch

Create a persistent Neon branch named `staging` from the existing `production` branch and configure the staging app with that branch's connection string. The owner confirms the production branch has no sensitive data, so staging starts with a full snapshot. The existing Neon `develop` branch is archived. A dedicated branch gives staging its own writable compute and isolated database changes while preserving a clear production-to-staging relationship. Neon branches do not continuously sync: the staging branch starts from a point-in-time parent state and can be reset deliberately when a fresh baseline is wanted.

Give staging its own connection credentials and a public Vercel Blob store in `fra1`. Keep the runtime bundle as an AWS Systems Manager Parameter Store `SecureString`; the EC2 role can read only this staging parameter, and the host writes it to the protected staging env file before deployment. The project uses credentials authentication today, so staging requires its own `AUTH_URL` but no OAuth callback configuration. The project already uses Drizzle migrations; run the migration image against staging first, then against production as part of the production release path. Refreshing staging from production discards staging-only writes, so do it deliberately and document that behavior.

### Treat swap as a measured host setting

Check current RAM, CPU, disk, and swap before enabling the second app. If 2 GB swap is absent and the disk has suitable headroom, configure it through a documented, repeatable host operation. Swap can cushion memory spikes but does not increase CPU capacity and may cause slowdowns under sustained memory pressure. Block activation if the host checks show inadequate headroom.

## Risks / Trade-offs

- [Shared host resource contention] Staging can compete with production for CPU, RAM, and disk → measure capacity before activation, set container resource limits if the host supports them safely, and stop staging if production health degrades.
- [Swap masks memory pressure] A 2 GB swap file can delay an out-of-memory failure while making the application slow → record swap use and require adequate physical memory headroom rather than treating swap as capacity.
- [Database isolation error] An incorrect staging URL could run migrations against production → validate staging config against an explicit non-production database identity before migration and never provide production credentials to the staging job.
- [Blob data overlap] Sharing the production Blob token could let staging writes affect production images → require a separate staging Blob store and token.
- [Shared-host failure domain] EC2, Nginx, or host disk failure affects both environments → staging does not improve production availability; existing production recovery remains the recovery path.
- [Host-name and service configuration] DNS, TLS, and OAuth callback URLs need staging-specific values → confirm the hostname and configure the corresponding provider settings before activation.

## Migration Plan

1. Confirm the staging hostname and Neon branch/role configuration; inspect current host RAM, CPU, disk, and swap.
2. Add staging runtime paths, image publication/deployment workflow, SSM path, and Nginx route without changing production defaults.
3. Create or refresh the Neon `staging` child branch from `production` with its full data snapshot, configure staging-specific role credentials and secrets on the host, and configure DNS, TLS, and any external authentication callback URLs.
4. Enable the planned 2 GB swap only if it is absent and host disk/capacity checks support it; record the before/after host state.
5. Deploy and health-check staging, then verify staging migrations and application actions cannot affect production.

If staging activation fails, stop/remove the staging container and disable or revert the staging Nginx route. Production deployment state and release ledger remain untouched. Database migrations are not automatically rolled back; staging database recovery is separate from production recovery.
