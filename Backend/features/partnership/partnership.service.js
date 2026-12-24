const { adminSupabase, AppError, getPartnershipById, isPartnershipParticipant } = require("../../all_imports");
const { sendNotificationToUser } = require("../notifications/notification.service");
const { deleteObjectsByPrefix } = require("../media/r2.service");

async function deletePartnershipMedia(partnershipId) {
  if (!partnershipId) return;
  const prefix = `uploads/${partnershipId}/`;
  try {
    await deleteObjectsByPrefix(prefix);
  } catch (err) {
    console.error("[partnership] Failed to delete media for partnership", partnershipId, err?.message || err);
  }
}

function throwCancelAcceptError(rpcErr) {
  const msg = (rpcErr.message || "").toLowerCase();
  if (msg.includes("api-validation-014")) throw new AppError({ errorKey: "API_VALIDATION_014" });
  if (msg.includes("api-validation-012")) throw new AppError({ errorKey: "API_VALIDATION_012" });
  throw rpcErr;
}

async function notifyCancellationAccepted(requesterId) {
  if (!requesterId) return;
  try {
    await sendNotificationToUser({
      userId: requesterId,
      type: "partner",
      title: "cancellationAccepted",
      body: "cancellationAccepted",
    });
  } catch (e) {
    console.error("[partnership] Failed to send cancellationAccepted notification", e?.message || e);
  }
}

async function acceptPartnershipCancellation({ partnershipId, actorId }) {
  const row = await getPartnershipById(partnershipId);

  if (!row) throw new AppError({ errorKey: "API_VALIDATION_012" });

  if (row.status !== "cancelled") throw new AppError({ errorKey: "API_VALIDATION_012" });
  if (!isPartnershipParticipant(row, actorId)) throw new AppError({ errorKey: "API_VALIDATION_012" });
  if (row.cancel_requested_by === actorId) throw new AppError({ errorKey: "API_VALIDATION_012" });
  if (row.cancel_expires_at && new Date(row.cancel_expires_at) <= new Date()) {
    try {
      await adminSupabase.rpc("partnership_expire_cancellations");
    } catch (err) {
      // Best-effort expiry; the request is rejected either way.
      console.error("[partnership] Failed to expire cancellation", err?.message || err);
    }
    throw new AppError({ errorKey: "API_VALIDATION_014" });
  }

  const requesterId = row.cancel_requested_by;

  const { error: rpcErr } = await adminSupabase.rpc("partnership_cancel_accept", {
    p_partnership_id: partnershipId,
    p_actor_id: actorId,
  });
  if (rpcErr) throwCancelAcceptError(rpcErr);

  await deletePartnershipMedia(partnershipId);
  await notifyCancellationAccepted(requesterId);

  return { success: true };
}

module.exports = { acceptPartnershipCancellation, deletePartnershipMedia };
