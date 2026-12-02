const { z } = require("zod");

const uploadDescriptorSchema = z.object({
  id: z.string().min(1).max(64),
  type: z.enum(["image", "video", "audio", "file"]),
  filename: z.string().min(1).max(255),
  mimeType: z.string().min(3).max(128),
  size: z.number().int().positive(),
});

const presignSchema = z.object({
  type: z.enum(["image", "video", "audio", "file"]),
  filename: z.string().min(1).max(255),
  mimeType: z.string().min(3).max(128),
  size: z.number().int().positive(),
  folder: z.enum(["uploads", "profile"]).optional(),
});

const presignBatchSchema = z.object({
  folder: z.enum(["uploads", "profile"]).optional(),
  uploads: z
    .array(uploadDescriptorSchema)
    .min(1)
    .max(10)
    .refine(
      (uploads) => new Set(uploads.map((upload) => upload.id)).size === uploads.length,
      { message: "upload ids must be unique" }
    ),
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
  presignSchema,
  presignBatchSchema,
  completeSchema,
  fileQuerySchema,
  deleteSchema,
};
