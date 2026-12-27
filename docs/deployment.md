# CI/CD та Docker deployment

## Production pipeline

Production CI/CD використовує лише Docker. Pull request до `master` виконує перевірки, будує app і migration images для `linux/amd64` та перевіряє app health на runner. Push у `master` публікує обидва образи у приватний ECR в `eu-north-1`, фіксує їх за повним Git SHA та передає digest references до SSM.

- Збірка: Node.js `24.24.0`, pnpm `10.11.1`, multi-stage Dockerfile, звичайні `next build` / `next start`, без standalone.
- Публікація перевіряє immutable SHA tags за digest і підтримує повторний запуск після часткової публікації.
- Перед deploy `HikingPetDockerPreflight` перевіряє disk/RAM, архітектуру образів та app health на `127.0.0.1:3100`. Production secrets і migration image у preflight не використовуються.
- `HikingPetDockerDeploy` перевіряє env file, запускає migration image тимчасовим контейнером, потім змінює app container на `127.0.0.1:3000` і перевіряє `/api/health`.
- GitHub Actions має окремий IAM User для AWS credentials, без OIDC. Nginx і TLS залишаються на EC2 host.

## Runtime і rollback

На EC2 production env file розташований у `/var/www/hiking-pet/shared/.env.production`. Docker передає його значення non-root app/migration процесам; файл не входить до images. Deployment бере host `flock`, а GitHub jobs серіалізуються через concurrency group.

Active і previous Docker releases записуються у `/var/www/hiking-pet/docker-state/active.json` та `previous.json`. Якщо кандидат не проходить health check, script запускає попередній healthy container і перевіряє його health. Міграції БД автоматично не відкочуються; нові migrations мають бути backward-compatible.

Під час переходу перевірено два послідовні Docker releases і automatic Docker-to-Docker rollback: unhealthy кандидат повернув active release з `f69ccf2` на `ec11310`; після цього production повернуто на `f69ccf2`. Rollback test змінив лише `DRIZZLE_ENV` для кандидата, migration image не додав нових SQL migrations, production env file відновлено байт-в-байт.

## ECR retention і legacy cleanup

ECR repositories не мають lifecycle expiration policy. Не вмикати automatic image deletion, доки active і previous app/migration digests не захищені від expiry. Не видаляти images, на які посилаються release ledgers.

Docker cutover і rollback перевірено. AWS cleanup legacy S3 objects, старих SSM Documents та inline IAM policies ще очікує окремого підтвердження. Сам S3 bucket не видаляти без перевірки інших consumers. Nginx і HTTPS залишаються.
