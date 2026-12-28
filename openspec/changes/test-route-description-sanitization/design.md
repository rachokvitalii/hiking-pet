## Context

Route descriptions are sanitized before persistence and again when rendered. The sanitizer uses `sanitize-html`, restricts tags and attributes, limits link schemes, adds safe link attributes, and accepts image sources only from the configured Vercel Blob public host family. Image URL extraction and comparison helpers are also used to remove unused files.

There is no current automated unit test runner. These tests should run without a database, browser, network access, or application secrets.

## Goals / Non-Goals

**Goals:**
- Protect the existing route description sanitization contract with focused unit tests.
- Make the tests runnable locally and in the existing CI check job.

**Non-Goals:**
- Change the sanitizer's production behavior.
- Test actual Vercel Blob availability or file contents.
- Add browser-level or database integration tests.

## Decisions

- Use Vitest for focused TypeScript unit tests.
- Test public helper behavior: allowed markup preservation, unsafe markup and attributes removal, link normalization, image source filtering, URL extraction/deduplication, and removed-image detection.
- Keep `server-only` semantics intact in production and configure the test runner to load the module in its server condition.
- Run the test command in the existing `check` CI job after the current lint and TypeScript checks.

## Risks / Trade-offs

- Tests assert sanitizer output and can become sensitive to harmless output formatting changes. Assertions should focus on meaningful HTML behavior and security attributes.
- The unit tests do not prove that a Blob URL resolves to a valid image; they verify only the URL policy and HTML transformation.

## Migration Plan

No data or application migration is required. Install the test runner, add tests and scripts, and add the test command to CI.

## Open Questions

None.
