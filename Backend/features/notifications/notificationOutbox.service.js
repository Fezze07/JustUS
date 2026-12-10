const {
  adminSupabase,
  assertDbSuccess,
  logError,
  logInfo,
} = require("../../all_imports");

const DEFAULT_MAX_ATTEMPTS = 5;
const DEFAULT_LEASE_SECONDS = 60;
const DEFAULT_BATCH_SIZE = 10;
const DEFAULT_BASE_BACKOFF_MS = 5_000;
const DEFAULT_MAX_BACKOFF_MS = 300_000;

async function safeOutboxLogInfo(event, payload) {
  if (typeof logInfo === "function") {
    await logInfo(event, payload);
  }
}

async function safeOutboxLogError(payload) {
  if (typeof logError === "function") {
    await logError(payload);
  }
}

function computeBackoffMs(
  attempts,
  baseBackoffMs = DEFAULT_BASE_BACKOFF_MS,
  maxBackoffMs = DEFAULT_MAX_BACKOFF_MS
) {
  const attemptIndex = Math.max(0, Number(attempts || 1) - 1);
  return Math.min(maxBackoffMs, baseBackoffMs * (2 ** attemptIndex));
}

function buildOutboxRecord(options) {
  const {
    receiverId,
    senderId = null,
    type = "partner",
    notificationKey,
    payload,
    idempotencyKey = null,
    maxAttempts = DEFAULT_MAX_ATTEMPTS,
    nextAttemptAt = null,
  } = options;

  return {
    receiver_id: receiverId,
    sender_id: senderId,
    type,
    notification_key: notificationKey,
    payload: payload && typeof payload === "object" ? payload : {},
    idempotency_key: idempotencyKey,
    max_attempts: maxAttempts,
    ...(nextAttemptAt ? { next_attempt_at: nextAttemptAt } : {}),
  };
}

async function enqueueNotification(options) {
  const record = buildOutboxRecord(options);

  const result = assertDbSuccess(
    await adminSupabase.rpc("notification_outbox_enqueue", {
      p_receiver_id: record.receiver_id,
      p_sender_id: record.sender_id,
      p_type: record.type,
      p_notification_key: record.notification_key,
      p_payload: record.payload,
      p_idempotency_key: record.idempotency_key,
      p_max_attempts: record.max_attempts,
      p_next_attempt_at: record.next_attempt_at ?? null,
    }),
    "DB_WRITE_001"
  );

  await safeOutboxLogInfo("notification.outbox_enqueued", {
    job_id: result.job?.id ?? null,
    receiver_id: record.receiver_id,
    notification_key: record.notification_key,
    upload_id: record.payload?.uploadId ?? null,
    deduplicated: Boolean(result.deduplicated),
    cooldown: Boolean(result.cooldown),
  });

  return {
    job: result.job ?? null,
    deduplicated: Boolean(result.deduplicated),
    cooldown: Boolean(result.cooldown),
    availableAt: result.available_at ?? null,
  };
}

async function claimOutboxBatch({
  workerId,
  limit = DEFAULT_BATCH_SIZE,
  leaseSeconds = DEFAULT_LEASE_SECONDS,
}) {
  const rows = assertDbSuccess(
    await adminSupabase.rpc("notification_outbox_claim", {
      p_worker_id: workerId,
      p_limit: limit,
      p_lease_seconds: leaseSeconds,
    }),
    "DB_READ_001"
  );

  return Array.isArray(rows) ? rows : [];
}

function classifyDeliveryOutcome(result) {
  const outcomeInput = result || {};
  if (outcomeInput.configured === false) {
    return { retryable: false, outcome: "skipped_unconfigured" };
  }
  if (!outcomeInput.deviceCount) {
    return { retryable: false, outcome: "no_devices" };
  }

  const failed = outcomeInput.failed || 0;
  const removed = outcomeInput.invalidInstallationsRemoved || 0;
  const delivered = outcomeInput.delivered || 0;
  const remainingFailed = Math.max(0, failed - removed);

  if (delivered === 0 && remainingFailed > 0) {
    return {
      retryable: true,
      reason: `FCM delivery failed for ${remainingFailed} device(s)`,
    };
  }

  return { retryable: false, outcome: "sent" };
}

function buildUnlockedPatch(fields) {
  return {
    ...fields,
    locked_at: null,
    locked_until: null,
    locked_by: null,
  };
}

function jobUploadId(job) {
  return job.payload?.uploadId ?? null;
}

