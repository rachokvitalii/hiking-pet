# Hiking Pet Infrastructure

## Production topology

```text
GitHub pull request / push to master
  └─ Actions: checks and linux/amd64 app + migration image builds
       └─ push to master: publish to private ECR in eu-north-1, resolve full-SHA digests
            └─ SSM preflight → SSM Docker deployment on the existing EC2 host
                 ├─ temporary migration container
                 └─ application container on 127.0.0.1:3000
                      ↑
Internet → DNS / Elastic IP → EC2 ports 80/443 → host Nginx and TLS
```

The workflow is `.github/workflows/ci.yaml`. The root `Dockerfile` builds separate `app` and `migrations` targets. Deployment scripts are under `deploy/docker/`; the source Nginx virtual host configuration is `deploy/nginx/hiking-pet.conf`. Nginx and HTTPS terminate on the EC2 host and proxy requests to the application on `127.0.0.1:3000`.

The current deployment stops the active application container before starting its replacement on port `3000`, so the site can be briefly unavailable during a release. The deployment flow does not yet switch Nginx between blue-green application ports.

## EC2 and runtime state

Production runs on EC2 instance `i-0ade443b24ecc8876` in `eu-north-1`. The application container is bound to localhost; it is not exposed directly to the internet. Nginx serves HTTP/HTTPS and forwards application requests to the local container.

The production environment file is `/var/www/hiking-pet/shared/.env.production`. Active and previous Docker release metadata are kept in `/var/www/hiking-pet/docker-state/active.json` and `previous.json`. A host lock prevents overlapping deployment scripts. The former systemd application service is disabled and is not part of the runtime or rollback path.

Staging uses the same host but separate application state under `/var/www/hiking-pet-staging`, host port `3001`, and Neon branch `staging`. Its Nginx virtual host source is `deploy/nginx/hiking-pet-staging.conf`; it routes `staging.codecamp.stream` to `127.0.0.1:3001`. Staging and production deployment jobs use separate concurrency groups and SSM documents.

## ECR, IAM, and SSM

Private ECR repositories `hiking-pet` and `hiking-pet-migrations` are in `eu-north-1`, use immutable tags, and scan images on push. No lifecycle expiration policy is configured.

GitHub Actions uses a dedicated IAM user with ECR push and SSM permissions, without OIDC. The account ID comes from the repository or organization Actions variable `AWS_ACCOUNT_ID`; the access key and secret key are GitHub Actions secrets. The EC2 instance role can pull images and inspect ECR image metadata.

The `HikingPetDockerPreflight` and `HikingPetDockerDeploy` SSM documents retrieve scripts from the requested commit in `origin/master`. Files under `infrastructure/aws/` are configuration snapshots; they are not provisioned by Terraform or Ansible.

## Legacy AWS resources

Following Docker deployment and rollback verification, legacy S3 `releases/` objects, old SSM documents, legacy-only inline IAM policies, and host systemd/release files were removed. The S3 bucket and the former IAM user/key remain; the former user has no inline policies. Active and previous ECR images, Docker release ledgers, the production environment file, the repository clone, and Nginx/TLS remain in place.
