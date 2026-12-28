## Context

See proposal.md for motivation. The workflow has separate PR and master-push events. `publish` currently depends on both `check` and `build-images`, while the publish script already builds and pushes production images for the master commit.

## Goals / Non-Goals

**Goals:**
- Run source checks, integration tests, and disposable image smoke builds as PR validation.
- Keep production publish and deploy jobs running on master pushes.

**Non-Goals:**
- Change the repository ruleset or required check selection through the GitHub API.
- Reuse PR-built local Docker images for production publishing.
- Change production image build, deployment, or rollback behavior.

## Decisions

- Limit `check` and `build-images` to `pull_request` events. `integration` already runs only for non-draft PRs; keep that behavior.
- Keep `build-images` dependent on `check` and `integration` and preserve the draft-PR path where integration is skipped. Its job name remains unchanged so the existing required check remains valid.
- Remove `check` and `build-images` from `publish.needs`. The job runs only on a push to master and performs its own production build in `publish-ecr-images.sh`; depending on PR-only jobs would skip publishing after merge.
- Leave `deploy` dependent on `publish`, preserving the existing production sequence.
- Alternative considered: keep a master-push check for the merge commit. This repeats work after the PR gate. The ruleset is expected to require the PR checks and prevent direct pushes; no GitHub policy is changed by this repository edit.

## Risks / Trade-offs

- [A master push without a gated PR would no longer run source checks before publishing] → The ruleset must require a PR and successful `check`, `integration`, and `build-images` checks, with bypass disabled as intended. Confirm that policy in GitHub after the workflow change.
- [The production publish job still builds images after merge] → This is needed to publish immutable production image digests for the exact master commit; the change removes only the extra CI smoke build.
- [A required-check job name change could block merges] → Keep job IDs unchanged and confirm the checks remain selectable/present on a PR.

## Migration Plan

1. Update `.github/workflows/ci.yaml` so `check` and `build-images` are PR-only and `publish` no longer depends on them.
2. Validate workflow syntax and inspect the resulting job conditions and dependency graph.
3. Open a PR and confirm `check`, `integration`, and `build-images` run and pass; confirm the existing ruleset still requires them.
4. After merge, confirm `publish` and `deploy` run while `check`, `integration`, and `build-images` are skipped.

Rollback: revert the workflow commit to restore master-push checks and CI image smoke builds.
