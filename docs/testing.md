# Testing

## Unit tests

Unit tests do not need a database:

```sh
pnpm test
```

## Integration tests

Integration tests use a disposable local PostgreSQL database. They refuse to run unless `TEST_DATABASE_URL` points to `localhost`, `127.0.0.1`, or `::1` and the database name ends in `_test`.

Create a database such as `hiking_pet_test`, then run migrations and tests with the same test-only URL:

```sh
export TEST_DATABASE_URL='postgresql://postgres:password@127.0.0.1:5432/hiking_pet_test'
DATABASE_URL="$TEST_DATABASE_URL" pnpm db:migrate
pnpm test:integration
```

Do not point `TEST_DATABASE_URL` at development or production data. Integration fixtures use unique test users and delete them after each test.

GitHub Actions runs integration tests in a separate job for non-draft pull requests targeting `master` (when opened, reopened, marked ready for review, or updated with new commits). That job provisions a disposable PostgreSQL service, applies the repository migrations, and runs the integration suite. Pushes to `master` still run unit tests, lint, type checks, and Docker smoke checks without starting the PostgreSQL service.
