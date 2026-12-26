## Why

The current production flow publishes standalone and migration tar archives to S3 and runs a host-managed Next.js process. Replace it with immutable Docker images, pausing the old automatic production deployment before incompatible changes reach `master` and preserving the current release only for a one-time manual rollback until Docker is healthy.

## What Changes

- Add a multi-stage Docker build for a normal production Next.js build, without `output: "standalone"`.
- Build and publish app and migration images from GitHub Actions to private ECR in `eu-north-1`, tagged by full Git SHA and pinned by digest.
- Pin the production toolchain to Node.js `24.24.0`, pnpm `10.11.1`, and `linux/amd64`.
- Deploy to the existing EC2 through SSM; keep Nginx and HTTPS on the host and keep production secrets outside images.
- Run database migrations in a temporary container, with host-side locking, idempotency, health verification, automatic application rollback, and image retention.
- Pause the existing automatic S3-based production deployment before merging incompatible Docker changes into `master`, then replace it with one Docker-based CI/CD path without parallel deployment modes.
- Preserve the last working host release and its systemd service only until Docker deployment succeeds, allowing one manual rollback during the transition.
- Before first production deployment, check EC2 disk and RAM and smoke-test the application container on port `3100` while systemd remains running; do not run test migrations against production DB.
- After Docker deployment and Docker-to-Docker rollback verification, remove obsolete artifact deployment scripts, SSM Documents, IAM permissions, and S3 release artifacts; automatic rollback thereafter operates only between Docker releases.
- Update operational documentation and AWS configuration snapshots for the Docker-only deployment path.

## Capabilities

### New Capabilities
- `container-production-deployment`: Build, publish, deploy, verify, and recover production container releases on the existing EC2 host.

### Modified Capabilities

## Impact

- `.github/workflows/ci.yaml`, new Docker build/deploy configuration, and `next.config.ts`.
- Host deployment scripts and systemd service configuration; Nginx remains host-managed.
- `infrastructure/aws/` snapshots for ECR, dedicated IAM User access, and SSM.
- `docs/deployment.md`, `docs/infrastructure.md`, and `docs/recovery.md`.
- No Terraform or Ansible will be introduced by this change.
