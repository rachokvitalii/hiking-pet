# CI/CD та Docker deployment

## Стан у репозиторії

Цей checkout визначає Docker-only production pipeline. Він прибирає попередній S3 artifact deploy job. Production workflow ще потребує ECR repositories, IAM access, SSM Documents, Docker на EC2 та `shared/.env.production`; файли в `infrastructure/aws/` є конфігураційними snapshots, а не підтвердженням застосованого AWS стану.

Перед внесенням несумісних змін у `master` спочатку опублікувати commit, який вимикає старий автоматичний production deploy, і перевірити, що push не запускає `HikingPetArtifactDeploy`. Не запускати S3 і Docker deployment паралельно.

## Build і публікація

- Docker build використовує Node.js `24.24.0`, pnpm `10.11.1`, platform `linux/amd64` і звичайний `next build` / `next start`; standalone output не використовується.
- Multi-stage Dockerfile формує `hiking-pet` app image та `hiking-pet-migrations` image з одного commit. Migration container виконує `pnpm db:migrate:prod`.
- PR будує обидва image та перевіряє application health на runner. Push у `master` публікує обидва в приватний ECR у `eu-north-1`, після чого передає digest references у SSM.
- Full Git SHA tags незмінні. Для кожного Actions run застосовується унікальний staging tag; скрипт перевіряє вже наявний SHA tag і приймає його лише за збігу digest. Якщо один image опублікований, а другий ні, release не деплоїться; повторний run перевірить перший digest і опублікує відсутній.
- Перед кожним SSM deploy workflow запускає `HikingPetDockerPreflight`, який оцінює disk/RAM, тягне обидва images і перевіряє app на `127.0.0.1:3100`. Smoke-test використовує placeholder env без production DB credentials та не запускає migration image.

## AWS credentials

GitHub Actions використовує лише окремий IAM User із мінімальними ECR push та SSM permissions. Його access key і secret key зберігаються як GitHub production secrets `AWS_DOCKER_ACCESS_KEY_ID` та `AWS_DOCKER_SECRET_ACCESS_KEY`. OIDC не налаштовується, workflow не просить `id-token` permission. Workflow друкує лише результат `sts get-caller-identity`, не credentials.

IAM snapshots у `infrastructure/aws/iam/` задають ECR push і SSM права для IAM User та ECR pull для EC2. Їх треба застосувати й перевірити в AWS до першого push/deploy. Обидва IAM User keys мають бути налаштовані в GitHub production environment.

## Підготовка першого deployment

1. Переконатися, що старий автоматичний S3 deployment вимкнений, але останній host release, systemd unit і `/var/www/hiking-pet/shared/.env.production` збережені для одноразового ручного rollback.
2. На EC2 перевірити фактичний вільний disk та `MemAvailable`. Preflight вимагає disk headroom щонайменше чотириразового розміру двох ECR images плюс 2 GiB, заміряє app container memory під час smoke-test та лишає RAM reserve щонайменше 20% total RAM або 256 MiB (що більше). Перевірити, що поточний instance це витримує; snapshot вказує `t3.small` і root volume 20 GiB, але фактичне вільне місце не підтверджує.
3. Перевірити доступність repo clone `/var/www/hiking-pet/repo` від `ubuntu`; SSM documents отримують скрипти з commit у `origin/master`.
4. Перевірити env file без показу значень: Docker env-file syntax, потрібні `AUTH_SECRET`, `IMAGE_READ_WRITE_TOKEN`, `DATABASE_URL`, `PROD_DATABASE_URL`, рівність двох DB URLs; deployment user може читати файл, інші users не мають доступу. Workflow/preflight не передає цей production файл у smoke-test.
5. Виконати production deployment з GitHub Actions через protected `production` environment. Preflight має успішно пройти на `3100` при активному systemd.

## Handoff, migration та health

На першому Docker deploy host script бере `/var/www/hiking-pet/deploy.lock`, повторно перевіряє env file, а потім безпосередньо перед migration зупиняє й вимикає `hiking-pet` systemd service. Він запускає відповідний migration image окремим `docker run --rm`, потім app image із loopback mapping `127.0.0.1:3000:3000`. Nginx і HTTPS на host не змінюються.

Після успішного першого Docker release systemd залишається вимкненим до окремого legacy cleanup. Подальший app deployment спочатку виконує migration container, зупиняє попередній app container, активує новий і перевіряє `http://127.0.0.1:3000/api/health`. Якщо candidate не healthy, скрипт запускає попередній healthy Docker container. Міграції БД не відкотяться автоматично; використовувати backward-compatible expand/contract зміни.

Повтор активних SHA + app/migration digests лише перевіряє health; migrations повторно не запускаються. Інші deployments серіалізуються GitHub concurrency та host `flock`.

## Rollback і retention

Якщо перший Docker deploy не пройшов health, одна ручна legacy rollback дія: на EC2 `sudo systemctl enable --now hiking-pet`, після чого перевірити `systemctl status hiking-pet` і Nginx. Не видаляти старий release/service до успішного Docker deploy і Docker-to-Docker rollback verification.

ECR repositories не мають lifecycle expiration policy. Не вмикати автоматичне видалення images, доки active і previous app та migration digests не захищені від expiry. На host не видаляти image/container, на який посилається active/previous ledger. Після Docker deploy та перевіреного Docker-to-Docker rollback видалити legacy S3 objects/configuration, artifact scripts, старі SSM Documents та legacy-only IAM policies; не чіпати ресурси з іншими споживачами.
