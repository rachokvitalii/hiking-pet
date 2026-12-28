## 1. Integration test setup

- [x] 1.1 Add a separate Vitest integration configuration and a test setup that requires an explicit test database URL.
- [x] 1.2 Add test fixtures for users and packing lists with cleanup that leaves no test rows behind.
- [x] 1.3 Cover create, list/read, update, and delete behavior through `packingListsRouter` against PostgreSQL.
- [x] 1.4 Cover ownership isolation for read and update/delete attempts by another user.

## 2. Continuous integration and verification

- [x] 2.1 Add a dedicated PR-only CI job with a disposable PostgreSQL service, apply existing migrations, and run the integration suite.
- [x] 2.2 Document local setup and command for running the integration suite with a disposable database.
- [x] 2.3 Run unit tests, integration tests, lint, TypeScript, and strict OpenSpec validation; confirm CI configuration targets only the test database.
