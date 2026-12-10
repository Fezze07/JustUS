const {
  asyncHandler,
  dispatchNotification,
  getReminderCooldown,
  AppError,
} = require("../../all_imports");

const SEC_BLOCK = AppError.CODES.SEC_BLOCK_001;

function retryAfterSecondsFor(availableAt) {
  // `availableAt` is the database-derived end of the cooldown. The `|| 1`
  // covers a missing/unparsable timestamp without ever advertising 0.
  return Math.max(
    1,
    Math.ceil((new Date(availableAt).getTime() - Date.now()) / 1000) || 1,
  );
}

function sendCooldownResponse(req, res, result) {
  const availableAt = result.availableAt ?? null;
  const retryAfterSeconds = retryAfterSecondsFor(availableAt);
  res.set("Retry-After", String(retryAfterSeconds));
  return res.status(429).json({
    success: false,
    request_id: req.requestId ?? null,
    error: {
      code: SEC_BLOCK.code,
      message: SEC_BLOCK.message,
      details: { availableAt, retryAfterSeconds },
    },
  });
}

function buildSuccessBody(req, result) {
  const body = {
    success: true,
    queued: result.queued ?? true,
    deduplicated: result.deduplicated ?? false,
    jobId: result.jobId ?? null,
    status: result.status ?? "pending",
  };

  if (req.body?.notificationKey === "answerReminder" && result.availableAt) {
    body.reminderAvailableAt = result.availableAt;
  }

  return body;
}

const sendNotificationController = asyncHandler(async (req, res) => {
  const result = await dispatchNotification({
    type: req.params.type || "partner",
    senderId: req.user.profileId,
    payload: req.body,
  });

  if (result.cooldown) return sendCooldownResponse(req, res, result);

  res.status(202).json(buildSuccessBody(req, result));
});

const getReminderCooldownController = asyncHandler(async (req, res) => {
  const { availableAt } = await getReminderCooldown(req.user.profileId);
  res.json({ success: true, availableAt });
});

module.exports = { sendNotificationController, getReminderCooldownController };
