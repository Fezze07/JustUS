const crypto = require("crypto");
const { logError, logInfo } = require("../../all_imports");
const {
  DEFAULT_BATCH_SIZE,
  DEFAULT_LEASE_SECONDS,
  DEFAULT_BASE_BACKOFF_MS,
  DEFAULT_MAX_BACKOFF_MS,
  claimOutboxBatch,
  processOutboxJob,
} = require("./notificationOutbox.service");

const DEFAULT_POLL_INTERVAL_MS = 5_000;

let workerTimer = null;
let activeDrainPromise = null;
let workerRunning = false;
let rerunRequested = false;
let currentOptions = {};
let activeWorkerId = buildWorkerId();

function buildWorkerId() {
  return `notif-worker-${process.pid}-${crypto.randomUUID().slice(0, 8)}`;
}

async function safeWorkerLogInfo(event, payload) {
  if (typeof logInfo === "function") {
    await logInfo(event, payload);
  }
}

async function safeWorkerLogError(payload) {
  if (typeof logError === "function") {
    await logError(payload);
  }
}

function summarizeOutcomes(results) {
  return results.reduce(
    (acc, item) => {
      if (item.status === "sent") acc.sent += 1;
      else if (item.status === "retried") acc.retried += 1;
      else if (item.status === "exhausted") acc.exhausted += 1;
      return acc;
    },
    { claimed: results.length, sent: 0, retried: 0, exhausted: 0 }
  );
}

async function runNotificationWorkerOnce(options = {}) {
  const workerId = options.workerId || activeWorkerId;
  const limit = options.batchSize ?? DEFAULT_BATCH_SIZE;
  const leaseSeconds = options.leaseSeconds ?? DEFAULT_LEASE_SECONDS;

  const jobs = await claimOutboxBatch({ workerId, limit, leaseSeconds });
  if (jobs.length === 0) {
    return { claimed: 0, sent: 0, retried: 0, exhausted: 0 };
  }

  const results = [];
  for (const job of jobs) {
    const outcome = await processOutboxJob(job, {
      workerId,
      deliver: options.deliver,
      baseBackoffMs: options.baseBackoffMs ?? DEFAULT_BASE_BACKOFF_MS,
      maxBackoffMs: options.maxBackoffMs ?? DEFAULT_MAX_BACKOFF_MS,
    });
    results.push(outcome);
  }

  return summarizeOutcomes(results);
}

async function drainNotificationOutbox(options = {}) {
  const limit = options.batchSize ?? DEFAULT_BATCH_SIZE;
  const totals = { claimed: 0, sent: 0, retried: 0, exhausted: 0 };

  while (true) {
    if (options.respectRunningState && !workerRunning) break;

    const batch = await runNotificationWorkerOnce(options);
    totals.claimed += batch.claimed;
    totals.sent += batch.sent;
    totals.retried += batch.retried;
    totals.exhausted += batch.exhausted;

    if (batch.claimed < limit) break;
  }

  return totals;
}

function scheduleDrain(options = currentOptions) {
  if (!workerRunning) return null;
  if (activeDrainPromise) {
    rerunRequested = true;
    return activeDrainPromise;
  }

  activeDrainPromise = (async () => {
    try {
      do {
        rerunRequested = false;
        await drainNotificationOutbox({ ...options, respectRunningState: true });
      } while (rerunRequested && workerRunning);
    } catch (error) {
      await safeWorkerLogError({
        event: "notification_worker.tick_failed",
        error: { message: error?.message || String(error), name: error?.name },
      });
    } finally {
      activeDrainPromise = null;
    }
  })();

  return activeDrainPromise;
}

function triggerNotificationWorker() {
  if (!workerRunning) return;
  Promise.resolve().then(() => {
    if (workerRunning) {
      void scheduleDrain(currentOptions);
    }
  });
}

function startNotificationWorker(options = {}) {
  if (workerTimer) {
    clearInterval(workerTimer);
    workerTimer = null;
  }

  const pollIntervalMs = options.pollIntervalMs ?? DEFAULT_POLL_INTERVAL_MS;
  activeWorkerId = options.workerId || buildWorkerId();
  currentOptions = { ...options, workerId: activeWorkerId };
  workerRunning = true;

  workerTimer = setInterval(() => {
    void scheduleDrain(currentOptions);
  }, pollIntervalMs);
  if (typeof workerTimer.unref === "function") {
    workerTimer.unref();
  }

  void safeWorkerLogInfo("notification_worker.started", {
    workerId: activeWorkerId,
    pollIntervalMs,
  });

  return scheduleDrain(currentOptions);
}

async function stopNotificationWorker() {
  workerRunning = false;
  rerunRequested = false;

  if (workerTimer) {
    clearInterval(workerTimer);
    workerTimer = null;
  }

  if (activeDrainPromise) {
    await activeDrainPromise.catch(() => undefined);
  }

  await safeWorkerLogInfo("notification_worker.stopped", {
    workerId: activeWorkerId,
  });
}

function getNotificationWorkerState() {
  return {
    running: workerRunning,
    workerId: activeWorkerId,
    hasTimer: workerTimer !== null,
    inFlight: activeDrainPromise !== null,
  };
}

module.exports = {
  DEFAULT_POLL_INTERVAL_MS,
  runNotificationWorkerOnce,
  drainNotificationOutbox,
  triggerNotificationWorker,
  startNotificationWorker,
  stopNotificationWorker,
  getNotificationWorkerState,
};
