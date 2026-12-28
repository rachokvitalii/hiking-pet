# Container Production Deployment Specification

## Purpose

Defines how production releases are built and deployed as immutable containers to the existing EC2 host, with a one-time legacy rollback during cutover and Docker-only recovery after cutover.

## Requirements

### Requirement: Build production container images
The release pipeline MUST build production images in GitHub Actions using a multi-stage Dockerfile and a normal Next.js production build without standalone output. The build MUST use Node.js `24.24.0`, pnpm `10.11.1`, and target `linux/amd64`. It MUST produce an application image and a migration image from the same source revision.

#### Scenario: Build an application and migration release
- **WHEN** a release build runs for a Git commit
- **THEN** Actions builds both production images from that revision and does not require production secrets during image construction

#### Scenario: Next.js uses normal production output
- **WHEN** the production image is built
- **THEN** it runs the regular Next.js production server and does not depend on `.next/standalone`

### Requirement: Publish immutable versioned images
The release pipeline MUST publish images to a private AWS ECR repository in `eu-north-1`, tag each image with the full Git SHA, and record the pushed digest used for deployment. Deployment MUST resolve and use the recorded digest rather than a mutable tag.

#### Scenario: Publish release images
- **WHEN** a release build is eligible for deployment
- **THEN** both images are pushed to private ECR with the full source SHA tag and their immutable digests are made available to the deploy job

#### Scenario: Deploy exact image content
- **WHEN** a deployment starts
- **THEN** the SSM deployment receives the image digest(s) associated with the requested Git SHA and pulls those exact image contents

#### Scenario: Retry publication with immutable SHA tags
- **WHEN** Actions retries publication and one or both full-SHA tags already exist
- **THEN** it verifies the existing digest against the locally built image, accepts an exact match, publishes only a missing image, and fails without overwriting or deploying if a tag points to different content

#### Scenario: App and migration publication is partial
- **WHEN** one image push succeeds and the other fails
- **THEN** the release is not deployable until both SHA tags and digests are verified, and a retry safely completes or validates the missing publication

### Requirement: Keep production secrets outside images
The system MUST NOT place production environment values or secrets in build arguments, image layers, image labels, or pushed image contents. Runtime and migration containers MUST receive production configuration from a protected host-side source.

#### Scenario: Build and inspect release images
- **WHEN** production images are created and published
- **THEN** they contain no production secrets and use only non-secret build-time placeholders where required

#### Scenario: Start runtime and migration containers
- **WHEN** the application or migration container needs production configuration
- **THEN** it receives the existing protected host runtime configuration at execution time without copying it into the image

#### Scenario: Validate host env-file compatibility
- **WHEN** the production env file is prepared for container startup
- **THEN** its syntax and required variable names are checked against Docker env-file parsing, the deployment user can read it, unrelated users cannot, and values are passed to the non-root process without mounting the file into the image

### Requirement: Deploy containers through SSM to the existing EC2 host
Production deployment MUST target the existing EC2 instance through AWS Systems Manager. Nginx and HTTPS termination MUST remain on the host, with the application available to the existing host proxy on loopback port 3000.

#### Scenario: Deploy a container release
- **WHEN** the Docker deployment path is invoked for an eligible release
- **THEN** SSM instructs the existing EC2 host to pull and run the release identified by its digest while the host proxy remains configured to reach `127.0.0.1:3000`

#### Scenario: AWS authorization for image access
- **WHEN** GitHub publishes images or EC2 pulls images
- **THEN** the relevant identity has only the ECR and SSM permissions required for its role and region

#### Scenario: Configure GitHub AWS credentials
- **WHEN** configuring GitHub access to AWS for image publishing and deployment
- **THEN** a dedicated IAM User with minimum ECR push and SSM deployment permissions is used, with no unrelated permissions or OIDC trust

### Requirement: Gate first production deployment on host capacity and a non-disruptive smoke test
Before the first production Docker deployment, the operator MUST check actual free disk and available RAM on the EC2 host against the measured candidate image sizes and the resources needed to keep the prior release available. The operator MUST run the application image on host port `3100`, verify its local HTTP health while the existing systemd service remains running, and MUST NOT run migrations or connect the smoke test to the production database.

#### Scenario: Host capacity is sufficient
- **WHEN** disk and RAM checks show enough headroom for candidate images, the prior release, and normal host services
- **THEN** the capacity result is recorded and the port-3100 application smoke test can proceed

#### Scenario: Host capacity is insufficient
- **WHEN** measured free disk or RAM cannot accommodate the candidate and prior release safely
- **THEN** first production deployment is blocked until capacity is resolved

