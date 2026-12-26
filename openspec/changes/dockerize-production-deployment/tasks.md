## 1. Container build

- [x] 1.1 Remove Next standalone output and add a multi-stage Dockerfile targeting `linux/amd64` with Node.js `24.24.0` and pnpm `10.11.1`; verify the image contains normal `.next` output and starts with `next start`.
- [x] 1.2 Add an app runtime stage with pinned Node version, non-root user, production-only runtime dependencies, and loopback-compatible port 3000; verify it starts without host secrets baked into the image.
- [x] 1.3 Add a migration image target containing generated Drizzle files and migration dependencies; verify its command runs the existing production migration script and exits with the migration result.
- [x] 1.4 Add Docker ignore rules and CI checks that fail if env files or configured production secret patterns are present in either image; inspect image metadata and layers.

## 2. GitHub Actions and ECR

- [ ] 2.1 Add Actions image build/push for private ECR in `eu-north-1`, publishing app and migration images tagged with the full Git SHA; verify both image manifests exist in ECR.
- [ ] 2.2 Configure a dedicated least-privilege IAM User for GitHub Actions and verify it can only push the required ECR images and invoke the required SSM Documents; do not configure OIDC or grant `id-token` permission.
- [ ] 2.3 Make image publication retry-safe with immutable SHA tags: reuse only matching existing digests, publish missing images, and fail on tag/digest mismatch; verify a partial app/migration push can be safely completed and deployment is blocked until both digests are confirmed.
- [ ] 2.4 Capture app and migration image digests as build outputs and pass digest references to deployment; verify SSM receives digest values and not mutable tags.
- [ ] 2.5 Before merging incompatible changes into `master`, pause the current automatic S3 production deployment; verify a master push cannot invoke the legacy deploy job.
- [ ] 2.6 Keep automatic ECR image deletion disabled; verify active and previous app/migration digests remain addressable and no lifecycle policy can expire them.

## 3. Host and SSM deployment

- [ ] 3.1 Add a Docker-specific SSM document and narrow GitHub SendCommand/GetCommandInvocation permissions; verify the existing EC2 can receive the document and its instance role can pull both ECR repositories.
- [ ] 3.2 Add host deployment configuration and a Docker deployment script sharing the existing lock; verify concurrent Docker invocations cannot mutate releases concurrently.
- [ ] 3.3 Implement SHA+digest validation, active release ledger, and idempotent healthy-release retry; verify retries do not rerun migrations or replace a healthy container.
- [ ] 3.4 Validate the host production env file syntax and required variable names for Docker env-file parsing without exposing values; set permissions so the deployment user can read it and unrelated users cannot, then verify values reach the non-root container process without mounting the file.
- [ ] 3.5 Implement temporary migration container execution using the host production env file and guaranteed cleanup; verify migration failure leaves the active application untouched and returns a failure status.
- [ ] 3.6 Implement app container activation on host loopback port 3000 and health checks through the existing Nginx upstream; verify direct local HTTP and HTTPS through Nginx.
- [ ] 3.7 Implement rollback to the previous healthy app digest on failed activation/health check and bounded local cleanup; verify rollback health and preservation of active/previous images.

## 4. Transition and cleanup

- [ ] 4.1 Before first production deployment, inspect actual EC2 free disk and available RAM; compare disk with measured app/migration images and prior-release footprint, and RAM with measured app runtime budget plus host service needs; record the result and block deployment if headroom is inadequate.
- [ ] 4.2 Run the app image on host port `3100` with a sanitized smoke-test environment and no production DB credentials; verify local health while systemd remains active and verify no test migrations or production DB connection occur.
- [ ] 4.3 Preserve and verify the last working host release and systemd service for one manual rollback; verify legacy automatic deployment remains paused.
- [ ] 4.4 Immediately before first production migration and app activation, stop and disable the old systemd service; verify it is stopped and the preserved release remains available for one manual re-enable/start rollback.
- [ ] 4.5 Run the first Docker deployment through the protected production environment; verify SSM status, deployed SHA/digests, migration result, and host/Nginx health.
- [ ] 4.6 Deploy a second Docker release, then verify automatic rollback to the first healthy Docker release with a controlled app health failure that does not run test migrations; also verify lock contention, duplicate deploy idempotency, migration failure behavior, and retention of active/previous app and migration digests.
- [ ] 4.7 Only after successful Docker deployment and Docker-to-Docker rollback verification, remove the old release/service, artifact deployment scripts, legacy SSM Documents, unused IAM policies, and S3 release objects/configuration; verify remaining resources have no legacy-only permissions or artifacts.
- [ ] 4.8 Update deployment, infrastructure, and recovery docs plus AWS configuration snapshots to describe Docker-only CI/CD, host secrets, dedicated IAM User access, retention without premature ECR deletion, rollback limits, and completed legacy cleanup; verify docs match workflow and SSM configuration.
