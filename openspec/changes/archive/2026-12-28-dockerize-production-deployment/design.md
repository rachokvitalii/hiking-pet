## Context

The active workflow builds `.next/standalone` plus a separate migration archive, uploads both to S3, and invokes `HikingPetArtifactDeploy` on the existing EC2 instance. The host deployment script already has an exclusive lock, SHA idempotency, loopback HTTP health checks, application rollback, and release cleanup. Runtime secrets currently live in `/var/www/hiking-pet/shared/.env.production`. Nginx and TLS are host-managed. The current Next config explicitly sets `output: "standalone"`. The checked-in EC2 snapshot lists `t3.small` and a 20 GiB root volume; it does not establish current free disk or available RAM, so live checks are required before the first Docker deployment.

## Goals / Non-Goals

**Goals:**
- Make the container release reproducible, immutable, and deployable on the current host.
- Pause legacy automatic production deployment before incompatible changes reach `master`, then use one Docker CI/CD path.
- Keep the last host release and systemd service only until first Docker health verification for one manual rollback.
- Keep runtime configuration and HTTPS termination on the host.

**Non-Goals:**
- Provision or manage resources with Terraform or Ansible.
- Move Nginx, TLS, or the database into containers.
- Redesign the database migration model or introduce automatic schema rollback.

## Decisions

1. **Use only a regular Next.js production build.** Remove `output: "standalone"`; build with `next build` and run `next start` in the runtime image. Use a multi-stage Dockerfile to separate dependency installation/build tooling from the smaller production runtime. Do not retain standalone configuration, artifacts, or a second build mode.

2. **Produce app and migration images from the same SHA.** The app image contains normal production app dependencies and build output. A migration target/image contains the generated Drizzle migrations and its production migration dependencies, and invokes the existing production migration command. Pin Node.js `24.24.0`, pnpm `10.11.1`, and Buildx platform `linux/amd64`. Build both in Actions and push both to private ECR. Each repository uses immutable tags; Actions captures the registry digest and passes digest references to SSM. SHA tags aid discovery, while digests provide deployment identity. Mutable aliases such as `latest` are not deployment inputs.

   For retry-safe publication, build both images before pushing. For each full-SHA tag, inspect ECR first: if the tag exists and its digest matches the locally built image, reuse it; if absent, push it; if the existing digest differs, fail the release without overwrite. A deployment is eligible only after both app and migration digests are confirmed. This handles a partial push by allowing the next run to validate the completed image and publish the missing one.

3. **Use a dedicated least-privilege IAM User for GitHub Actions.** Store its access key as GitHub production secrets; grant only required ECR push/digest verification and SSM preflight/deploy permissions. Do not configure OIDC trust or grant GitHub `id-token` permission. Extend the existing EC2 instance role with pull-only ECR permissions. Remove any legacy S3 permissions after successful Docker deploy and Docker-to-Docker rollback verification. Record IAM policy shapes as AWS configuration snapshots, not Terraform/Ansible.

4. **Deploy by immutable digest through SSM.** Add a Docker-specific SSM document and host deployment entry point. The host pulls both digests, creates a uniquely named temporary migration container with `--rm` and the existing host env file, then starts the app container bound only to `127.0.0.1:3000`. Keep the current Nginx upstream unchanged. The new container is configured to listen on `0.0.0.0:3000` internally so Docker can route the host loopback port mapping.

   Before production DB migrations or service interruption, run the app image on host port `3100` with a sanitized smoke-test env that contains no production DB credentials. Check health while systemd continues serving port `3000`; do not run the migration image in this test. Separately validate the real host env file offline for Docker env-file syntax and required variable names without displaying values. The deployment user must be able to read the file; unrelated users must not. The Docker client reads the file and passes values into the container environment, so the non-root app/migration UID does not need host file access or a bind mount.

5. **Keep one Docker deployment lock and a small host release ledger.** Use an exclusive host-side lock and GitHub Actions production concurrency group. Store a root-owned or deploy-user-controlled release record containing SHA and app/migration digests, and keep active and previous healthy records. A retry of the active SHA+digest verifies health and exits without rerunning migrations. For a different digest at an already deployed SHA, treat it as a distinct release and log the mismatch rather than silently treating it as idempotent.

