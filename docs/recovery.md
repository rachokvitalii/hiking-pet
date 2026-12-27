# Hiking Pet Recovery Guide

## Docker deployment

Before changing the active release, GitHub Actions runs `HikingPetDockerPreflight`. It checks host disk and RAM capacity, pulls both immutable image digests, and runs the candidate application on `127.0.0.1:3100` with placeholder environment values. Preflight does not run database migrations or stop the production application.

After preflight succeeds, the SSM deploy command checks `/var/www/hiking-pet/shared/.env.production` and its permissions. A temporary migration container applies database migrations. The candidate app then starts on `127.0.0.1:3000` and is checked through `/api/health`. Nginx and TLS on the host are not changed by deployment.

The current container replacement causes a brief service interruption because the active container must release port `3000` before the candidate can bind it. This deployment is not blue-green and does not switch Nginx between two application ports.

## Automatic rollback

The active and previous release ledgers are `/var/www/hiking-pet/docker-state/active.json` and `/var/www/hiking-pet/docker-state/previous.json`. If the candidate fails its health check, the deployment removes the candidate and restarts the previous healthy Docker container. Inspect `docker ps`, `docker logs <container>`, and `curl --fail http://127.0.0.1:3000/api/health` when investigating a failure.

If automatic rollback also fails, do not delete images, containers, or ledgers. Read `active.json` and `previous.json`, inspect Docker logs and SSM stderr, then manually start the container referenced by `previous.json` and repeat the health check. Systemd is no longer a runtime rollback path.

A successful migration can leave the database on the new schema even if application activation fails. Database schema rollback is not performed. Use backward-compatible expand/contract migrations for production changes.

## Retention and legacy cleanup

Keep the active and previous app and migration digests in ECR, along with the corresponding images on the host. ECR lifecycle expiration is not configured; do not enable automatic deletion until active and previous digests are protected.

Docker-to-Docker automatic rollback has been verified. Legacy S3 release objects, legacy SSM documents, legacy-only inline IAM policies, and host systemd/release files were removed. The S3 bucket remains, and Nginx/TLS configuration is retained.
