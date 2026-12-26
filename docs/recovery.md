# Відновлення hiking-pet

## Перехід до першого Docker release

До Docker deployment зберігати останній healthy host release, `/var/www/hiking-pet/current`, `/var/www/hiking-pet/shared/.env.production` і unit `hiking-pet.service`. Старий автоматичний S3 deployment має бути вимкнений.

Перед Docker deployment Actions запускає SSM preflight, який перевіряє фактичний disk/RAM, тягне обидва digest images і запускає лише app image на `127.0.0.1:3100`. Він використовує sanitized placeholder env, не викликає migration image і не має production DB credentials. Поки перевірка йде, systemd app лишається активним на `3000`.

Після успішного preflight deploy script бере host lock, перевіряє production env file Docker-сумісність і права. Безпосередньо перед production migration він зупиняє та вимикає systemd. Якщо перший Docker deploy не став healthy, одноразовий ручний rollback:

```bash
sudo systemctl enable --now hiking-pet
sudo systemctl status hiking-pet
curl --fail http://127.0.0.1:3000/
```

Перевірити також HTTPS через Nginx. Не видаляти старий release або unit, доки перший Docker app не healthy.

## Після Docker cutover

Deployment ledger розміщений у `/var/www/hiking-pet/docker-state/active.json` і `previous.json`. Здоровий повтор активного SHA+digest не запускає міграції. Новий release виконує відповідний migration image як тимчасовий container, зупиняє попередній app container, запускає candidate на `127.0.0.1:3000` і перевіряє health.

Якщо candidate не healthy, deploy script автоматично запускає попередній healthy Docker container. Перевірити `docker ps`, `docker logs <container>` та `curl --fail http://127.0.0.1:3000/api/health`. Якщо Docker-to-Docker rollback теж failed, не чистити images/state; відновити попередній контейнер вручну за digest із `previous.json` і розслідувати SSM stderr.

Успішна migration перед невдалим app activation може лишити нову схему БД; schema rollback не виконується. Потрібна backward-compatible migration.

## Legacy cleanup та image retention

Видаляти host systemd/unit/release, старі artifact scripts, legacy SSM Documents, unused IAM policies та S3 release artifacts лише після успішного Docker deployment і перевіреного Docker-to-Docker rollback. Перевірити, що S3 bucket чи IAM policy не потрібні іншим workloads.

Автоматичне ECR image expiration вимкнене. Не видаляти active/previous app і migration digests. Для відновлення instance перевірити EC2 instance role pull permissions, SSM connectivity, Docker availability, host env file, Nginx/TLS та ECR digest availability до запуску deploy.
