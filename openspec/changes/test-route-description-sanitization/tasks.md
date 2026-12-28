## 1. Test tooling

- [x] 1.1 Add Vitest configuration and a local test script compatible with the existing TypeScript aliases and server-only module.
- [x] 1.2 Add unit tests for allowed markup, unsafe markup/attributes, link handling, and Blob image source filtering.
- [x] 1.3 Add unit tests for image URL extraction, deduplication, and removed-image detection.

## 2. Continuous integration

- [x] 2.1 Run the unit test command in the existing CI check job.
- [x] 2.2 Confirm unit tests, lint, and TypeScript checks pass locally; confirm CI is configured to run the test suite.
- [ ] 2.3 Confirm the hosted GitHub Actions run passes on a pull request.
