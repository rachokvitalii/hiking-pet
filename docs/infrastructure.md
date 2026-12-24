# Інфраструктура hiking-pet

Документ описує стан, видимий у `infrastructure/aws/`, `.github/workflows/ci.yaml` та deploy-файлах репозиторію. JSON-файли схожі на знімки/параметри AWS CLI, а не на декларативний IaC стек: з них не видно процедури створення ресурсів чи гарантії, що поточний AWS стан досі збігається з файлами.

## Загальна схема

```text
GitHub PR / push у master
  └─ GitHub Actions: check → build → (лише push у master) deploy
       ├─ build: Next.js standalone + пакет міграцій
       ├─ GitHub Actions credentials → S3 releases/<commit SHA>/ (artifact workflow)
       └─ AWS Systems Manager SendCommand → EC2 → deploy-artifact.sh
                                            ├─ S3 GetObject + checksum → локальний release
                                            ├─ PostgreSQL міграції з runtime env
                                            └─ symlink current → systemd hiking-pet → 127.0.0.1:3000
                                                                          ↑
Internet → Elastic IP / DNS → EC2 security group 80/443 → nginx/TLS → app
```

Це описує шлях у наявному workflow. Окремо в репозиторії лежать `HikingPetDeploy` і `deploy.sh`, що створюють реліз із Git і локально збирають Next.js на EC2; чинний workflow у `.github/workflows/ci.yaml` викликає `HikingPetArtifactDeploy` та `deploy-artifact.sh`, а не цей шлях.

## AWS ресурси й зв'язки

- **EC2**: instance `i-0ade443b24ecc8876`, тип `t3.small`, архітектура `x86_64`, AMI `ami-018084e3ec3fb333f`, зона `eu-north-1c`, VPC `vpc-06ede8dfbb6718446`, subnet `subnet-0798b4d718db77004`. Instance profile `hiking-pet-ec2-ssm-role`. Metadata options в знімку вимагають IMDSv2 (`HttpTokens=required`).
- **EBS**: root `/dev/sda1`, 20 GiB `gp3`, 3000 IOPS, 125 MiB/s; `Encrypted=false`, `DeleteOnTermination=true` у файлі. Це не описує резервні копії.
- **Elastic IP**: `13.49.31.71`, у знімку прив'язаний до цього EC2. Наявність DNS записів і фактичну прив'язку треба перевірити в AWS/DNS.
- **Security group** `launch-wizard-2`: inbound TCP 80/443 з `0.0.0.0/0`, TCP 22 із заповнювача `<YOUR_PUBLIC_IP>/32`; outbound увесь трафік. SSH CIDR — незаповнений/шаблонний фрагмент у Git.
- **IAM для EC2/SSM**: роль `hiking-pet-ec2-ssm-role` довіряє `ec2.amazonaws.com`, має `AmazonSSMManagedInstanceCore` і inline `HikingPetArtifactRead` (`s3:GetObject` для `releases/*`). Роль дає EC2 можливість отримати артефакти й керуватись SSM.
- **IAM для GitHub deploy**: файли описують inline дозволи для SSM (`SendCommand` на документ та EC2; для звичайного варіанту також `GetCommandInvocation`) і S3 upload у `releases/*`. У workflow використовуються GitHub secrets `AWS_ACCESS_KEY_ID` і `AWS_SECRET_ACCESS_KEY`; назву/стан IAM user та спосіб видачі ключів потрібно звірити в AWS. `groups.json` порожній.
- **SSM documents**: `HikingPetArtifactDeploy` запускає `/var/www/hiking-pet/deploy-artifact.sh <SHA>` як `ubuntu`; `HikingPetDeploy` запускає `deploy.sh`. У workflow використовується перший документ.
- **S3** `hiking-pet-artifacts-rachokvitalii`, регіон `eu-north-1`: об'єкти релізу розміщуються в `releases/<40-символьний SHA>/`. Файли конфігурації задають блокування публічного доступу, bucket-owner-enforced ownership, AES256 server-side encryption і видалення об'єктів з префіксом `releases/` через 30 днів. Incomplete multipart upload видаляються через 1 день. `bucket-versioning.json` порожній — стан versioning з Git не встановити.
- **Прикладний хостинг**: systemd unit `hiking-pet` запускає `/var/www/hiking-pet/start.sh` від `ubuntu`, робоча директорія — `current`, перезапуск при помилці з інтервалом 5 секунд. `start.sh` слухає loopback `127.0.0.1:3000`. Nginx проксіює `codecamp.stream` та `www.codecamp.stream` на цей порт; TLS файли вказують на Certbot `/etc/letsencrypt/live/codecamp.stream/`. DNS, фактичні nginx/systemd файли, cert renewal і правила firewall поза SG у Git не підтверджені.
- **База даних**: застосунок використовує PostgreSQL через `DATABASE_URL`, але в наведених AWS файлах немає декларації RDS чи іншого DB ресурсу. Не робити висновок, що БД розміщена на цьому EC2 або керується AWS.

## Конфігурація і secrets

У Git зберігаються deploy-шаблони, SSM documents, параметри ресурсів і `.env.example`, але не робочий production env. На EC2 обидва deploy-скрипти очікують `/var/www/hiking-pet/shared/.env.production`; `start.sh` читає саме цей файл через `node --env-file`, а скрипти міграцій читають із нього `DATABASE_URL` та `PROD_DATABASE_URL`. Деплой перевіряє, що ці два URL існують і однакові. Отже runtime secrets і production-значення очікуються у файлі на EC2, а не в артефакті/репозиторії. Файл не створюється deploy workflow або скриптами.

GitHub credentials для AWS зберігаються як Actions secrets `AWS_ACCESS_KEY_ID` та `AWS_SECRET_ACCESS_KEY`; workflow задає регіон, bucket та instance ID безпосередньо в YAML. Наявність захисту GitHub Environment `production`, approval rules, ротації ключів і MFA з репозиторію не визначається.

Різниця конфігурацій: `.env.example` — перелік/приклади для розробки; CI задає лише placeholder `DATABASE_URL`, `AUTH_SECRET` і `SKIP_ENV_VALIDATION=1` для build; production runtime конфіг — локальний на EC2 файл `shared/.env.production`. Не копіювати `.env.example` як production без встановлення правильних значень. Вміст наявних локальних `.env` файлів не включено в цю документацію.

## Що перевірити вручну

1. Зіставити ці знімки з поточними EC2, SG, EBS, EIP, S3 bucket policy/versioning/encryption/lifecycle та IAM у AWS.
2. Перевірити DNS, TLS/Certbot, фактичні nginx/systemd налаштування, монтування дисків і наявність `/var/www/hiking-pet/shared/.env.production` на хості.
3. Встановити, де фактично працює PostgreSQL, чи є backup/restore і які endpoint/credentials використовуються.
4. Перевірити GitHub production environment, secrets і права deploy IAM user. Репозиторій не підтверджує їх створення/захист.
