# Інфраструктура hiking-pet

## Production topology

```text
GitHub PR / push у master
  └─ Actions: checks → linux/amd64 app+migration images
       └─ push у master: private ECR eu-north-1, full SHA tag → digest
            └─ SSM preflight → existing EC2 Docker deploy
                 ├─ temporary migration container
                 └─ app container on 127.0.0.1:3000
                      ↑
Internet → Elastic IP / DNS → EC2 port 80/443 → host nginx/TLS
```

Pipeline описаний у `.github/workflows/ci.yaml`; app та migration image описані у кореневому `Dockerfile`. Next.js standalone mode і S3 artifact deployment прибрані. Nginx і HTTPS залишаються на host.

## EC2 та поточний стан

Інстанс `i-0ade443b24ecc8876` у `eu-north-1` працює. Під час фінального preflight було близько 9.2 GB вільного диска та 1.25 GB доступної RAM; test app використав близько 105 MB. Production container слухає тільки `127.0.0.1:3000`; host Nginx обслуговує HTTP/HTTPS.

Перевірено production HTTPS для `codecamp.stream` і `/api/health`. Після перевірки Docker-to-Docker rollback active release — `f69ccf2`, previous release — `ec11310`. Старий systemd service вимкнений і не використовується.

## ECR і IAM/SSM

Приватні ECR repositories `hiking-pet` та `hiking-pet-migrations` розташовані у `eu-north-1`, використовують immutable tags і scan-on-push. Lifecycle expiration policy для ECR не налаштована.

GitHub Actions використовує окремого IAM User з ECR push та SSM permissions, без OIDC. EC2 role має ECR pull permissions. `HikingPetDockerPreflight` і `HikingPetDockerDeploy` завантажують scripts із commit у `origin/master`.

JSON/YAML у `infrastructure/aws/` є конфігураційними snapshots, а не механізмом provisioning. Terraform та Ansible не використовуються.

## Legacy AWS resources

Після успішних Docker deployment та automatic rollback перевірки legacy S3 `releases/` objects, `HikingPetArtifactDeploy` / `HikingPetDeploy` SSM Documents, legacy-only inline IAM policies, host systemd unit і release files видалені. S3 bucket і старий IAM User/key залишені; у старого user більше немає inline policies. Active/previous ECR images, Docker ledgers, env file, repo clone та Nginx/TLS залишені.
