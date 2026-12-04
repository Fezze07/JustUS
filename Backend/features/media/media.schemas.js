const { z } = require("zod");

const imageMimeTypes = ["image/jpeg", "image/png", "image/webp", "image/gif"];

const uploadDescriptorSchema = z.object({
  id: z.string().min(1).max(64),
  type: z.enum(["image", "video", "audio", "file"]),
  filename: z.string().min(1).max(255),
  mimeType: z.string().min(3).max(128),
  size: z.number().int().positive(),
});

const presignBatchSchema = z
  .object({
    folder: z.enum(["uploads", "profile"]).optional(),
    uploads: z
      .array(uploadDescriptorSchema)
      .min(1)
      .max(10)
      .refine(
        (uploads) => new Set(uploads.map((upload) => upload.id)).size === uploads.length,
        { message: "upload ids must be unique" }
      ),
  })
  .superRefine((payload, ctx) => {
    if (payload.folder !== "profile") return;
    payload.uploads.forEach((upload, index) => {
      if (upload.type !== "image" || !imageMimeTypes.includes(upload.mimeType)) {
        ctx.addIssue({
          code: z.ZodIssueCode.custom,
          message: "Profile uploads must be supported images",
          path: ["uploads", index],
        });
      }
    });
  });

const completeSchema = z.object({
  kind: z.enum(["drive", "profile"]).default("drive"),
  type: z.enum(["image", "video", "audio", "file"]),
  filename: z.string().min(1).max(512),
  originalName: z.string().min(1).max(255),
  mimeType: z.string().min(3).max(128),
  size: z.number().int().positive(),
  metadata: z.record(z.any()).optional(),
});

const fileQuerySchema = z.object({
  filename: z.string().min(1).max(512),
});

const deleteSchema = z.object({
  id: z.number().int().positive(),
});

module.exports = {
  imageMimeTypes,
  presignBatchSchema,
  completeSchema,
  fileQuerySchema,
  deleteSchema,
};
