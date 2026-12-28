# Staging Deployment

## Purpose

Provides a persistent staging instance of the application on the existing host so changes can be exercised before production without sharing runtime configuration or application data with production.

## Requirements

### Requirement: Deploy a persistent staging application
The delivery system MUST support deploying an immutable application and matching migration image to a persistent staging environment on the existing EC2 host independently from production deployments.

#### Scenario: Deploy a staging release
- **WHEN** a staging deployment is requested for a commit with published application and migration images
- **THEN** the staging application is updated to that release without changing the production application

#### Scenario: Production deploys while staging is active
- **WHEN** a production release is deployed
- **THEN** the staging application, its release state, and its configuration remain available and unchanged

### Requirement: Isolate staging runtime and data
The staging environment MUST use runtime configuration, release state, and a database separate from production. Staging secrets MUST NOT be included in container images or committed to the repository.

#### Scenario: Staging application starts
- **WHEN** a staging release starts
- **THEN** it receives staging-specific runtime values and connects only to the staging database

#### Scenario: Staging migration runs
- **WHEN** a staging release requires database migrations
- **THEN** migrations run against the staging database and do not modify the production database

### Requirement: Route staging traffic separately
The staging application MUST be reachable through a staging hostname over HTTPS and MUST use a host-local application port separate from production.

#### Scenario: User opens the staging site
- **WHEN** a user visits the configured staging hostname over HTTPS
- **THEN** the host proxy routes the request to the staging application and production continues to use its existing route

#### Scenario: Staging application is unavailable
- **WHEN** the staging container is stopped or unhealthy
- **THEN** staging requests fail without redirecting to or changing production traffic

### Requirement: Protect staging deployment and recovery
Staging deployments MUST be serialized independently from production deployments, verify application health before marking a release active, and retain enough release information to restore the previous staging application after an activation failure.

#### Scenario: Staging activation fails health verification
- **WHEN** a candidate staging application fails its health check
- **THEN** the candidate is removed, the previous staging application is restored and checked when available, and the deployment reports failure

#### Scenario: Staging and production deploy concurrently
- **WHEN** staging and production deployments run at the same time
- **THEN** each deployment can mutate only its own release state and application container

### Requirement: Check shared host capacity before enabling staging
Before staging is enabled, the operator MUST verify available host memory, CPU load, disk headroom, and swap configuration against the additional staging workload. Enabling staging MUST be blocked if the host cannot safely run production and staging together.

#### Scenario: Host capacity is sufficient
- **WHEN** the recorded host checks show sufficient headroom for both applications and their images
- **THEN** staging can be enabled and the measured capacity is documented

#### Scenario: Host capacity is insufficient
- **WHEN** memory, CPU, or disk headroom is insufficient
- **THEN** staging activation is blocked until capacity is increased or the staging workload is reduced
