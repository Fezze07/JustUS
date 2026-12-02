const { asyncHandler, dispatchNotification } = require("../../all_imports");

const sendNotificationController = asyncHandler(async (req, res) => {
  const result = await dispatchNotification({
    type: req.params.type || "partner",
    senderId: req.user.profileId,
    payload: req.body,
  });

  res.status(202).json({
    success: true,
    queued: result.queued ?? true,
    deduplicated: result.deduplicated ?? false,
    jobId: result.jobId ?? null,
    status: result.status ?? "pending",
  });
});

module.exports = { sendNotificationController };
