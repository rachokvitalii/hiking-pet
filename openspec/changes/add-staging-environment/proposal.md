## Why

The project has a production deployment path but no stable place to exercise changes before production. A low-traffic staging environment on the existing EC2 host can provide that place while keeping its application configuration and data separate from production.

## What Changes

- Add a persistent staging deployment path alongside the existing production path, with its own release state, runtime environment file, and application port.
- Route a staging hostname through the existing host Nginx to the staging application.
- Require staging to use a separate Neon database branch forked from production and staging-specific credentials.
- Document and verify the host resource requirements, including whether 2 GB of swap is appropriate before enabling the additional service.
- Preserve the current production deployment and rollback behavior.

## Capabilities

### New Capabilities
- `staging-deployment`: Deploy and operate an isolated persistent staging environment on the existing EC2 host.

### Modified Capabilities
- None.

## Impact

- GitHub Actions workflow, Docker deployment scripts, SSM documents, and deployment documentation.
- Host Nginx configuration, staging hostname/TLS, and host-side runtime configuration.
- AWS ECR/IAM/SSM configuration if staging needs distinct images or deploy permissions.
- A Neon child branch of production, staging-specific external service configuration, and the staging hostname/trigger configuration.
- The EC2 host is currently recorded as `t3.small`; a second app process and swap may affect memory, CPU, and disk headroom. No live AWS resources are changed by this proposal.
