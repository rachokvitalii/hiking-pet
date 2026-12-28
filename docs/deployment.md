# CI/CD and Docker Deployment

## Production pipeline

Production deployment is defined in `.github/workflows/ci.yaml`. Pull requests run the project checks and build the application and migration Docker images for `linux/amd64`. A push to `master` publishes both images to the private ECR registry in `eu-north-1`, associates them with the full Git commit SHA, and passes immutable image digest references to AWS Systems Manager (SSM).

The pipeline uses Node.js `24.24.0`, pnpm `10.11.1`, and the multi-stage root `Dockerfile`. The Dockerfile has two production targets: `app` for the Next.js server and `migrations` for Drizzle database migrations. The build uses regular `next build` and `next start`; standalone output is not used.

`deploy/docker/publish-ecr-images.sh` builds both targets, pushes run-specific staging tags, then creates or verifies immutable commit-SHA tags. It checks the resulting ECR digests and exposes references in the form `repository@sha256:digest`. This makes retries safe after partial publication and ensures deployment uses the exact published image contents.

`deploy/docker/send-ssm-deploy.sh` sends two SSM commands in order:

1. `HikingPetDockerPreflight` checks host capacity and smoke-tests the candidate application without running production database migrations or replacing the active app.
2. `HikingPetDockerDeploy` runs the production deployment only after preflight succeeds.

Both SSM documents validate their parameters, fetch `origin/master`, confirm that the target commit is an ancestor of `master`, and retrieve the relevant script from that commit. The production deploy job only runs for pushes to `master` and verifies that the pushed commit is still the latest `master` revision before sending commands.

GitHub Actions uses a dedicated IAM user for AWS access. The AWS account ID is read from the GitHub Actions variable `AWS_ACCOUNT_ID`; credentials are stored as `AWS_DOCKER_ACCESS_KEY_ID` and `AWS_DOCKER_SECRET_ACCESS_KEY`. The workflow does not use OIDC.

## Runtime and rollback

The production environment file is stored on EC2 at `/var/www/hiking-pet/shared/.env.production`. It is not included in either image. Docker passes its values to the non-root application and migration processes. The deployment checks the file's readability and required values before running migrations.

The host deployment uses `flock` to prevent concurrent runs. GitHub Actions also serializes production jobs with a concurrency group. Release state is stored in `/var/www/hiking-pet/docker-state/active.json` and `previous.json`.

The deployment currently has a brief service interruption during container replacement: after migrations, it stops the active container and starts the candidate on `127.0.0.1:3000`. Nginx continues proxying to that port. If the candidate fails its health check, the script removes it and attempts to restart the previous container. This is not a zero-downtime blue-green deployment.

Database migrations are not automatically rolled back. Production migrations must remain backward-compatible with the currently serving application, including during deployment and application rollback.

## ECR retention and legacy cleanup

ECR repositories do not have lifecycle expiration policies. Do not enable automatic image expiration until active and previous app and migration digests are protected from deletion. Do not remove images referenced by release ledgers.

The Docker cutover and Docker-to-Docker rollback have been verified. Legacy S3 `releases/` objects, obsolete SSM documents, legacy-only inline IAM policies, the host systemd unit, and host release files were removed. The S3 bucket remains. Nginx and TLS remain on the EC2 host.

## Staging

Staging is a persistent application environment on the same EC2 host, routed at `https://staging.codecamp.stream` to `127.0.0.1:3001`. Its app container, environment file (`/var/www/hiking-pet-staging/shared/.env.staging`), lock, and release ledgers live under `/var/www/hiking-pet-staging`; production remains on port 3000 under `/var/www/hiking-pet`.

Pushes to the Git `staging` branch publish immutable images and deploy through the staging SSM documents. Pull requests run checks but do not deploy. The staging database uses the persistent Neon `staging` branch, created as a full snapshot of Neon `production`; Neon branches do not stay synchronized automatically. Refreshing staging from production replaces staging's current data, so preserve or discard staging-only data deliberately before a refresh. Neon `develop` is currently archived.

Staging runtime values are held in AWS SSM Parameter Store as the SecureString `/hiking-pet/staging/env`. The EC2 role is scoped to read that parameter; deployment materializes it as `/var/www/hiking-pet-staging/shared/.env.staging` with owner-only read permissions. The staging environment uses a separate Neon login role and the public Vercel Blob store `hiking-pet-staging` in `fra1`. The application currently uses credentials authentication, and `AUTH_URL` is set to `https://staging.codecamp.stream`. Do not commit runtime values or place them in Docker images. The GitHub `staging` Environment has AWS account configuration and staging-only AWS credentials. The DNS record and TLS certificate are already present on the EC2 host. Check host RAM, CPU, disk, and swap before running both apps; 2 GB swap does not replace physical memory headroom.

Host capacity snapshot from 2026-12-28: 1.9 GiB RAM total with 1.2 GiB available, 2 GiB swap already enabled with about 84 MiB used, 9.0 GiB free on `/`, and CPU load average 0.00 across 1, 5, and 15 minutes. The production container used about 121 MiB at the time of the check. This is a point-in-time snapshot; check again before activating staging.
