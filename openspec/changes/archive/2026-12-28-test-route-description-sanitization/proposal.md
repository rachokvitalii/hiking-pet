## Why

Route descriptions accept rich HTML and can include uploaded images, so regressions in sanitization could expose users to unsafe markup or unwanted image sources. Automated tests will protect the existing sanitization behavior during future changes.

## What Changes

- Add unit tests for route description HTML sanitization, allowed links and image sources, and description image URL extraction/removal.
- Add a local test command and run the unit tests in the existing CI check job.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

None. This change adds regression coverage and test tooling without changing application behavior.

## Impact

- `src/lib/sanitize-route-html.ts` behavior will be covered by tests.
- Add a unit test runner and test scripts/configuration.
- `.github/workflows/ci.yaml` will run the tests on pull requests and pushes.
