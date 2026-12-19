import { defineConfig } from "drizzle-kit";

const appUrl = process.env.DATABASE_URL;
const migrationUrl = process.env.PROD_DATABASE_URL;

if (process.env.DRIZZLE_ENV !== "production") {
  throw new Error("Expected production migration environment");
}

if (!appUrl || !migrationUrl || appUrl !== migrationUrl) {
  throw new Error("Production database URLs do not match");
}

export default defineConfig({
  dialect: "postgresql",
  out: "./drizzle",
  dbCredentials: {
    url: migrationUrl,
  },
  migrations: {
    schema: "drizzle",
    table: "__drizzle_migrations",
  },
});