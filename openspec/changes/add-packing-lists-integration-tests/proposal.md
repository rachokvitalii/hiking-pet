## Why

Packing list procedures combine authentication context, ownership filters, Drizzle queries, and PostgreSQL constraints. Unit tests cannot prove that these parts work together or prevent one user from reading or changing another user's list.

## What Changes

- Add integration coverage for the `packingListsRouter` against an isolated PostgreSQL test database.
- Run the integration suite locally and in GitHub Actions without using production data or credentials.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

None. The change adds regression tests for existing behavior and does not change application behavior.

## Impact

- `src/server/api/routers/packing-lists.ts` and its Drizzle/PostgreSQL behavior.
- Vitest configuration and package scripts.
- GitHub Actions test job and its isolated PostgreSQL service.
