# Відновлення hiking-pet

## Docker deployment

Перед зміною release GitHub Actions запускає `HikingPetDockerPreflight`: перевіряє capacity, тягне обидва immutable digest images та запускає app на `127.0.0.1:3100` із placeholder env. Preflight не виконує DB migrations і не зупиняє production app.

Після успішного preflight SSM deploy перевіряє `/var/www/hiking-pet/shared/.env.production` і її permissions. Окремий тимчасовий migration container виконує migrations. Потім кандидат app запускається на `127.0.0.1:3000` та проходить health check через `/api/health`. Nginx і TLS на host не змінюються.

## Automatic rollback

Ledger поточного та попереднього release розташований у `/var/www/hiking-pet/docker-state/active.json` і `previous.json`. Якщо candidate не healthy, script зупиняє candidate і запускає попередній healthy Docker container. Перевірити `docker ps`, `docker logs <container>` і `curl --fail http://127.0.0.1:3000/api/health`.

Якщо автоматичний rollback теж не пройшов, не видаляти images, containers або ledgers. Прочитати `active.json` / `previous.json`, перевірити Docker logs і SSM stderr, потім вручну запустити container, на який вказує `previous.json`, та повторити health check. Systemd більше не є runtime rollback шляхом.

Успішна migration перед невдалим app activation може лишити нову схему БД; schema rollback не виконується. Для production використовувати backward-compatible expand/contract migrations.

## Retention і legacy cleanup

Зберігати active/previous app і migration digests у ECR та відповідні images на host. ECR lifecycle expiration policy не налаштована; не вмикати автоматичне видалення, доки active/previous digests не захищені.

Docker-to-Docker automatic rollback перевірено. Старі AWS S3 release objects, SSM Documents і legacy-only inline IAM policies лишаються до окремого підтвердження cleanup. Не видаляти сам S3 bucket без перевірки інших consumers. Nginx/TLS конфігурація зберігається.
