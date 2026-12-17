const Sentry = require("@sentry/node");
const { AppError } = require("../../all_imports");

const JOB_OUTCOMES = Object.freeze({
  SUCCESS: "success",
  FAILURE: "failure",
  PARTIAL_FAILURE: "partial_failure",
  SKIPPED: "skipped",
});

const FINAL_CHECK_IN_STATUS = Object.freeze({
  [JOB_OUTCOMES.SUCCESS]: "ok",
  [JOB_OUTCOMES.FAILURE]: "error",
  [JOB_OUTCOMES.PARTIAL_FAILURE]: "error",
  [JOB_OUTCOMES.SKIPPED]: "ok",
});

function captureCheckInSafely(checkIn, monitorConfig) {
  try {
    return Sentry.captureCheckIn(checkIn, monitorConfig);
  } catch (error) {
    console.error(
      `[cron] check-in failed for ${checkIn.monitorSlug} (${checkIn.status}): ${error?.message ?? error}`
    );
    return null;
  }
}

function finalStatusFor(monitorSlug, result) {
  const outcome = result && typeof result === "object" ? result.outcome : undefined;
  if (Object.prototype.hasOwnProperty.call(FINAL_CHECK_IN_STATUS, outcome)) {
    return FINAL_CHECK_IN_STATUS[outcome];
  }
  console.error(`[cron] ${monitorSlug} returned no explicit outcome; reporting error`);
  return "error";
}

async function runMonitoredJob({ monitorSlug, job, monitorConfig } = {}) {
  if (typeof monitorSlug !== "string" || !monitorSlug || typeof job !== "function") {
    throw new AppError({
      errorKey: "SYS_FAIL_001",
      message: "runMonitoredJob requires a monitorSlug and a job function",
    });
  }

  const checkInId = captureCheckInSafely(
    { monitorSlug, status: "in_progress" },
    monitorConfig
  );
  const startedAt = Date.now();
  let finalStatus = "error";

  try {
    const result = await job();
    finalStatus = finalStatusFor(monitorSlug, result);
    return result;
  } finally {
    if (checkInId !== null) {
      captureCheckInSafely({
        monitorSlug,
        status: finalStatus,
        checkInId,
        duration: Math.max(0, (Date.now() - startedAt) / 1000),
      });
    }
  }
}

module.exports = { JOB_OUTCOMES, runMonitoredJob };