6. **Rollback application containers, not database schema.** Record the previous healthy app digest before activation. On application start/health failure, stop the candidate and restore the prior digest and port mapping, then recheck health. Migration failure prevents activation. Since successful schema migrations may not be reversible, migrations must use backward-compatible expand/contract changes where a prior app version can be restored.

7. **Pause legacy automation before incompatible changes.** First disable the current automatic production deploy job and verify a push to `master` cannot invoke `HikingPetArtifactDeploy`. Only after that pause is merged, merge the Docker-only pipeline and incompatible Next.js configuration change. The Docker workflow is the sole production deployment mechanism; do not add an S3-vs-Docker selector or keep parallel deployment paths. Initiate the first Docker deployment through the protected production environment after the new pipeline is in place.

8. **Keep a one-time manual rollback window and define service handoff.** Preserve the last working host release and current systemd service, without letting the old S3 workflow run, throughout capacity and port-3100 checks. Immediately before the first production migration and Docker activation, stop and disable systemd. If Docker activation or health verification fails, operators can manually re-enable and start systemd on the preserved release once. After Docker health passes, verify automatic rollback to the prior Docker release; only then remove the old release and systemd unit and end legacy rollback. All later automatic rollback is between active and previous healthy Docker releases.

9. **Do not automate ECR deletion until active/previous protection is guaranteed.** Do not enable an ECR lifecycle expiration rule during this change. Retain active and previous healthy app and migration digests. Host-local cleanup may remove only unreferenced images after reading the release ledger. A later ECR retention policy can be introduced only after it can reliably protect both active and previous digests; document the policy before enabling it.

10. **Remove legacy deployment assets after Docker success and rollback verification.** After the first successful Docker health verification and a verified Docker-to-Docker rollback, remove old artifact deploy scripts, `HikingPetArtifactDeploy` and unused legacy SSM documents, legacy-only IAM policies, and S3 release objects/configuration no longer used by the application. Keep Docker ECR images needed for automatic rollback. Do not remove Nginx, HTTPS configuration, or any AWS/S3 resource still used for another purpose.

## Risks / Trade-offs

- [Migration completes but candidate app fails] → Keep migrations backward-compatible with the previous app release; document that code rollback does not reverse database changes.
- [Host disk or RAM pressure from images/runtime] → Measure live free disk and RAM, compare against measured app/migration image sizes and reserved rollback image before production; block deployment if headroom is inadequate.
- [Immutable SHA tag retry or partial push] → Reuse only a digest-identical existing tag, push missing images, and block deployment until both app and migration digests are verified.
- [Container and host runtime differences] → Pin compatible Node major version, run as an unprivileged image user, bind the published port to loopback, and verify the existing Nginx path end to end.
- [Old workflow deploys while incompatible changes are entering master] → Merge and verify a pause of automatic production deployment before merging Docker-only changes.
- [One-time rollback release is removed too early] → Make cleanup a post-health-verification task and verify the preserved host release before attempting Docker activation.
- [IAM User key exposure or permission mismatch] → Store credentials only as GitHub production secrets, scope the policy to required ECR repositories/SSM resources and region, and exercise publish and pull separately before enabling production cutover.

## Migration Plan

1. Pause the current automatic production deployment and verify that master pushes cannot invoke the legacy artifact deployer.
2. Merge the Docker-only build/deploy pipeline and removal of standalone mode; configure ECR, the dedicated IAM User policy, SSM, host container runtime, and the Docker deployment script.
3. Preserve the current healthy host release and systemd service, then initiate the first Docker deployment through the protected production environment.
4. Before service handoff, verify host disk/RAM capacity (candidate image and prior-release disk footprint; measured runtime RAM budget alongside host services) and run the app image on port `3100` with a sanitized environment while systemd remains active; do not run test migrations or connect to production DB.
5. Stop and disable systemd immediately before the first production migration and activation. Verify SSM completion, active digest record, local health, Nginx/HTTPS behavior, migration behavior, retry idempotency, lock behavior, and Docker-to-Docker rollback.
6. Only after Docker deploy and Docker-to-Docker rollback verification, remove legacy deploy scripts, SSM Documents, IAM permissions, and S3 release artifacts/configuration no longer required. Keep active and previous Docker app/migration digests; do not enable automated ECR deletion until protection is guaranteed.
