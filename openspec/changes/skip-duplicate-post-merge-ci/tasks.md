## 1. Workflow Changes

- [x] 1.1 Restrict `check` and `build-images` to pull requests and remove their dependency from master-push `publish`; verify the workflow diff preserves the PR status check IDs and production job path
- [x] 1.2 Validate the OpenSpec change and inspect the workflow conditions/dependencies for PR and master-push events

## 2. GitHub Verification

- [ ] 2.1 Confirm PR checks `check`, `integration`, and `build-images` remain required in the master ruleset and pass on the implementation PR
- [ ] 2.2 After merge, confirm `publish` and `deploy` run while the PR-only jobs are skipped
