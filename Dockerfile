# syntax=docker/dockerfile:1.7

FROM node:24.24.0-bookworm-slim AS base
ENV PNPM_HOME="/pnpm"
ENV COREPACK_HOME="/opt/corepack"
ENV PATH="$PNPM_HOME:$PATH"
RUN corepack enable && corepack prepare pnpm@10.11.1 --activate
WORKDIR /app

FROM base AS app-deps
COPY package.json pnpm-lock.yaml .npmrc ./
RUN pnpm install --frozen-lockfile

FROM base AS app-builder
ENV SKIP_ENV_VALIDATION=1
ENV DATABASE_URL=postgresql://build:build@127.0.0.1:1/build
ENV AUTH_SECRET=build-placeholder-not-a-production-secret
COPY --from=app-deps /app/node_modules ./node_modules
COPY . .
RUN pnpm build

FROM base AS app-prod-deps
COPY package.json pnpm-lock.yaml .npmrc ./
RUN pnpm install --prod --frozen-lockfile

FROM node:24.24.0-bookworm-slim AS app
ENV NODE_ENV=production
ENV HOSTNAME=0.0.0.0
ENV PORT=3000
WORKDIR /app
COPY --from=app-prod-deps --chown=node:node /app/node_modules ./node_modules
COPY --from=app-builder --chown=node:node /app/.next ./.next
COPY --from=app-builder --chown=node:node /app/public ./public
COPY --from=app-builder --chown=node:node /app/package.json ./package.json
COPY --from=app-builder --chown=node:node /app/next.config.ts ./next.config.ts
COPY --from=app-builder --chown=node:node /app/src/env.ts ./src/env.ts
USER node
EXPOSE 3000
CMD ["node_modules/.bin/next", "start", "--hostname", "0.0.0.0", "--port", "3000"]

FROM base AS migration-deps
COPY deploy/migrations/package.json deploy/migrations/pnpm-lock.yaml ./
RUN pnpm install --prod --frozen-lockfile

FROM node:24.24.0-bookworm-slim AS migrations
ENV NODE_ENV=production
ENV DRIZZLE_ENV=production
ENV PNPM_HOME="/pnpm"
ENV COREPACK_HOME="/opt/corepack"
ENV PATH="$PNPM_HOME:$PATH"
RUN corepack enable
COPY --from=base /opt/corepack /opt/corepack
WORKDIR /app
COPY --from=migration-deps --chown=node:node /app/node_modules ./node_modules
COPY --chown=node:node deploy/migrations/package.json ./package.json
COPY --chown=node:node deploy/migrations/drizzle.config.ts ./drizzle.config.ts
COPY --chown=node:node drizzle ./drizzle
USER node
CMD ["pnpm", "db:migrate:prod"]
