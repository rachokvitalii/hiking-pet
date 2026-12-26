# Інфраструктура hiking-pet

## Docker production topology

```text
GitHub PR / push у master
  └─ Actions: check → linux/amd64 app+migration images
       └─ push у master: private ECR eu-north-1, full SHA tag → digest
            └─ SSM preflight → existing EC2 Docker deploy
                 ├─ temporary migration container
                 └─ app container on 127.0.0.1:3000
                      ↑
Internet → Elastic IP / DNS → EC2 port 80/443 → host nginx/TLS
```

Pipeline описаний у `.github/workflows/ci.yaml`; app та migration image описані в кореневому `Dockerfile`. Немає standalone mode або альтернативного artifact deployment job. Nginx та HTTPS залишаються host-side.

## Наявний EC2 snapshot

`infrastructure/aws/ec2/instance.json` вказує instance `i-0ade443b24ecc8876`, `t3.small`, `x86_64`, у `eu-north-1c`, з EC2 role `hiking-pet-ec2-ssm-role`. `volumes.json` вказує 20 GiB gp3 root volume. Ці snapshots не підтверджують поточну конфігурацію AWS, доступну RAM/disk або встановлений Docker.

До першого Docker deploy виконати SSM preflight: порівняти фактичний вільний диск із чотириразовим розміром app+migration images плюс 2 GiB reserve; заміряти app RAM під час smoke-test та перевірити, що available RAM після запуску не нижче 20% total або 256 MiB. Preflight запускає app image на port 3100 із sanitized env і перевіряє health, не зупиняючи systemd та не виконуючи migrations/DB access.

## ECR

`infrastructure/aws/ecr/repositories.json` описує приватні `hiking-pet` і `hiking-pet-migrations` у `eu-north-1`, immutable tags, scan-on-push та AES256 encryption. ECR lifecycle expiration не налаштований; активні й попередні app/migration digests мають залишатися доступними.

GitHub workflow спершу будує images, публікує унікальні staging tags, а потім додає full-SHA immutable tags через ECR manifest copy. Існуючий SHA tag приймається лише за digest match. Часткова публікація не є deployable, доки обидва images не підтверджено.

## IAM і SSM

- EC2 role отримує `HikingPetEcrRead`: лише pull app/migration repositories та ECR login.
- Окремий `hiking-pet-github-docker-deploy` IAM User і його least-privilege policy описані у `infrastructure/aws/iam/users/hiking-pet-github-docker-deploy/`. OIDC provider/role не потрібні; GitHub workflow не має `id-token` permission.
- `HikingPetDockerPreflight` та `HikingPetDockerDeploy` SSM Documents запускають scripts з commit, який надходить через SSM, на EC2. Інстансу потрібен доступ до `origin/master` для отримання скриптів.

AWS CLI credentials у робочому середовищі не були доступні під час підготовки цих змін; реальні ECR repositories, IAM User/policies, SSM Documents і EC2 доступ потрібно звірити/застосувати в AWS перед deployment. JSON/YAML у репозиторії є snapshots, не Terraform/Ansible і не є доказом live state.

## Застарілі ресурси

Legacy S3, IAM policies, `HikingPetArtifactDeploy`/`HikingPetDeploy` та systemd service мають залишитися до успішного Docker deployment і Docker-to-Docker rollback verification. Після перевірки видалити лише legacy-only resources і S3 release objects; перевірити, що bucket чи policy не мають інших consumers. Nginx і HTTPS не видаляти.
