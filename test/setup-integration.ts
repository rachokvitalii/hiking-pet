const testDatabaseUrl = process.env.TEST_DATABASE_URL;

if (!testDatabaseUrl) {
  throw new Error(
    "TEST_DATABASE_URL is required to run integration tests against a disposable database.",
  );
}

const parsedTestDatabaseUrl = new URL(testDatabaseUrl);
const databaseName = parsedTestDatabaseUrl.pathname.slice(1);

if (
  !["localhost", "127.0.0.1", "::1"].includes(parsedTestDatabaseUrl.hostname) ||
  !databaseName.endsWith("_test")
) {
  throw new Error(
    "Integration tests require a local PostgreSQL database with a name ending in _test.",
  );
}

process.env.DATABASE_URL = testDatabaseUrl;
