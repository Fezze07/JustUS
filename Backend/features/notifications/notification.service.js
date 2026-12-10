const {
  getPartnerId,
  getCancellationPartnerId,
  adminSupabase,
  AppError,
  assertDbSuccess,
  logNotification,
} = require("../../all_imports");
const {
  normalizeDataPayload,
  safeLogInfo,
  deliverToBatches,
} = require("./notification.utils");
const { enqueueNotification } = require("./notificationOutbox.service");
const { triggerNotificationWorker } = require("./notificationWorker");

const FCM_DEVICE_TYPES = new Set(["android", "ios", "web"]);
const ANSWER_REMINDER_COOLDOWN_MS = 30 * 60 * 1000;

async function safeLogNotification(record) {
  if (typeof logNotification === "function") {
    await logNotification(record);
  }
}

function isDeliverableDevice(device) {
  const installationId = device?.installation_id;
  if (!installationId) return false;

  const type = device.device_type?.toLowerCase();
  return !type || FCM_DEVICE_TYPES.has(type);
}

async function fetchUserDevices(userId) {
  const rows = assertDbSuccess(
    await adminSupabase
      .from("user_devices")
      .select("id, installation_id, device_type, locale")
      .eq("user_id", userId)
      .eq("notifications_enabled", true)
      .not("installation_id", "is", null),
    "DB_READ_001"
  );

  return rows.filter(isDeliverableDevice);
}

async function deleteInvalidInstallations(userId, fids) {
  const uniqueFids = [...new Set(fids.filter(Boolean))];
  if (uniqueFids.length === 0) return 0;

  assertDbSuccess(
    await adminSupabase
      .from("user_devices")
      .delete()
      .eq("user_id", userId)
      .in("installation_id", uniqueFids),
    "DB_WRITE_001"
  );

  return uniqueFids.length;
}

async function sendNotificationToUser({ userId, type, title, data = {} }) {
  const devices = await fetchUserDevices(userId);
  const fids = [...new Set(devices.map((device) => device.installation_id))];

  if (fids.length === 0) {
    console.warn(`[notify] No devices for userId=${userId} type=${type} — installation id not registered`);
    await safeLogNotification({ user_id: userId, type, status: "no_devices" });
    return {
      success: true,
      delivered: 0,
      failed: 0,
      invalidInstallationsRemoved: 0,
      deviceCount: 0,
    };
  }

  const { delivered, failed, invalidFids, configured } = await deliverToBatches({
    userId,
    type,
    title,
    data,
    devices,
  });

  const invalidInstallationsRemoved = await deleteInvalidInstallations(userId, invalidFids);
  const status = configured
    ? (failed > 0 ? "partial" : "sent")
    : "skipped_firebase_not_configured";

  await safeLogNotification({ user_id: userId, type, status });
  await safeLogInfo("notification.delivery_summary", {
    user_id: userId,
    type,
    upload_id: data?.uploadId ?? null,
    delivered,
    failed,
    invalid_installations_removed: invalidInstallationsRemoved,
  });

  return {
    success: delivered > 0 || (fids.length === 0 && failed === 0),
    delivered,
    failed,
    invalidInstallationsRemoved,
    deviceCount: fids.length,
    configured,
  };
}

async function resolveNotificationTarget(type, body, senderId) {
  if (!senderId) {
    throw new AppError({ errorKey: "AUTH_FAIL_001", message: "Sender profile not found" });
  }

  const partnerId = await getPartnerId(senderId);
  const { notificationKey, params, receiverId } = body;

  if (type === "partner") {
    let resolvedPartnerId = partnerId;
    if (!resolvedPartnerId && notificationKey === "cancellationRequested") {
      resolvedPartnerId = await getCancellationPartnerId(senderId);
    }
    if (!resolvedPartnerId) {
      throw new AppError({ errorKey: "API_VALIDATION_001", message: "Partner not found" });
    }

    return { receiverId: resolvedPartnerId, notificationKey, params };
  }

  if (!receiverId) {
    throw new AppError({ errorKey: "API_VALIDATION_001", message: "Missing receiver ID" });
  }

  if (!partnerId || Number(receiverId) !== Number(partnerId)) {
    throw new AppError({ errorKey: "AUTH_FAIL_004", message: "Receiver not authorized" });
  }

  return { receiverId: partnerId, notificationKey, params };
}

async function getReminderCooldown(senderId) {
  const row = assertDbSuccess(
    await adminSupabase
      .from("notification_outbox")
      .select("created_at")
      .eq("sender_id", senderId)
      .eq("notification_key", "answerReminder")
      .order("created_at", { ascending: false })
      .limit(1)
      .maybeSingle(),
    "DB_READ_001"
  );

  if (!row) return { availableAt: null };

  const availableAtMs =
    new Date(row.created_at).getTime() + ANSWER_REMINDER_COOLDOWN_MS;

  return {
    availableAt:
      availableAtMs > Date.now() ? new Date(availableAtMs).toISOString() : null,
  };
}

async function dispatchNotification({ type, senderId, payload, idempotencyKey = null }) {
  const target = await resolveNotificationTarget(type, payload, senderId);
  const { job, deduplicated, cooldown, availableAt } = await enqueueNotification({
    receiverId: target.receiverId,
    senderId,
    type,
    notificationKey: target.notificationKey,
    payload: {
      senderId,
      notificationKey: target.notificationKey,
      ...(target.params && { params: target.params }),
    },
    idempotencyKey,
  });

  if (cooldown) {
    return {
      queued: false,
      deduplicated,
      jobId: null,
      status: null,
      availableAt,
      cooldown: true,
    };
  }

  if (!deduplicated) {
    triggerNotificationWorker();
  }

  return {
    queued: true,
    deduplicated,
    jobId: job?.id ?? null,
    status: job?.status ?? null,
    ...(availableAt ? { availableAt } : {}),
  };
}

module.exports = {
  dispatchNotification,
  getReminderCooldown,
  resolveNotificationTarget,
  sendNotificationToUser,
  fetchUserDevices,
  deleteInvalidInstallations,
  normalizeDataPayload,
};
