const path = require("path");
const { z } = require("zod");

const imageMimeTypes = ["image/jpeg", "image/png", "image/webp", "image/gif"];

// Canonical extension -> MIME pairs the presigner will sign. A descriptor whose
// declared MIME does not match its filename extension is rejected instead of
// producing an object whose extension and Content-Type disagree.
const extensionMimeTypes = {
  ".jpg": "image/jpeg",
  ".jpeg": "image/jpeg",
  ".png": "image/png",
  ".webp": "image/webp",
  ".gif": "image/gif",
  ".mp4": "video/mp4",
  ".mov": "video/quicktime",
  ".avi": "video/x-msvideo",
  ".mp3": "audio/mpeg",
  ".m4a": "audio/mp4",
  ".aac": "audio/aac",
  ".flac": "audio/flac",
  ".ogg": "audio/ogg",
  ".opus": "audio/ogg",
  ".wav": "audio/wav",
  ".pdf": "application/pdf",
};

function canonicalMimeFor(filename) {
  return extensionMimeTypes[path.extname(filename).toLowerCase()];
}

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
    payload.uploads.forEach((upload, index) => {
      const declared = canonicalMimeFor(upload.filename);
      if (declared == null) {
        ctx.addIssue({
          code: z.ZodIssueCode.custom,
          message: "Unsupported file extension",
          path: ["uploads", index],
        });
      } else if (declared !== upload.mimeType) {
        ctx.addIssue({
          code: z.ZodIssueCode.custom,
          message: `MIME type ${upload.mimeType} does not match ${path.extname(upload.filename).toLowerCase()} files`,
          path: ["uploads", index],
        });
      }

      if (payload.folder !== "profile") return;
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
  uploadId: z.string().min(1).max(64).optional(),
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
  extensionMimeTypes,
  canonicalMimeFor,
  presignBatchSchema,
  completeSchema,
  fileQuerySchema,
  deleteSchema,
};
