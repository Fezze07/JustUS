jest.mock("@sentry/node", () => ({
  captureCheckIn: jest.fn(),
}));

jest.mock("../core/logger", () => ({
  logError: jest.fn().mockResolvedValue(undefined),
  logInfo: jest.fn(),
}));

const Sentry = require("@sentry/node");
const { JOB_OUTCOMES, runMonitoredJob } = require("../core/jobs/cronMonitor");
const { logError } = require("../core/logger");

const monitorSlug = "retention-old-logs";
const monitorConfig = {
  schedule: { type: "interval", value: 24, unit: "hour" },
  checkinMargin: 5,
  maxRuntime: 10,
  timezone: "UTC",
};

describe("runMonitoredJob", () => {
  let consoleErrorSpy;

  beforeEach(() => {
    consoleErrorSpy = jest.spyOn(console, "error").mockImplementation(() => {});
    Sentry.captureCheckIn.mockReturnValue("check-in-1");
  });

  afterEach(() => {
    consoleErrorSpy.mockRestore();
  });

  function finalCheckIn(overrides = {}) {
    return {
      monitorSlug,
      status: "ok",
      checkInId: "check-in-1",
      duration: expect.any(Number),
      ...overrides,
    };
  }

  test("sends in_progress before the job and ok after a successful outcome", async () => {
    const events = [];
    Sentry.captureCheckIn.mockImplementation((checkIn) => {
      events.push(`check-in:${checkIn.status}`);
      return "check-in-1";
    });
    const job = jest.fn(async () => {
      events.push("job");
      return { outcome: JOB_OUTCOMES.SUCCESS, deleted: 3 };
    });

    const result = await runMonitoredJob({ monitorSlug, job, monitorConfig });

    expect(result).toEqual({ outcome: JOB_OUTCOMES.SUCCESS, deleted: 3 });
    expect(events).toEqual(["check-in:in_progress", "job", "check-in:ok"]);
    expect(Sentry.captureCheckIn).toHaveBeenNthCalledWith(
      1,
      { monitorSlug, status: "in_progress" },
      monitorConfig
    );
    expect(Sentry.captureCheckIn).toHaveBeenNthCalledWith(
      2,
      finalCheckIn(),
      undefined
    );
    expect(Sentry.captureCheckIn.mock.calls[1][0].duration).toBeGreaterThanOrEqual(0);
  });

  test("rethrows a job exception unchanged and sends an error final check-in", async () => {
    const error = new Error("sweep exploded");
    const job = jest.fn(async () => {
      throw error;
    });

    await expect(
      runMonitoredJob({ monitorSlug, job })
    ).rejects.toBe(error);

    expect(Sentry.captureCheckIn).toHaveBeenNthCalledWith(
      1,
      { monitorSlug, status: "in_progress" },
      undefined
    );
    expect(Sentry.captureCheckIn).toHaveBeenNthCalledWith(
      2,
      finalCheckIn({ status: "error" }),
      undefined
    );
    expect(logError).not.toHaveBeenCalled();
  });

  test("reports an explicit failure outcome as error without duplicating logError", async () => {
    const outcome = {
      outcome: JOB_OUTCOMES.FAILURE,
      error: { message: "database down", name: "Error" },
    };
    const job = jest.fn(async () => {
      await logError({ event: "retention.job.failed" });
      return outcome;
    });

    const result = await runMonitoredJob({ monitorSlug, job });

    expect(result).toBe(outcome);
    expect(Sentry.captureCheckIn).toHaveBeenNthCalledWith(
      2,
      finalCheckIn({ status: "error" }),
      undefined
    );
    expect(logError).toHaveBeenCalledTimes(1);
  });

  test("reports a partial failure outcome as error", async () => {
    const outcome = { outcome: JOB_OUTCOMES.PARTIAL_FAILURE, failed: 2 };
    const job = jest.fn(async () => outcome);

    const result = await runMonitoredJob({ monitorSlug, job });

    expect(result).toBe(outcome);
    expect(Sentry.captureCheckIn).toHaveBeenNthCalledWith(
      2,
      finalCheckIn({ status: "error" }),
      undefined
    );
  });

  test("reports a legitimate skip as ok while preserving the skipped outcome", async () => {
    const outcome = { outcome: JOB_OUTCOMES.SKIPPED, reason: "r2_not_configured" };
    const job = jest.fn(async () => outcome);

    const result = await runMonitoredJob({ monitorSlug, job });

    expect(result).toBe(outcome);
    expect(Sentry.captureCheckIn).toHaveBeenNthCalledWith(
      2,
      finalCheckIn({ status: "ok" }),
      undefined
    );
  });

  test("treats a missing or unknown outcome as an error", async () => {
    const job = jest.fn(async () => undefined);

    const result = await runMonitoredJob({ monitorSlug, job });

    expect(result).toBeUndefined();
    expect(Sentry.captureCheckIn).toHaveBeenNthCalledWith(
      2,
      finalCheckIn({ status: "error" }),
      undefined
    );
    expect(consoleErrorSpy).toHaveBeenCalledWith(
      expect.stringContaining("returned no explicit outcome")
    );
  });

  test("runs and completes the job when the initial check-in fails", async () => {
    Sentry.captureCheckIn.mockImplementation(() => {
      throw new Error("sentry unavailable");
    });
    const outcome = { outcome: JOB_OUTCOMES.SUCCESS };
    const job = jest.fn(async () => outcome);

    await expect(
      runMonitoredJob({ monitorSlug, job })
    ).resolves.toBe(outcome);

    expect(job).toHaveBeenCalledTimes(1);
    expect(Sentry.captureCheckIn).toHaveBeenCalledTimes(1);
    expect(consoleErrorSpy).toHaveBeenCalledWith(
      expect.stringContaining("check-in failed")
    );
  });

  test("runs and completes the job when the final check-in fails", async () => {
    Sentry.captureCheckIn
      .mockReturnValueOnce("check-in-1")
      .mockImplementationOnce(() => {
        throw new Error("sentry unavailable");
      });
    const outcome = { outcome: JOB_OUTCOMES.SUCCESS };
    const job = jest.fn(async () => outcome);

    await expect(
      runMonitoredJob({ monitorSlug, job })
    ).resolves.toBe(outcome);

    expect(job).toHaveBeenCalledTimes(1);
    expect(Sentry.captureCheckIn).toHaveBeenCalledTimes(2);
    expect(consoleErrorSpy).toHaveBeenCalledWith(
      expect.stringContaining("check-in failed")
    );
  });

  test("preserves the original job error when the final check-in also fails", async () => {
    const error = new Error("job failed");
    Sentry.captureCheckIn
      .mockReturnValueOnce("check-in-1")
      .mockImplementationOnce(() => {
        throw new Error("sentry unavailable");
      });
    const job = jest.fn(async () => {
      throw error;
    });

    await expect(
      runMonitoredJob({ monitorSlug, job })
    ).rejects.toBe(error);
  });
});
