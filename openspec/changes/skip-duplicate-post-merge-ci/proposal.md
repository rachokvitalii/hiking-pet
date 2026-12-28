## Why

Successful PR checks and Docker smoke builds are repeated after a merge to `master`, consuming GitHub Actions time without adding a new merge gate. Keep those validations on the PR and let the post-merge workflow focus on publishing and deploying the production images.

## What Changes

- Run `check`, `integration`, and the CI-only `build-images` job for pull requests only.
- Keep `publish` and `deploy` on pushes to `master`; `publish` will continue building and pushing production images.
- Keep the three PR jobs as required status checks in the repository ruleset.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

None. This changes CI execution and resource use, not product behavior.

## Impact

- `.github/workflows/ci.yaml`: workflow event conditions and job dependencies.
- GitHub Actions: avoids repeating checks and CI Docker smoke builds after merge; production image publishing still builds images on `master`.
- No application code, API, database, or dependency changes.
