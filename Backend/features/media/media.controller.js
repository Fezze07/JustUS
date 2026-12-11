const {
  asyncHandler,
  adminSupabase,
  AppError,
  createPresignedUploads,
  registerCompletedUpload,
  getSignedDownloadUrl,
  isPartnershipMember,
} = require("../../all_imports");

const presignUploadsController = asyncHandler(async (req, res) => {
  const result = await createPresignedUploads({
    user: req.user,
    payload: req.body,
  });

  res.json({
    success: true,
    ...result,
  });
});

const completeUploadController = asyncHandler(async (req, res) => {
  const result = await registerCompletedUpload({
    user: req.user,
    payload: req.body,
  });

  res.json(result);
});

const redirectToSignedDownloadController = asyncHandler(async (req, res) => {
  const url = await getSignedDownloadUrl({
    userId: req.user.profileId,
    filename: req.query.filename,
  });
  res.redirect(url);
});

const deleteMediaController = asyncHandler(async (req, res) => {
  const { id } = req.body;
  const userId = req.user.profileId;

  const { data: item, error } = await adminSupabase
    .from("drive_items")
    .select("id, partnership_id, deleted_at")
    .eq("id", id)
    .maybeSingle();

  if (error) {
    throw new AppError({
      errorKey: "DB_READ_001",
      message: "Failed to read drive item",
      details: error,
    });
  }

  if (!item || item.deleted_at) {
    return res.json({ success: true, message: "Drive item already deleted" });
  }

  if (!(await isPartnershipMember(item.partnership_id, userId))) {
    throw new AppError({
      errorKey: "AUTH_FAIL_004",
      message: "Forbidden: no access to this media",
    });
  }

  const { error: deleteError } = await adminSupabase
    .from("drive_items")
    .update({ deleted_at: new Date().toISOString() })
    .eq("id", id)
    .eq("partnership_id", item.partnership_id)
    .is("deleted_at", null);

  if (deleteError) {
    throw new AppError({
      errorKey: "DB_WRITE_001",
      message: "Failed to delete drive item",
      details: deleteError,
    });
  }

  res.json({ success: true, message: "Drive item deleted" });
});

module.exports = {
  presignUploadsController,
  completeUploadController,
  redirectToSignedDownloadController,
  deleteMediaController,
};
