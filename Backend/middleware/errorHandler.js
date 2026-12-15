// =============================================================================
// errorHandler.js — Global Express error handler middleware
//
// Response format (always):
//   { success: false, error: { code, message } }
//
// With ENABLE_ERROR_DETAILS=true also adds:
//   error.details — extra context
//   error.stack   — stack trace
//
// Sentry's error middleware (registered in app.js just before this handler)
// reports every thrown 5xx exactly once; 4xx are treated as client errors.
// Do not capture here or it doubles.
// =============================================================================

const { AppError, logAppError, sanitizePayload } = require("../all_imports");
const { requestSignal } = require("../core/infra/requestSignal");

const ENABLE_ERROR_DETAILS = process.env.ENABLE_ERROR_DETAILS === "true";

const BODY_PARSER_ERROR_CODES = new Map([
  ["entity.parse.failed", "API_VALIDATION_001"],
  ["entity.too.large", "API_VALIDATION_016"],
]);

async function errorHandler(err, req, res, _next) {
  const appError = toAppError(err);

  // A timed-out request has already been answered and logged; a late error from
  // a controller that catches manually must not log or respond again.
  if (req.timedOut && appError.code !== AppError.CODES.API_TIMEOUT_001.code) return;

  // Respond before awaiting the log: a controller finishing during the await
  // must not win the race and answer a request that already timed out.
  if (!res.headersSent && !res.writableEnded && !res.destroyed) {
    const body = buildErrorResponse(appError, req.requestId);
    res.status(appError.status).json(body);
  }

  // Error logging must not inherit the request's aborted signal, or a timeout
  // would abort its own log write.
  await requestSignal.exit(() => recordErrorLog(appError, req));
}

/**
 * Converts any thrown value into an AppError.
 * @param {unknown} err - The thrown value.
 * @returns {AppError} The formatted error.
 */
function toAppError(err) {
  if (err instanceof AppError) return err;
  if (BODY_PARSER_ERROR_CODES.has(err?.type)) {
    return AppError.from(err, BODY_PARSER_ERROR_CODES.get(err.type));
  }
  const errorKey = err.name === "TimeoutError" || err.message?.toLowerCase().includes("timeout")
    ? "SYS_TIMEOUT_001"
    : "SYS_FAIL_001";
  return AppError.from(err, errorKey);
}

/**
 * Registra l'errore nel sistema di logging.
 * @param {AppError} appError - L'errore formattato.
 * @param {import('express').Request} req - La richiesta Express.
 */
async function recordErrorLog(appError, req) {
  await logAppError({
    request_id: req.requestId ?? null,
    code: appError.code,
    message: appError.message,
    user_id: req.user?.profileId ?? null,
    method: req.method,
    path: req.originalUrl,
    device_id: req.deviceId ?? null,
    payload: ENABLE_ERROR_DETAILS ? sanitizePayload(req.body) : undefined,
    stack: ENABLE_ERROR_DETAILS ? appError.stack : undefined,
    severity: appError.severity,
    ip_address: req.ip ?? null,
  });
}

/**
 * Costruisce il corpo della risposta di errore in base a ENABLE_ERROR_DETAILS.
 * @param {AppError} appError - L'errore formattato.
 * @param {string} requestId - L'ID della richiesta per correlazione.
 * @returns {object} Il corpo della risposta JSON.
 */
function buildErrorResponse(appError, requestId) {
  const genericMessage = Object.values(AppError.CODES).find(c => c.code === appError.code)?.message
    || AppError.CODES.SYS_FAIL_001.message;

  const errorBody = {
    code: appError.code,
    message: ENABLE_ERROR_DETAILS ? appError.message : genericMessage,
  };

  if (ENABLE_ERROR_DETAILS) {
    if (appError.details) errorBody.details = appError.details;
    if (appError.stack) errorBody.stack = appError.stack;
  }

  return {
    success: false,
    request_id: requestId ?? null,
    error: errorBody,
  };
}

module.exports = errorHandler;
