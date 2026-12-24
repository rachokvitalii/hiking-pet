# Відновлення hiking-pet на новому EC2

Цей порядок відновлює хост за наявними deploy-припущеннями. У репозиторії немає повного bootstrap/IaC сценарію, DB backup, конфігурації DNS або інструкції відновлення секретів. Тому точні AMI/мережу/пакети та джерело DB треба підтвердити перед production відновленням.

## 1. Підготувати AWS

1. Вибрати/створити EC2 у `eu-north-1` із сумісною архітектурою `x86_64`. Поточний знімок указує `t3.small`, AMI `ami-018084e3ec3fb333f`, `eu-north-1c`, VPC/subnet та root gp3 20 GiB. Перевірити актуальність AMI, мережі та розміру диска; не вважати ці значення гарантованими для нового хоста.
2. Створити/прив'язати security group із доступом 80/443 з інтернету та обмеженим SSH, якщо він потрібен. Наявний JSON містить placeholder для SSH CIDR; замінити його фактичним дозволеним джерелом у AWS, не застосовувати буквально.
3. Призначити instance profile з SSM Managed Instance Core і доступом `s3:GetObject` на bucket/prefix релізів. Перевірити SSM connectivity та права.
4. Призначити Elastic IP (поточний знімок: `13.49.31.71`) за затвердженим планом і перевірити DNS для `codecamp.stream` та `www.codecamp.stream`. Не переносити IP автоматично, якщо старий інстанс ще активний.
5. Налаштувати/перевірити GitHub deploy IAM credentials і Actions secrets; значення не зберігаються в Git. Перевірити SSM document `HikingPetArtifactDeploy` і дозвіл GitHub principal надсилати команду на новий instance ID. Поточний workflow має instance ID жорстко заданим, тож його відповідність новому EC2 потребує окремого контрольованого оновлення конфігурації; документ не змінює workflow.

## 2. Підготувати ОС і застосунок

На новому EC2 встановити сумісні версії/компоненти, які скрипт очікує: Node `24.24.0` у вказаному nvm шляху, pnpm, Git, curl, tar, sha256sum, flock, systemd, nginx і AWS CLI за шляхом `/snap/bin/aws`. Конкретна ОС/команди встановлення в репозиторії не зафіксовані.

Створити структуру та власника `ubuntu` згідно зі скриптом:

```text
/var/www/hiking-pet/
  repo/                       # clone репозиторію з origin/master
  releases/
  shared/.env.production      # відновити з контрольованого secret store
  current -> releases/<SHA>   # створить deploy script
  start.sh                    # копія з deploy/migrations/deploy/scripts/
  deploy-artifact.sh          # копія з deploy/migrations/deploy/scripts/
```

Заповнити `shared/.env.production` runtime значеннями застосунку та production DB. Міграції вимагають наявності `DATABASE_URL` і `PROD_DATABASE_URL` та їх точного збігу. Секрети не брати з CI placeholder чи `.env.example`; спосіб їх збереження/резервування в репозиторії не описаний. Задати мінімально потрібні права читання для service user `ubuntu`.

Встановити systemd unit з `deploy/migrations/deploy/systemd/hiking-pet.service` і nginx config з `deploy/migrations/deploy/nginx/hiking-pet.conf`, перевіривши домени, upstream і локальні шляхи TLS. Отримати/відновити TLS сертифікати через затверджений Certbot процес; файли конфігурації посилаються на `/etc/letsencrypt/...`, але сертифікати/renewal не зберігаються в Git. Увімкнути потрібні сервіси та перевірити права `sudo systemctl restart hiking-pet` для deploy user.

Клон має містити `origin` та історію `master`, бо deploy script робить fetch і перевіряє, що SHA є предком `origin/master`. Artifact режим усе одно використовує цей clone для перевірки SHA.

## 3. Відновити базу даних

Визначити фактичне розташування PostgreSQL і відновити/під'єднати БД окремим перевіреним DB runbook. AWS конфігурація в цьому репозиторії не визначає DB ресурс, backup, retention або процедуру restore. Не запускати перший deploy, доки коректність DB endpoint, доступів і даних не підтверджена.

## 4. Запустити реліз

Після підготовки EC2 і DB виконати push у `master` через звичний PR процес, щоб workflow зібрав і завантажив артефакти. Поточний workflow надсилає `HikingPetArtifactDeploy` на instance ID, зафіксований у YAML, а не динамічно вибраний хост. Переконатися, що він вказує на новий EC2 до запуску production deploy.

SSM script завантажить реліз за SHA із S3, звірить checksum, виконає міграції, перемкне `current`, перезапустить service та перевірить локальну відповідь HTTP 200. Перевірити SSM invocation output, `systemctl status hiking-pet`, локальний `curl http://127.0.0.1:3000` і доступність домену через nginx/TLS.

Якщо deploy неуспішний, script повертає symlink і service до попереднього release, якщо він існує та проходить health check. На порожньому новому хості попереднього релізу може не бути, тому rollback не є способом відновлення першого запуску. Міграції не відкатуються автоматично. Якщо S3 артефакт недоступний, перевірити bucket/prefix, lifecycle та IAM `GetObject`; не перебудовувати реліз вручну без збереження відповідності SHA.

## 5. Що потрібно підтвердити до аварійного сценарію

- Авторитетне місце зберігання production env secrets та актуальні власники/процес доступу.
- PostgreSQL endpoint, backups, restore point і перевірений порядок відновлення.
- Поточні DNS, EIP ownership, TLS issuance/renewal, AMI, subnet і SSH CIDR.
- Чи зберігає S3 потрібний SHA: lifecycle видаляє `releases/` після 30 днів за Git конфігурацією; GitHub build artifact має 3-денний retention.
- Як змінити instance ID у CI для нового EC2 та хто має право на production environment/deploy credentials.
