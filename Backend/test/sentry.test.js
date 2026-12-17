// Pins the backend Sentry contract:
// - the DSN comes from SENTRY_BACKEND_DSN (never the real project in tests)
// - the error middleware is registered in the real app after routes and before
//   the app's errorHandler, reporting a thrown 5xx once and skipping 4xx
// - no request body, headers, cookies or query reaches Sentry
// - an unhandled rejection still exits the process (child-process check)

// Must be set before config/env.js is first required.
process.env.SENTRY_BACKEND_DSN = "https://public@example.com/1";

const path = require("path");
const { execFileSync, spawn } = require("child_process");

const REPO_ROOT = path.join(__dirname, "..", "..");
const HEAD_SHA = execFileSync("git", ["rev-parse", "HEAD"], {
  cwd: REPO_ROOT,
  encoding: "utf8",
}).trim();

const express = require("express");
const request = require("supertest");
const Sentry = require("@sentry/node");

const { AppError } = require("../core/errors/AppError");
const { asyncHandler } = require("../utils/misc/controllerUtils");
const {
  initSentry,
  setupSentryErrorHandler,
  closeSentry,
} = require("../core/sentry");
const { createApp } = require("../app");

const events = [];

// Mirrors createApp(): routes, Sentry middleware, then the app error handler.
function buildApp() {
  const app = express();
  app.use(express.json());
  app.post(
    "/boom",
    asyncHandler(async () => {
      throw new AppError({ errorKey: "DB_WRITE_001", message: "database down" });
    })
  );
  app.get(
    "/expected",
    asyncHandler(async () => {
      throw new AppError({ errorKey: "API_VALIDATION_001", message: "bad input" });
    })
  );
  setupSentryErrorHandler(app);
  app.use((err, _req, res, _next) => {
    res.status(err.status ?? 500).json({ success: false, code: err.code });
  });
  return app;
}

// Sentry's event pipeline finishes on a later tick; give it one turn to run.
function settle() {
  return new Promise((resolve) => setTimeout(resolve, 250));
}

function runChild(source) {
  return new Promise((resolve) => {
    const child = spawn(process.execPath, ["-e", source], {
      cwd: path.join(__dirname, ".."),
      env: process.env,
    });
    let stdout = "";
    let stderr = "";
    child.stdout.on("data", (chunk) => (stdout += chunk));
    child.stderr.on("data", (chunk) => (stderr += chunk));
    const timer = setTimeout(() => child.kill("SIGKILL"), 10_000);
    child.on("close", (code) => {
      clearTimeout(timer);
      resolve({ code, stdout, stderr });
    });
  });
}

beforeAll(() => {
  initSentry({
    beforeSend(event) {
      events.push(event);
      return null; // never send to the real project from tests
    },
  });
});

afterAll(async () => {
  await closeSentry();
});

test("initializes from the configured DSN with PII and request data disabled", () => {
  const options = Sentry.getClient().getOptions();

  expect(options.dsn).toBe(process.env.SENTRY_BACKEND_DSN);
  expect(options.release).toBe(`justus-backend@${HEAD_SHA}`);
  expect(options.environment).toBe("test");
  expect(options.sendDefaultPii).toBe(false);
  expect(options.dataCollection).toMatchObject({
    userInfo: false,
    cookies: false,
    urlQueryParams: false,
    stackFrameVariables: false,
    httpHeaders: { request: false, response: false },
  });
  expect(options.dataCollection.httpBodies).toEqual([]);

  const names = options.integrations.map((integration) => integration.name);
  expect(names).not.toContain("Express"); // explicit middleware is the only capture point
  expect(names.filter((name) => name === "OnUnhandledRejection")).toHaveLength(1);
  expect(names.filter((name) => name === "RequestData")).toHaveLength(1);
});

test("registers the Sentry error middleware after routes and before errorHandler", () => {
  const stack = createApp().router.stack.map(
    (layer) => layer.handle?.name ?? layer.name
  );

  expect(stack.slice(-3)).toEqual([
    "sentryRequestMiddleware",
    "sentryErrorMiddleware",
    "errorHandler",
  ]);
});

test("reports a thrown 5xx once and keeps the app response", async () => {
  const res = await request(buildApp())
    .post("/boom?token=query-secret")
    .set("Authorization", "Bearer super-secret")
    .set("Cookie", "session=secret-cookie")
    .set("X-Signature", "secret-signature")
    .send({ password: "secret-body", note: "private" });
  await settle();

  expect(res.status).toBe(500);
  expect(res.body).toEqual({ success: false, code: "DB-WRITE-001" });
  expect(events).toHaveLength(1);

  const sent = events[0].request;
  expect(sent.headers).toBeUndefined();
  expect(sent.cookies).toBeUndefined();
  expect(sent.data).toBeUndefined();
  expect(sent.query_string).toBeUndefined();
  expect(sent.url).not.toContain("query-secret");
  expect(events[0].user).toBeUndefined();
});

test("does not report a 4xx error", async () => {
  const res = await request(buildApp()).get("/expected");
  await settle();

  expect(res.status).toBe(400);
  expect(events).toHaveLength(1);
});

test("an unhandled rejection still exits the process", async () => {
  const result = await runChild(`
    const { initSentry } = require("./core/sentry");
    initSentry({ beforeSend: () => null });
    console.log("initialized");
    Promise.reject(new Error("unhandled-rejection-child"));
  `);

  expect(result.stdout).toContain("initialized");
  expect(result.code).toBe(1);
  expect(result.stderr).toContain("unhandled-rejection-child");
}, 15_000);

test("a missing DSN disables reporting without failing startup", async () => {
  const result = await runChild(`
    process.env.SENTRY_BACKEND_DSN = "";
    const { initSentry } = require("./core/sentry");
    initSentry();
    console.log("started");
  `);

  expect(result.code).toBe(0);
  expect(result.stdout).toContain("started");
  expect(result.stderr).toContain("SENTRY_BACKEND_DSN not set");
}, 15_000);

test("release comes from the checked-out commit, not GITHUB_SHA", async () => {
  const result = await runChild(`
    process.env.GITHUB_SHA = "0123456789abcdef0123456789abcdef01234567";
    const Sentry = require("@sentry/node");
    const { initSentry } = require("./core/sentry");
    initSentry({ beforeSend: () => null });
    const release = Sentry.getClient().getOptions().release;
    console.log("release:" + (release || "unset"));
  `);

  expect(result.code).toBe(0);
  expect(result.stdout).toContain(`release:justus-backend@${HEAD_SHA}`);
}, 15_000);

test("no git commit omits release tagging and ignores GITHUB_SHA", async () => {
  const result = await runChild(`
    process.env.GITHUB_SHA = "0123456789abcdef0123456789abcdef01234567";
    process.env.PATH = "";
    const Sentry = require("@sentry/node");
    const { initSentry } = require("./core/sentry");
    initSentry({ beforeSend: () => null });
    const release = Sentry.getClient().getOptions().release;
    console.log("release:" + (release || "unset"));
  `);

  expect(result.code).toBe(0);
  expect(result.stdout).toContain("release:unset");
}, 15_000);

test("a Sentry initialization failure does not prevent startup", async () => {
  const result = await runChild(`
    const Sentry = require("@sentry/node");
    Sentry.init = () => {
      throw new Error("sdk boom");
    };
    const { initSentry } = require("./core/sentry");
    initSentry();
    console.log("started");
  `);

  expect(result.code).toBe(0);
  expect(result.stdout).toContain("started");
  expect(result.stderr).toContain("[sentry] init failed: sdk boom");
}, 15_000);
