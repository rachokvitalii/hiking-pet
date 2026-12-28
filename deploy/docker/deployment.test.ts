import { spawnSync } from "node:child_process";
import {
  chmodSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";

const projectRoot = process.cwd();
const deployScript = join(projectRoot, "deploy/docker/deploy.sh");
const publishScript = join(projectRoot, "deploy/docker/publish-ecr-images.sh");
const registry = "475369997244.dkr.ecr.eu-north-1.amazonaws.com";
const sha = "a".repeat(40);
const appImage = `${registry}/hiking-pet@sha256:${"a".repeat(64)}`;
const migrationImage = `${registry}/hiking-pet-migrations@sha256:${"b".repeat(64)}`;
const appDigest = `sha256:${"a".repeat(64)}`;
const migrationDigest = `sha256:${"b".repeat(64)}`;

let tempRoot = "";
let binDir = "";
let commandLog = "";
let baseDir = "";

function writeExecutable(path: string, contents: string) {
  writeFileSync(path, contents);
  chmodSync(path, 0o755);
}

function writeRelease(path: string, releaseSha: string, app: string, migration: string, container: string) {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(
    path,
    JSON.stringify({
      commitSha: releaseSha,
      appImage: app,
      migrationImage: migration,
      containerName: container,
    }),
  );
}

function runDeploy(options: {
  extraEnv?: Record<string, string>;
  releaseSha?: string;
  app?: string;
  migration?: string;
  environment?: "production" | "staging";
} = {}) {
  return spawnSync(
    "bash",
    [deployScript, options.releaseSha ?? sha, options.app ?? appImage, options.migration ?? migrationImage, options.environment ?? "production"],
    {
      cwd: projectRoot,
      encoding: "utf8",
      env: {
        ...process.env,
        PATH: `${binDir}:${process.env.PATH ?? ""}`,
        HIKING_PET_DEPLOY_BASE_DIR: baseDir,
        HIKING_PET_STAGING_BASE_DIR: join(tempRoot, "staging"),
        MOCK_COMMAND_LOG: commandLog,
        MOCK_CURL_COUNT: join(tempRoot, "curl-count"),
        ...options.extraEnv,
      },
    },
  );
}

function readCommandLog() {
  if (!existsSync(commandLog)) return [] as string[][];
  return readFileSync(commandLog, "utf8")
    .trim()
    .split("\n")
    .filter(Boolean)
    .map((line) => JSON.parse(line) as string[]);
}

function makeEcrStub() {
  const dockerPath = join(binDir, "docker");
  writeExecutable(
    dockerPath,
    `#!/usr/bin/env node
const fs = require("node:fs");
const args = process.argv.slice(2);
const log = process.env.MOCK_COMMAND_LOG;
if (log) fs.appendFileSync(log, JSON.stringify(["docker", ...args]) + "\\n");
if (args[0] === "login") { process.stdin.resume(); process.stdin.on("end", () => process.exit(0)); }
if (args[0] === "push") {
  const ref = args[1];
  const repository = ref.split("/").at(-1).split(":")[0];
  const tag = ref.slice(ref.lastIndexOf(":") + 1);
  if (repository === "hiking-pet-migrations" && process.env.FAIL_MIGRATION_PUSH === "1") process.exit(23);
  const statePath = process.env.MOCK_ECR_STATE;
  const state = fs.existsSync(statePath) ? JSON.parse(fs.readFileSync(statePath, "utf8")) : {};
  const digest = repository === "hiking-pet" ? "${appDigest}" : "${migrationDigest}";
  state[repository + ":" + tag] = { digest, manifest: JSON.stringify({ repository, digest }) };
  fs.writeFileSync(statePath, JSON.stringify(state));
}
`,
  );

  writeExecutable(
    join(binDir, "aws"),
    `#!/usr/bin/env node
const fs = require("node:fs");
const args = process.argv.slice(2);
const log = process.env.MOCK_COMMAND_LOG;
if (log) fs.appendFileSync(log, JSON.stringify(["aws", ...args]) + "\\n");
if (args[0] !== "ecr") { console.log("stub-token"); process.exit(0); }
const statePath = process.env.MOCK_ECR_STATE;
const state = fs.existsSync(statePath) ? JSON.parse(fs.readFileSync(statePath, "utf8")) : {};
const valueAfter = (key) => args[args.indexOf(key) + 1];
const repository = valueAfter("--repository-name");
if (args[1] === "describe-images") {
  const imageId = valueAfter("--image-ids");
  const tag = imageId.startsWith("imageTag=") ? imageId.slice("imageTag=".length) : "";
  const image = state[repository + ":" + tag];
  if (!image) { console.error("ImageNotFoundException: not found"); process.exit(254); }
  console.log(image.digest);
} else if (args[1] === "batch-get-image") {
  const tag = valueAfter("--image-ids").slice("imageTag=".length);
  const image = state[repository + ":" + tag];
  if (!image) { console.error("ImageNotFoundException: not found"); process.exit(254); }
  console.log(args.includes("imageManifestMediaType") ? "application/vnd.docker.distribution.manifest.v2+json" : image.manifest);
} else if (args[1] === "put-image") {
  const tag = valueAfter("--image-tag");
  const manifest = JSON.parse(valueAfter("--image-manifest"));
  state[repository + ":" + tag] = { digest: manifest.digest, manifest: JSON.stringify(manifest) };
  fs.writeFileSync(statePath, JSON.stringify(state));
} else {
  console.error("Unexpected mocked AWS command: " + args.join(" "));
  process.exit(2);
}
`,
  );
}

beforeEach(() => {
  tempRoot = mkdtempSync(join(tmpdir(), "hiking-pet-deploy-test-"));
  binDir = join(tempRoot, "bin");
  baseDir = join(tempRoot, "app");
  commandLog = join(tempRoot, "commands.jsonl");
  mkdirSync(binDir, { recursive: true });
  mkdirSync(join(baseDir, "shared"), { recursive: true });
  writeFileSync(join(baseDir, "shared/.env.production"), "AUTH_SECRET=test\n");
  mkdirSync(join(tempRoot, "staging/shared"), { recursive: true });
  writeFileSync(join(tempRoot, "staging/shared/.env.staging"), "AUTH_SECRET=staging-test\n");

  writeExecutable(
    join(binDir, "flock"),
    `#!/bin/sh\n[ "\${MOCK_FLOCK_BUSY:-0}" = "1" ] && exit 1\nexit 0\n`,
  );
  writeExecutable(join(binDir, "stat"), "#!/bin/sh\nprintf 'ubuntu:ubuntu:600\\n'\n");
  writeExecutable(join(binDir, "sleep"), "#!/bin/sh\nexit 0\n");
  writeExecutable(
    join(binDir, "curl"),
    `#!/usr/bin/env node
const fs = require("node:fs");
const path = process.env.MOCK_CURL_COUNT;
const count = fs.existsSync(path) ? Number(fs.readFileSync(path, "utf8")) + 1 : 1;
fs.writeFileSync(path, String(count));
process.stdout.write(count <= Number(process.env.MOCK_CURL_FAIL_FIRST ?? "0") ? "503" : "200");
`,
  );
  writeExecutable(
    join(binDir, "docker"),
    `#!/usr/bin/env node
const fs = require("node:fs");
const args = process.argv.slice(2);
fs.appendFileSync(process.env.MOCK_COMMAND_LOG, JSON.stringify(["docker", ...args]) + "\\n");
if (args[0] === "login") {
  process.stdin.resume();
  process.stdin.on("end", () => process.exit(0));
} else if (args[0] === "inspect") {
  console.log("true");
  process.exit(0);
} else if (args[0] === "run" && args.some((arg) => arg.includes("hiking-pet-migrations@sha256:")) && process.env.MOCK_MIGRATION_FAIL === "1") {
  process.exit(23);
} else {
  process.exit(0);
}
`,
  );
  writeExecutable(join(binDir, "aws"), "#!/bin/sh\nprintf 'stub-token\\n'\n");
});

afterEach(() => {
  rmSync(tempRoot, { recursive: true, force: true });
});

describe("Docker deployment scripts", () => {
  it("completes an app/migration publication after the first attempt only pushed the app", () => {
    makeEcrStub();
    const statePath = join(tempRoot, "ecr.json");
    const outputPath = join(tempRoot, "github-output");
    const publish = (tag: string, failMigrationPush: boolean) =>
      spawnSync("bash", [publishScript], {
        cwd: projectRoot,
        encoding: "utf8",
        env: {
          ...process.env,
          PATH: `${binDir}:${process.env.PATH ?? ""}`,
          AWS_ACCOUNT_ID: "475369997244",
          COMMIT_SHA: sha,
          STAGING_TAG: tag,
          GITHUB_OUTPUT: outputPath,
          MOCK_COMMAND_LOG: commandLog,
          MOCK_ECR_STATE: statePath,
          FAIL_MIGRATION_PUSH: failMigrationPush ? "1" : "0",
        },
      });

    const firstAttempt = publish("staging-first", true);
    expect(firstAttempt.status).not.toBe(0);
    expect(existsSync(outputPath)).toBe(false);

    const retry = publish("staging-retry", false);
    expect(retry.status).toBe(0);
    expect(readFileSync(outputPath, "utf8")).toContain(`app_image=${registry}/hiking-pet@${appDigest}`);
    expect(readFileSync(outputPath, "utf8")).toContain(`migration_image=${registry}/hiking-pet-migrations@${migrationDigest}`);
    const state = JSON.parse(readFileSync(statePath, "utf8")) as Record<string, { digest: string }>;
    expect(state[`hiking-pet:${sha}`]?.digest).toBe(appDigest);
    expect(state[`hiking-pet-migrations:${sha}`]?.digest).toBe(migrationDigest);
  });

  it("fails publication without overwriting an immutable SHA tag with a different digest", () => {
    makeEcrStub();
    const statePath = join(tempRoot, "ecr.json");
    writeFileSync(
      statePath,
      JSON.stringify({ [`hiking-pet:${sha}`]: { digest: `sha256:${"c".repeat(64)}` } }),
    );
    const outputPath = join(tempRoot, "github-output");
    const result = spawnSync("bash", [publishScript], {
      cwd: projectRoot,
      encoding: "utf8",
      env: {
        ...process.env,
        PATH: `${binDir}:${process.env.PATH ?? ""}`,
        AWS_ACCOUNT_ID: "475369997244",
        COMMIT_SHA: sha,
        STAGING_TAG: "staging-mismatch",
        GITHUB_OUTPUT: outputPath,
        MOCK_COMMAND_LOG: commandLog,
        MOCK_ECR_STATE: statePath,
      },
    });
    expect(result.status).not.toBe(0);
    expect(result.stderr).toContain("Immutable");
    expect(existsSync(outputPath)).toBe(false);
    const state = JSON.parse(readFileSync(statePath, "utf8")) as Record<string, { digest: string }>;
    expect(state[`hiking-pet:${sha}`]?.digest).toBe(`sha256:${"c".repeat(64)}`);
  });

  it("does not mutate a release when the host lock is busy", () => {
    const result = runDeploy({ extraEnv: { MOCK_FLOCK_BUSY: "1" } });
    expect(result.status).not.toBe(0);
    expect(readCommandLog()).toEqual([]);
  });

  it("returns a healthy active digest idempotently without rerunning migrations", () => {
    writeRelease(join(baseDir, "docker-state/active.json"), sha, appImage, migrationImage, "hiking-pet-active");
    const result = runDeploy();
    expect(result.status, `${result.stdout}\n${result.stderr}`).toBe(0);
    expect(result.stdout).toContain("already active and healthy");
    expect(readCommandLog().some((args) => args[0] === "docker" && args[1] === "run")).toBe(false);
  });

  it("deploys staging with its own state directory, env file, container names, and port", () => {
    const stagingBaseDir = join(tempRoot, "staging");
    const result = runDeploy({ environment: "staging" });
    expect(result.status, `${result.stdout}\n${result.stderr}`).toBe(0);
    expect(existsSync(join(stagingBaseDir, "docker-state/active.json"))).toBe(true);
    expect(existsSync(join(baseDir, "docker-state/active.json"))).toBe(false);
    const calls = readCommandLog();
    const appRun = calls.find((args) => args[0] === "docker" && args[1] === "run" && args.includes("--detach"));
    expect(appRun).toContain("--env-file");
    expect(appRun).toContain(join(stagingBaseDir, "shared/.env.staging"));
    expect(appRun).toContain("127.0.0.1:3001:3000");
    expect(appRun?.some((arg) => arg.includes("hiking-pet-staging-"))).toBe(true);
  });

  it("leaves the active app running when the migration container fails", () => {
    writeRelease(join(baseDir, "docker-state/active.json"), "b".repeat(40), `${registry}/hiking-pet@sha256:${"c".repeat(64)}`, `${registry}/hiking-pet-migrations@sha256:${"d".repeat(64)}`, "hiking-pet-previous");
    const result = runDeploy({ extraEnv: { MOCK_MIGRATION_FAIL: "1" } });
    expect(result.status, `${result.stdout}\n${result.stderr}`).not.toBe(0);
    const calls = readCommandLog();
    expect(calls.some((args) => args[0] === "docker" && args[1] === "run" && args.includes("--rm"))).toBe(true);
    expect(calls.some((args) => args[0] === "docker" && args[1] === "stop")).toBe(false);
    expect(calls.some((args) => args[0] === "docker" && args[1] === "start")).toBe(false);
  });

  it("restarts the previous app and keeps the deployment failed after candidate health failure", () => {
    writeRelease(join(baseDir, "docker-state/active.json"), "b".repeat(40), `${registry}/hiking-pet@sha256:${"c".repeat(64)}`, `${registry}/hiking-pet-migrations@sha256:${"d".repeat(64)}`, "hiking-pet-previous");
    const result = runDeploy({ extraEnv: { MOCK_CURL_FAIL_FIRST: "15" } });
    expect(result.status).not.toBe(0);
    expect(result.stdout).toContain("Automatic Docker rollback succeeded");
    const calls = readCommandLog();
    expect(calls.some((args) => args[0] === "docker" && args[1] === "start" && args[2] === "hiking-pet-previous")).toBe(true);
    expect(existsSync(join(baseDir, "docker-state/previous.json"))).toBe(false);
  });

  it("rolls back a failed staging health check without changing production state", () => {
    const stagingBaseDir = join(tempRoot, "staging");
    const stagingActivePath = join(stagingBaseDir, "docker-state/active.json");
    const stagingPreviousPath = join(stagingBaseDir, "docker-state/previous.json");
    const productionActivePath = join(baseDir, "docker-state/active.json");
    const productionPreviousPath = join(baseDir, "docker-state/previous.json");
    const productionEnvPath = join(baseDir, "shared/.env.production");
    const stagingEnvPath = join(stagingBaseDir, "shared/.env.staging");

    writeRelease(stagingActivePath, "b".repeat(40), `${registry}/hiking-pet@sha256:${"c".repeat(64)}`, `${registry}/hiking-pet-migrations@sha256:${"d".repeat(64)}`, "hiking-pet-staging-previous");
    writeRelease(stagingPreviousPath, "c".repeat(40), `${registry}/hiking-pet@sha256:${"e".repeat(64)}`, `${registry}/hiking-pet-migrations@sha256:${"f".repeat(64)}`, "hiking-pet-staging-older");
    writeRelease(productionActivePath, "d".repeat(40), `${registry}/hiking-pet@sha256:${"1".repeat(64)}`, `${registry}/hiking-pet-migrations@sha256:${"2".repeat(64)}`, "hiking-pet-production-active");
    writeRelease(productionPreviousPath, "e".repeat(40), `${registry}/hiking-pet@sha256:${"3".repeat(64)}`, `${registry}/hiking-pet-migrations@sha256:${"4".repeat(64)}`, "hiking-pet-production-previous");

    const productionActiveBefore = readFileSync(productionActivePath, "utf8");
    const productionPreviousBefore = readFileSync(productionPreviousPath, "utf8");
    const productionEnvBefore = readFileSync(productionEnvPath, "utf8");
    const stagingActiveBefore = readFileSync(stagingActivePath, "utf8");
    const stagingPreviousBefore = readFileSync(stagingPreviousPath, "utf8");
    const stagingEnvBefore = readFileSync(stagingEnvPath, "utf8");

    const result = runDeploy({ environment: "staging", extraEnv: { MOCK_CURL_FAIL_FIRST: "15" } });

    expect(result.status, `${result.stdout}\n${result.stderr}`).not.toBe(0);
    expect(result.stdout).toContain("Automatic Docker rollback succeeded");
    expect(readFileSync(stagingActivePath, "utf8")).toBe(stagingActiveBefore);
    expect(readFileSync(stagingPreviousPath, "utf8")).toBe(stagingPreviousBefore);
    expect(readFileSync(stagingEnvPath, "utf8")).toBe(stagingEnvBefore);
    expect(readFileSync(productionActivePath, "utf8")).toBe(productionActiveBefore);
    expect(readFileSync(productionPreviousPath, "utf8")).toBe(productionPreviousBefore);
    expect(readFileSync(productionEnvPath, "utf8")).toBe(productionEnvBefore);

    const calls = readCommandLog();
    expect(calls.some((args) => args[0] === "docker" && args[1] === "start" && args[2] === "hiking-pet-staging-previous")).toBe(true);
    expect(calls.some((args) => args[0] === "docker" && args[1] === "stop" && args[2] === "hiking-pet-production-active")).toBe(false);
    expect(calls.some((args) => args[0] === "docker" && args[1] === "start" && args[2] === "hiking-pet-production-active")).toBe(false);
  });

  it("keeps the active and previous release images while cleaning the older release", () => {
    const oldActiveApp = `${registry}/hiking-pet@sha256:${"c".repeat(64)}`;
    const oldActiveMigration = `${registry}/hiking-pet-migrations@sha256:${"d".repeat(64)}`;
    const olderApp = `${registry}/hiking-pet@sha256:${"e".repeat(64)}`;
    const olderMigration = `${registry}/hiking-pet-migrations@sha256:${"f".repeat(64)}`;
    writeRelease(join(baseDir, "docker-state/active.json"), "b".repeat(40), oldActiveApp, oldActiveMigration, "hiking-pet-active");
    writeRelease(join(baseDir, "docker-state/previous.json"), "c".repeat(40), olderApp, olderMigration, "hiking-pet-older");

    const result = runDeploy();
    expect(result.status).toBe(0);
    const active = JSON.parse(readFileSync(join(baseDir, "docker-state/active.json"), "utf8")) as { appImage: string; migrationImage: string };
    const previous = JSON.parse(readFileSync(join(baseDir, "docker-state/previous.json"), "utf8")) as { appImage: string; migrationImage: string };
    expect(active.appImage).toBe(appImage);
    expect(active.migrationImage).toBe(migrationImage);
    expect(previous.appImage).toBe(oldActiveApp);
    expect(previous.migrationImage).toBe(oldActiveMigration);

    const removedImages = readCommandLog()
      .filter((args) => args[0] === "docker" && args[1] === "image" && args[2] === "rm")
      .flatMap((args) => args.slice(3));
    expect(removedImages).toEqual([olderApp, olderMigration]);
  });
});
