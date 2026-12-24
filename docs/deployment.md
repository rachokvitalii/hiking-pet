# CI/CD та релізи

## Потік від Pull Request до production

Workflow `.github/workflows/ci.yaml` запускається на Pull Request до `master` і на push у `master`.

1. **Перевірка** (`check`): runner `ubuntu-24.04`, checkout без збереження credentials, pnpm, Node `24.24.0` із кешем pnpm, `pnpm install --frozen-lockfile`, потім `pnpm check`.
2. **Збірка** (`build`) запускається після успішного `check`: встановлює залежності frozen lockfile, будує Next.js з `SKIP_ENV_VALIDATION=1` і placeholder DB/auth env. Перевіряє `.next/standalone/server.js` та непорожній `.next/standalone/.next/BUILD_ID`.
3. **Пакування**: копіює `public` (якщо є) і `.next/static` у standalone, відхиляє `.env*` у standalone; пакує `hiking-pet.tar.gz`. Для міграцій копіює `drizzle/` у `deploy/migrations/`, ставить production dependencies з окремим lockfile, перевіряє drizzle-kit і відхиляє `.env*`. Створює `migrations.tar.gz`. Для кожного архіву створюється SHA-256 файл.
4. **Actions artifact**: два архіви й checksum-файли публікуються як `hiking-pet-standalone` з retention **3 дні**, overwrite увімкнений.
5. **Умова deploy**: `deploy` залежить від `check` і `build`, працює тільки для `push` на `refs/heads/master` у GitHub Environment `production`. Concurrency group — `hiking-pet-production`, паралельний запуск не скасовується.
6. **Захист від застарілого commit**: перед upload і перед SSM виклик підтверджується, що `GITHUB_SHA` дорівнює актуальному SHA `master`; інакше job завершується без деплою.
7. **S3 upload**: перевіряються локальні checksum, після чого чотири файли завантажуються в `s3://hiking-pet-artifacts-rachokvitalii/releases/<SHA>/` у `eu-north-1`.
8. **SSM запуск**: workflow надсилає `HikingPetArtifactDeploy` на instance `i-0ade443b24ecc8876` з `CommitSha`. Чекає до 2400 секунд, опитуючи `GetCommandInvocation` кожні 10 секунд; `Success` завершує успішно, інші фінальні статуси або timeout — помилка. SSM document має власний timeout 1800 секунд.

PR перевіряє/будує, але не запускає production deploy. Після merge deploy відбувається на push до `master`; окремий ручний крок релізу у workflow не описаний.

## Дії на EC2 (artifact шлях, активний у workflow)

`deploy-artifact.sh` бере ексклюзивний lock `/var/www/hiking-pet/deploy.lock`, перевіряє SHA та що він є предком `origin/master` у локальному clone `/var/www/hiking-pet/repo`. Release директорія — `releases/<SHA>`.

Для нового release скрипт завантажує app і migration архіви та checksum із S3 за допомогою `/snap/bin/aws`, суворо перевіряє SHA-256 і структуру пакета. Перевіряються `server.js`, BUILD_ID, drizzle journal і executable drizzle-kit. Неповна директорія, створена поточним запуском, видаляється при виході.

Перед перемиканням релізу виконуються production migrations з `migration-package`, використовуючи `shared/.env.production`. Скрипт прибирає успадковані `DATABASE_URL`/`PROD_DATABASE_URL`, зчитує їх із env-файлу та вимагає рівності; запускає `pnpm db:migrate:prod` (`DRIZZLE_ENV=production drizzle-kit migrate`). Помилка міграції зупиняє deploy до перемикання symlink. Міграції бази даних не відкатуються скриптом.

Після міграцій `current` атомарно перемикається на новий SHA, systemd service перезапускається. Health check до 15 спроб із паузою 2 секунди перевіряє service active, cwd головного PID дорівнює очікуваному release, а `http://127.0.0.1:3000` повертає HTTP 200.

## Rollback і retention

Якщо restart або health check нового release не проходить, `current` повертається на попередній release, service перезапускається, і той самий health check виконується для попереднього release. Успішний rollback повертає помилковий статус deploy (exit 1); невдалий rollback позначається критичним (exit 2). Це відкат коду, не схеми/даних БД; сумісність міграцій із попереднім кодом треба забезпечувати окремо.

Після успішного deploy cleanup на EC2 зберігає три найновіші готові release за mtime, а також не видаляє активний і попередній реліз. Помилка cleanup лише логуються як warning. S3 lifecycle налаштований у Git на видалення `releases/` об'єктів через 30 днів; GitHub Actions artifact живе 3 дні. Це три різні рівні retention. Фактичний lifecycle/versioning у S3 треба перевірити в AWS.

Якщо той самий SHA вже є активним, скрипт виконує health check та виходить; він не повторює міграції/restart за умови здорового релізу.

## Альтернативний/старіший шлях у репозиторії

`HikingPetDeploy` → `deploy.sh` перевіряє master ancestry, архівує source з Git на EC2, ставить залежності, будує Next.js на сервері, виконує ті ж перевірки env/migrations і переключає `current` з подібними health check/rollback/retention. У чинному CI YAML немає виклику цього SSM document. Наявність файла не доводить, що ним користуються вручну або що він актуальний у SSM.

## Ручні передумови та неперевірене

- GitHub Actions secrets `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`, production Environment і його правила мають бути налаштовані поза YAML; точний стан невідомий.
- EC2 має бути під SSM, мати `/snap/bin/aws`, Node у `/home/ubuntu/.nvm/versions/node/v24.24.0/bin`, pnpm, Git clone з remote `origin`, файли systemd/nginx і runtime env. Скрипти частину припускають, але не встановлюють.
- Міграція може бути успішною, а наступний restart/health check невдалим: автоматичний rollback не повертає DB.
- Не видно окремого health endpoint, DB health check, backup, approval gate деталей чи автоматичного повтору SSM.