async function updateClaimedJob(jobId, workerId, patch) {
  return assertDbSuccess(
    await adminSupabase
      .from("notification_outbox")
      .update(patch)
      .eq("id", jobId)
      .eq("status", "processing")
      .eq("locked_by", workerId)
      .select()
      .maybeSingle(),
    "DB_WRITE_001"
  );
}

async function markJobSent(job, workerId, result = null) {
  const updated = await updateClaimedJob(
    job.id,
    workerId,
    buildUnlockedPatch({
      status: "sent",
      sent_at: new Date().toISOString(),
      last_error: null,
      last_result: result,
    })
  );

  await safeOutboxLogInfo("notification.outbox_sent", {
    job_id: job.id,
    receiver_id: job.receiver_id,
    notification_key: job.notification_key,
    upload_id: jobUploadId(job),
    attempts: job.attempts,
  });

  return updated;
}

async function markJobFailed(
  job,
  workerId,
  {
    errorMessage,
    result = null,
    baseBackoffMs = DEFAULT_BASE_BACKOFF_MS,
    maxBackoffMs = DEFAULT_MAX_BACKOFF_MS,
  } = {}
) {
  const now = Date.now();
  const maxAttempts = Number(job.max_attempts || DEFAULT_MAX_ATTEMPTS);
  const attempts = Number(job.attempts || 1);
  const exhausted = attempts >= maxAttempts;
  const cleanError = String(errorMessage || "Notification delivery failed").slice(0, 1000);

  const patch = exhausted
    ? buildUnlockedPatch({
        status: "exhausted",
        exhausted_at: new Date(now).toISOString(),
        last_error: cleanError,
        last_result: result,
      })
    : buildUnlockedPatch({
        status: "pending",
        next_attempt_at: new Date(
          now + computeBackoffMs(attempts, baseBackoffMs, maxBackoffMs)
        ).toISOString(),
        last_error: cleanError,
        last_result: result,
      });

  const updated = await updateClaimedJob(job.id, workerId, patch);

  if (exhausted) {
    await safeOutboxLogError({
      event: "notification.outbox_exhausted",
      job_id: job.id,
      user_id: job.receiver_id,
      notification_key: job.notification_key,
      upload_id: jobUploadId(job),
      attempts,
      error: { message: cleanError },
    });
  } else {
    await safeOutboxLogInfo("notification.outbox_retry_scheduled", {
      job_id: job.id,
      receiver_id: job.receiver_id,
      notification_key: job.notification_key,
      upload_id: jobUploadId(job),
      attempts,
      next_attempt_at: patch.next_attempt_at,
    });
  }

  return { updated, exhausted };
}

async function handleJobRetryOrExhausted(job, workerId, opts) {
  const { exhausted } = await markJobFailed(job, workerId, opts);
  return exhausted ? "exhausted" : "retried";
}

async function processOutboxJob(job, options) {
  const {
    workerId,
    deliver = require("../../all_imports").sendNotificationToUser,
    baseBackoffMs = DEFAULT_BASE_BACKOFF_MS,
    maxBackoffMs = DEFAULT_MAX_BACKOFF_MS,
  } = options;

  try {
    const result = await deliver({
      userId: job.receiver_id,
      type: job.type || "partner",
      title: job.notification_key,
      data: job.payload || {},
    });

    const outcome = classifyDeliveryOutcome(result);
    if (!outcome.retryable) {
      await markJobSent(job, workerId, result);
      return { status: "sent" };
    }

    const status = await handleJobRetryOrExhausted(job, workerId, {
      errorMessage: outcome.reason,
      result,
      baseBackoffMs,
      maxBackoffMs,
    });
    return { status };
  } catch (error) {
    const status = await handleJobRetryOrExhausted(job, workerId, {
      errorMessage: error.message || "Notification delivery threw",
      baseBackoffMs,
      maxBackoffMs,
    });
    return { status, error };
  }
}

module.exports = {
  DEFAULT_MAX_ATTEMPTS,
  DEFAULT_LEASE_SECONDS,
  DEFAULT_BATCH_SIZE,
  DEFAULT_BASE_BACKOFF_MS,
  DEFAULT_MAX_BACKOFF_MS,
  computeBackoffMs,
  enqueueNotification,
  claimOutboxBatch,
  classifyDeliveryOutcome,
  markJobSent,
  markJobFailed,
  processOutboxJob,
};
