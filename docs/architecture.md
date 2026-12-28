# Архітектура Hiking Pet

Схема описує поточний production/staging deployment з Docker на AWS EC2. У застосунку використовується Next.js (SSR та API), PostgreSQL через Neon, Vercel Blob для зображень маршрутів, OpenAI для AI-функцій і Open-Meteo для прогнозу погоди. DNS спрямовує домени на Elastic IP EC2; окремий CDN у поточному request path не налаштований.

## Компоненти та потоки даних

```mermaid
flowchart LR
  subgraph Client[Користувач]
    Browser[Браузер]
  end

  subgraph AWS[AWS eu-north-1]
    DNS[DNS домену]
    EIP[Elastic IP]
    subgraph Host[EC2 — один host]
      SG[Security Group · 80/443]
      Nginx[Nginx · TLS termination · reverse proxy]
      Prod[Docker: Next.js production\n127.0.0.1:3000]
      Stage[Docker: Next.js staging\n127.0.0.1:3001]
      SSM[AWS Systems Manager\nкоманди deploy / preflight]
      Param[SSM Parameter Store\nstaging env · SecureString]
      Role[EC2 instance role]
    end
    ECR[Private ECR\napp + migrations images]
  end

  subgraph Managed[Зовнішні керовані сервіси]
    Neon[(Neon PostgreSQL + pgvector\nproduction / staging branches)]
    Blob[Vercel Blob\nпублічні зображення маршрутів]
    OpenAI[OpenAI API\nembeddings · recommendations · assistant]
    Weather[Open-Meteo API\nпрогноз погоди]
  end

  Browser -->|HTTPS запит| DNS --> EIP --> SG --> Nginx
  Nginx -->|codecamp.stream → :3000| Prod
  Nginx -->|staging.codecamp.stream → :3001| Stage

  Prod <-->|SQL через Drizzle| Neon
  Stage <-->|SQL через Drizzle| Neon
  Prod -->|запит на upload, серверна авторизація| Blob
  Stage -->|запит на upload, серверна авторизація| Blob
  Blob -->|URL зображення| Prod
  Blob -->|URL зображення| Stage
  Prod -->|embeddings / AI запити| OpenAI
  Stage -->|embeddings / AI запити| OpenAI
  Prod -->|координати маршруту → прогноз| Weather
  Stage -->|координати маршруту → прогноз| Weather

  GitHub[GitHub Actions\nchecks · tests · Docker build] -->|push immutable images| ECR
  GitHub -->|SSM SendCommand| SSM
  SSM -->|отримати image та запустити deploy| Host
  Role -->|pull images| ECR
  Role -->|прочитати staging env| Param
  SSM -->|staging secrets| Param
```

### Основний запит застосунку

1. Браузер звертається до домену; DNS веде на Elastic IP EC2.
2. Security Group пропускає HTTP/HTTPS. Nginx завершує TLS і проксіює запит до локального Next.js контейнера: production на `3000`, staging на `3001`.
3. Next.js рендерить сторінку або обробляє API/action. Вхід, права доступу й серверна бізнес-логіка працюють у застосунку.
4. Drizzle надсилає SQL-запити до відповідної гілки Neon PostgreSQL. Production і staging мають окремі середовища даних.
5. Відповідь повертається через Nginx та HTTPS до браузера.

### Потоки окремих функцій

- **Зображення маршрутів:** адміністратор надсилає файл до Next.js endpoint; endpoint перевіряє роль, тип і розмір, сервер завантажує файл у Vercel Blob. Застосунок отримує публічний URL і використовує його в описі маршруту, який зберігається в PostgreSQL.
- **AI-рекомендації та асистент:** Next.js читає профіль і маршрути з PostgreSQL, за потреби отримує embedding/відповідь через OpenAI API. Embeddings маршрутів зберігаються у pgvector у Neon. Якщо OpenAI недоступний або не налаштований, рекомендації мають rule-based fallback.
- **Погода:** сервер бере координати та тривалість маршруту з PostgreSQL, запитує Open-Meteo і повертає прогноз для маршруту.
- **Секрети:** production env-файл зберігається на EC2 окремо від Docker image. Для staging SSM Parameter Store зберігає SecureString; instance role дозволяє deployment матеріалізувати його як локальний env-файл із обмеженими правами.

## Доставка змін

```mermaid
flowchart LR
  Dev[Розробник] --> PR[Pull Request]
  PR --> CI[GitHub Actions\nlint · typecheck · unit/integration tests\nDocker build та smoke test]
  CI -->|merge/push у master або staging| Build[Збірка app і migration images]
  Build --> ECR[Private ECR\nimmutable SHA tags / digests]
  Build --> SSM[AWS SSM preflight, потім deploy]
  ECR -->|EC2 instance role pull| Host[EC2 Docker host]
  SSM --> Host
  Host --> Migration[Migration container → Neon]
  Migration --> App[App container → localhost:3000 або :3001]
  App --> Nginx[Nginx → домен / HTTPS]
```

PR запускає перевірки та збірку образів; push у `master` або `staging` публікує образи в ECR і запускає відповідний deployment через SSM. Перед production deploy виконується preflight. Міграції запускаються окремим контейнером перед заміною застосунку. Заміна production контейнера зараз може спричинити коротке переривання обслуговування; rollback застосунку не відкочує міграції БД.

## Межі та нотатки

- Runtime розміщений на одному EC2 host; Nginx і контейнери є єдиною точкою відмови для обох середовищ.
- Next.js серверна логіка виконується в Docker на EC2, тобто поточний runtime не є Vercel Serverless deployment.
- Поточний зовнішній маршрут не містить CDN перед EC2. TLS завершується на Nginx.
- Ключі й connection strings передаються як runtime configuration та не вбудовуються в Docker images.
- Деталі deployment, середовищ і відновлення: [infrastructure.md](infrastructure.md), [deployment.md](deployment.md), [recovery.md](recovery.md).
