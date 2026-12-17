// sentry.js — Crash reporting, isolated from index.js so the entry point stays
// readable and the init order (before Express is required) stays explicit.
//
// Usage: initSentry() at the top of index.js, then setupSentryErrorHandler(app)
// in createApp() after the routes and before the app's own errorHandler.

const Sentry = require("@sentry/node");
const { env } = require("../all_imports");

const CLOSE_TIMEOUT_MS = 2_000;

// Replaced defaults:
// - Express: its channel hook captures at throw time, which would duplicate the
//   explicit error middleware and cannot be exercised by Jest.
// - RequestData: request body/headers/cookies/query must never leave the process.
// - OnUnhandledRejection: the warning-only default keeps a broken process alive.
function buildIntegrations(defaults) {
  return [
    ...defaults.filter(
      ({ name }) => !["Express", "RequestData", "OnUnhandledRejection"].includes(name)
    ),
    Sentry.requestDataIntegration({
      include: { data: false, cookies: false, headers: false, ip: false, query_string: false },
    }),
    Sentry.onUnhandledRejectionIntegration({ mode: "strict" }),
  ];
}

/**
 * Starts Sentry when SENTRY_BACKEND_DSN is configured. Never throws: a missing
 * DSN or an SDK failure must not block server startup.
 * Overrides are for tests only.
 * @param {object} [overrides] - Extra Sentry options (tests).
 */
function initSentry(overrides = {}) {
  const dsn = env.sentryBackendDsn;

  if (!dsn) {
    console.warn("[sentry] SENTRY_BACKEND_DSN not set; error reporting disabled.");
    return;
  }

  try {
    Sentry.init({
      dsn,
      environment: env.nodeEnv,
      ...(env.sentryRelease ? { release: env.sentryRelease } : {}),
      sendDefaultPii: false,
      dataCollection: {
        userInfo: false,
        cookies: false,
        httpHeaders: { request: false, response: false },
        urlQueryParams: false,
        httpBodies: [],
        stackFrameVariables: false,
      },
      integrations: buildIntegrations,
      ...overrides,
    });
  } catch (error) {
    console.error(`[sentry] init failed: ${error?.message ?? error}`);
  }
}

/**
 * Captures thrown 5xx errors once. Must be registered after every route and
 * before the app's errorHandler. No-op when Sentry is disabled.
 * @param {import('express').Express} app - The Express app.
 */
function setupSentryErrorHandler(app) {
  if (!Sentry.isInitialized()) return;
  Sentry.setupExpressErrorHandler(app);
}

/**
 * Flushes pending events. Used during graceful shutdown; never rejects.
 * @returns {Promise<void>}
 */
async function closeSentry() {
  try {
    await Sentry.close(CLOSE_TIMEOUT_MS);
  } catch (error) {
    console.error(`[sentry] close failed: ${error?.message ?? error}`);
  }
}

module.exports = {
  initSentry,
  setupSentryErrorHandler,
  closeSentry,
};
