## Context

`packingListsRouter` applies user ownership filters in its list, read, update, and delete procedures. The API uses Drizzle with PostgreSQL, while the current unit suite runs without a database. A real PostgreSQL test database is needed to cover query behavior, foreign keys, and persistence across procedure calls.

The router's caller can be invoked with a controlled session and the test database context, avoiding an actual login flow while exercising the router, protected procedure, Drizzle, and PostgreSQL together.

## Goals / Non-Goals

**Goals:**
- Verify create/read/list/update/delete behavior against PostgreSQL.
- Verify one user's list cannot be read or changed by another user.
- Use only disposable test data and an isolated test database in CI.

**Non-Goals:**
- Test browser UI or authentication provider redirects.
- Change packing list behavior or production schema.
- Use production credentials, databases, or external services.

## Decisions

- Use the GitHub Actions PostgreSQL service in a dedicated job that runs only for pull requests targeting `master`.
- Keep integration tests in a distinct Vitest config and package script so unit tests remain runnable without PostgreSQL.
- Apply the repository's Drizzle migrations to the disposable database before running the integration suite.
- Invoke `packingListsRouter` through its server-side caller with test session data and the test database.
- Create unique test users and lists and clean them up after each test.

## Risks / Trade-offs

- Developers need a local disposable PostgreSQL database and a test-only `DATABASE_URL` to run integration tests.
- Database-backed tests run slower than unit tests and can fail if the test database is not ready or migrations did not run.
- This covers router/database behavior, not NextAuth's real provider integration or browser behavior.

## Migration Plan

No production migration is needed. On pull requests, CI provisions a temporary PostgreSQL service, applies existing Drizzle migrations, and runs the integration command. Pushes to `master` retain unit/static/build checks without starting PostgreSQL. Local instructions must point to a disposable database only.

## Open Questions

None.