#### Scenario: Smoke-test candidate before cutover
- **WHEN** the Docker application image is tested before the first production deployment
- **THEN** it serves the local health check on `127.0.0.1:3100`, systemd remains active, and no migration command or production DB access occurs

### Requirement: Run migrations as a temporary container
The deployment MUST run database migrations in a separate temporary container from the matching migration image before switching application traffic. It MUST remove the temporary container after completion and MUST NOT report a successful deployment if migrations fail.

#### Scenario: Migration succeeds
- **WHEN** the temporary migration container exits successfully
- **THEN** deployment proceeds to start the application release and removes the migration container

#### Scenario: Migration fails
- **WHEN** the migration container exits unsuccessfully
- **THEN** deployment stops before switching application traffic, removes the temporary container, and reports failure

### Requirement: Serialize and make deployments idempotent
The system MUST serialize production deployments with a GitHub Actions concurrency group and an exclusive host-side lock. Repeating deployment of the currently active SHA and digest MUST verify health and exit successfully without rerunning migrations or restarting a healthy release.

#### Scenario: Concurrent deploy attempts
- **WHEN** a deployment is running and another deployment reaches the host
- **THEN** the second deployment cannot mutate the active release concurrently

#### Scenario: Retry an already healthy release
- **WHEN** the requested SHA and digest are already active and healthy
- **THEN** the deployment succeeds without rerunning migration or changing the running container

### Requirement: Verify health and roll back application failures
After starting a new application container, the system MUST verify that the expected release is running and that the host-local HTTP health check succeeds. If activation or health verification fails, the system MUST restore the previous application image and verify its health; deployment MUST still report failure after a successful rollback.

#### Scenario: New image passes health verification
- **WHEN** the new container is running and the configured local health endpoint returns success
- **THEN** the release is marked active and eligible for retention cleanup

#### Scenario: New image fails health verification
- **WHEN** the container fails to start or does not pass health verification
- **THEN** the previous application digest is restored and checked, and the deployment reports failure

### Requirement: Pause and replace the legacy deployment
The existing automatic S3-based production deployment MUST be paused before incompatible Docker changes are merged into `master`. The production pipeline MUST then be replaced with one Docker-based CI/CD path and MUST NOT include parallel legacy and Docker deployment modes or a deployment-mode switch.

#### Scenario: Prepare the incompatible change
- **WHEN** the legacy deployment is still active
- **THEN** automatic production deployment is paused before incompatible Docker changes are merged into `master`

#### Scenario: Docker CI/CD replaces legacy deployment
- **WHEN** the Docker change reaches `master`
- **THEN** production build and deployment use the Docker path only, with no S3 artifact deployment or mode-switching mechanism

### Requirement: Preserve one-time legacy rollback until Docker succeeds
The last working host-managed release and its systemd service MUST remain available until the first Docker deployment passes health verification. Immediately before first production migration and activation, after the port-3100 smoke test passes, the old systemd service MUST be stopped and disabled. If the first Docker deployment does not pass health verification, the documented one-time manual rollback MUST re-enable and start systemd on the preserved release. After Docker succeeds and Docker-to-Docker rollback has been verified, the legacy release and service MUST be removed and MUST NOT be used for subsequent automatic rollback.

#### Scenario: Docker transition has not succeeded
- **WHEN** the Docker deployment has not passed health verification
- **THEN** the last working host release and systemd service remain intact and documented for one manual rollback

#### Scenario: First Docker deployment succeeds
- **WHEN** the Docker release passes health verification and rollback to the previous Docker release has been verified
- **THEN** the legacy host release and systemd service can be removed and legacy manual rollback is no longer the recovery mechanism

### Requirement: Retain deployable releases
The deployment system MUST retain active and previous healthy Docker application and migration digests. Automated ECR image deletion MUST remain disabled until the system can guarantee that active and previous digests are protected from deletion. Host-local cleanup MUST NOT remove images referenced by active or rollback releases. After Docker health and Docker-to-Docker rollback verification, obsolete S3 release artifacts and permissions used only by the legacy deployment MUST be removed.

#### Scenario: Retention cleanup runs
- **WHEN** cleanup follows a successful deployment
- **THEN** active and previous healthy Docker app and migration digests remain pullable and no ECR lifecycle action can delete them

#### Scenario: Deployment fails
- **WHEN** a release fails before becoming healthy
- **THEN** cleanup does not remove the previous healthy image or the image needed to diagnose or retry the failed release

#### Scenario: Remove legacy artifacts after cutover
- **WHEN** Docker deployment and Docker-to-Docker rollback verification have both succeeded
- **THEN** obsolete S3 release objects and legacy-only S3/IAM deployment permissions are removed while active and rollback Docker images remain available
