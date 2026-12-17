/**
 * retentionService.js
 *
 * Runs scheduled cleanup jobs to enforce data-retention policies:
 *   - security_events, api_access_logs, api_error_logs → delete after LOG_RETENTION_DAYS
 *   - user_devices → delete rows whose auth.sessions link is dead (session
 *     deleted at logout or past its not_after) plus unrefreshed rows after
 *     USER_DEVICE_RETENTION_DAYS (30 days)
 *   - partnerships (pending invitations) → delete after INVITATION_RETENTION_DAYS (30 days)
 *   - notification_outbox (sent) → delete after NOTIFICATION_OUTBOX_RETENTION_DAYS (30 days)
 *   - request_nonces → delete rows past their expires_at (default: daily sweep)
 *   - R2 incomplete multipart uploads → abort after MULTIPART_MAX_AGE_MS (default 48 h)
 *   - R2 orphaned finalized objects → delete after ORPHAN_MAX_AGE_MS (default 24 h)
 *   - drive_items tombstones → delete their R2 objects, then the row, after
 *     DRIVE_TOMBSTONE_RETENTION_DAYS (90 days)
 *
 * Call `startRetentionJobs()` once at server startup.
 */

const {
  S3Client,
  ListMultipartUploadsCommand,
  AbortMultipartUploadCommand,
} = require("@aws-sdk/client-s3");
const {
  adminSupabase,
  AppError,
  assertDbSuccess,
  env,
  isConfigured,
  listObjects,
  deleteObjects,
  logError,
  logInfo,
} = require("../../all_imports");
const { JOB_OUTCOMES, runMonitoredJob } = require("./cronMonitor");

// ── Constants ────────────────────────────────────────────────────────────────

const LOG_RETENTION_DAYS = env.logRetentionDays;
const USER_DEVICE_RETENTION_DAYS = 30;
const INVITATION_RETENTION_DAYS = 30;
const NOTIFICATION_OUTBOX_RETENTION_DAYS = env.notificationOutboxRetentionDays;
const NONCE_SWEEP_INTERVAL_MS = 6 * 60 * 60 * 1000;      // every 6 h
const LOG_SWEEP_INTERVAL_MS = 24 * 60 * 60 * 1000;      // every 24 h
const USER_DEVICE_SWEEP_INTERVAL_MS = 24 * 60 * 60 * 1000; // every 24 h
const INVITATION_SWEEP_INTERVAL_MS = 6 * 60 * 60 * 1000;  // every 6 h
const NOTIFICATION_OUTBOX_SWEEP_INTERVAL_MS = 24 * 60 * 60 * 1000; // every 24 h
const MULTIPART_SWEEP_INTERVAL_MS = 6 * 60 * 60 * 1000;  // every 6 h
const MULTIPART_MAX_AGE_MS = 48 * 60 * 60 * 1000;         // 48 h
const ORPHAN_SWEEP_INTERVAL_MS = 6 * 60 * 60 * 1000;      // every 6 h
const ORPHAN_MAX_AGE_MS = 24 * 60 * 60 * 1000;            // 24 h default N-days cutoff
const DRIVE_TOMBSTONE_RETENTION_DAYS = 90;
const DRIVE_TOMBSTONE_SWEEP_INTERVAL_MS = 24 * 60 * 60 * 1000; // every 24 h
const CANCEL_SWEEP_INTERVAL_MS = 6 * 60 * 60 * 1000;      // every 6 h

// ── Nonce sweep ───────────────────────────────────────────────────────────────

async function sweepExpiredNonces() {
  try {
    const { error, count } = await adminSupabase
      .from("request_nonces")
      .delete({ count: "exact" })
      .lt("expires_at", new Date().toISOString());

    if (error) throw error;
    if (count > 0) {
      logInfo("retention.nonces", { deleted: count });
    }
    return { outcome: JOB_OUTCOMES.SUCCESS, deleted: count ?? 0 };
  } catch (err) {
    await logError({ error: { message: err.message, name: err.name }, event: "retention.nonces.failed" });
    return {
      outcome: JOB_OUTCOMES.FAILURE,
      error: { message: err.message, name: err.name },
    };
  }
}

// ── Log sweep ─────────────────────────────────────────────────────────────────

async function sweepOldLogs() {
  const cutoff = new Date(Date.now() - LOG_RETENTION_DAYS * 24 * 60 * 60 * 1000).toISOString();
  const tables = [
    "logs_security_events",
    "logs_api_access",
    "logs_api_errors",
    "logs_auth_failures",
    "logs_notifications",
  ];

  const failedTables = [];
  for (const table of tables) {
    try {
      const { error, count } = await adminSupabase
        .from(table)
        .delete({ count: "exact" })
        .lt("created_at", cutoff);

      if (error) throw error;
      if (count > 0) {
        logInfo("retention.logs", { table, deleted: count });
      }
    } catch (err) {
      failedTables.push(table);
      await logError({ error: { message: err.message, name: err.name }, event: "retention.logs.failed", table });
    }
  }

  if (failedTables.length > 0) {
    return { outcome: JOB_OUTCOMES.PARTIAL_FAILURE, failedTables };
  }
  return { outcome: JOB_OUTCOMES.SUCCESS };
}

// ── User devices sweep ────────────────────────────────────────────────────────

async function sweepStaleUserDevices() {
  const cutoff = new Date(Date.now() - USER_DEVICE_RETENTION_DAYS * 24 * 60 * 60 * 1000).toISOString();
  try {
    const deadSessionPrune = await adminSupabase.rpc(
      "device_purge_dead_sessions"
    );
    if (deadSessionPrune.error) throw deadSessionPrune.error;

    const { error, count } = await adminSupabase
      .from("user_devices")
      .delete({ count: "exact" })
      .lt("updated_at", cutoff);

    if (error) throw error;

    const byDeadSession = Number(deadSessionPrune.data) || 0;
    const byAge = count ?? 0;
    const deleted = byDeadSession + byAge;

    if (deleted > 0) {
      logInfo("retention.user_devices", { deleted, byDeadSession, byAge });
    }
    return { outcome: JOB_OUTCOMES.SUCCESS, deleted };
  } catch (err) {
    await logError({ error: { message: err.message, name: err.name }, event: "retention.user_devices.failed" });
    return {
      outcome: JOB_OUTCOMES.FAILURE,
      error: { message: err.message, name: err.name },
    };
  }
}

// ── R2 multipart sweep ────────────────────────────────────────────────────────

function buildR2Client() {
  if (
    !env.r2AccessKeyId ||
    !env.r2SecretAccessKey ||
    !env.r2Endpoint ||
    !env.r2BucketName
  ) {
    return null;
  }
  return new S3Client({
    region: "auto",
    endpoint: env.r2Endpoint,
    credentials: {
      accessKeyId: env.r2AccessKeyId,
      secretAccessKey: env.r2SecretAccessKey,
    },
  });
}

async function abortStaleUpload(client, upload, cutoff, counters) {
  const initiated = upload.Initiated ? new Date(upload.Initiated).getTime() : 0;
  if (initiated >= cutoff) return;

  try {
    await client.send(
      new AbortMultipartUploadCommand({
        Bucket: env.r2BucketName,
        Key: upload.Key,
        UploadId: upload.UploadId,
      })
    );
    counters.aborted++;
  } catch (err) {
    counters.failed++;
    await logError({
      error: { message: err.message, name: err.name },
      event: "retention.r2_multipart.abort_failed",
      key: upload.Key,
    });
  }
}

async function sweepStaleMultipartUploads() {
  const client = buildR2Client();
  if (!client) return { outcome: JOB_OUTCOMES.SKIPPED, reason: "r2_not_configured" };

  try {
    const cutoff = Date.now() - MULTIPART_MAX_AGE_MS;
    const counters = { aborted: 0, failed: 0 };
    let keyMarker;
    let uploadIdMarker;
    let truncated = true;

    while (truncated) {
      const list = await client.send(
        new ListMultipartUploadsCommand({
          Bucket: env.r2BucketName,
          KeyMarker: keyMarker,
          UploadIdMarker: uploadIdMarker,
        })
      );

      for (const upload of list.Uploads ?? []) {
        await abortStaleUpload(client, upload, cutoff, counters);
      }

      truncated = list.IsTruncated === true;
      keyMarker = list.NextKeyMarker;
      uploadIdMarker = list.NextUploadIdMarker;
    }

    if (counters.aborted > 0 || counters.failed > 0) {
      logInfo("retention.r2_multipart", counters);
    }
    return {
      outcome: counters.failed > 0 ? JOB_OUTCOMES.PARTIAL_FAILURE : JOB_OUTCOMES.SUCCESS,
      ...counters,
    };
  } catch (err) {
    await logError({ error: { message: err.message, name: err.name }, event: "retention.r2_multipart.failed" });
    return {
      outcome: JOB_OUTCOMES.FAILURE,
      error: { message: err.message, name: err.name },
    };
  }
}

// ── Partnership invitation expiry ─────────────────────────────────────────────

async function sweepExpiredInvitations() {
  const cutoff = new Date(Date.now() - INVITATION_RETENTION_DAYS * 24 * 60 * 60 * 1000).toISOString();
  try {
    const { error, count } = await adminSupabase
      .from("partnerships")
      .delete({ count: "exact" })
      .eq("status", "pending")
      .lt("created_at", cutoff);

    if (error) throw error;
    if (count > 0) {
      logInfo("retention.invitations", { deleted: count });
    }
    return { outcome: JOB_OUTCOMES.SUCCESS, deleted: count ?? 0 };
  } catch (err) {
    await logError({ error: { message: err.message, name: err.name }, event: "retention.invitations.failed" });
    return {
      outcome: JOB_OUTCOMES.FAILURE,
      error: { message: err.message, name: err.name },
    };
  }
}

// ── Sent notification outbox expiry ───────────────────────────────────────────

async function sweepSentNotifications() {
  const cutoff = new Date(
    Date.now() - NOTIFICATION_OUTBOX_RETENTION_DAYS * 24 * 60 * 60 * 1000
  ).toISOString();
  try {
    const { error, count } = await adminSupabase
      .from("notification_outbox")
      .delete({ count: "exact" })
      .eq("status", "sent")
      .lt("updated_at", cutoff);

    if (error) throw error;
    if (count > 0) {
      logInfo("retention.notification_outbox", { deleted: count });
    }
    return { outcome: JOB_OUTCOMES.SUCCESS, deleted: count ?? 0 };
  } catch (err) {
    await logError({ error: { message: err.message, name: err.name }, event: "retention.notification_outbox.failed" });
    return {
      outcome: JOB_OUTCOMES.FAILURE,
      error: { message: err.message, name: err.name },
    };
  }
}

// ── Partnership cancellation expiry ───────────────────────────────────────────

async function sweepExpiredCancellations() {
  try {
    const { data, error } = await adminSupabase.rpc("partnership_expire_cancellations");
    if (error) throw error;
    const count = typeof data === "number" ? data : 0;
    if (count > 0) {
      logInfo("retention.cancellations", { reverted: count });
    }
    return { outcome: JOB_OUTCOMES.SUCCESS, reverted: count };
  } catch (err) {
    await logError({ error: { message: err.message, name: err.name }, event: "retention.cancellations.failed" });
    return {
      outcome: JOB_OUTCOMES.FAILURE,
      error: { message: err.message, name: err.name },
    };
  }
}

// ── R2 orphaned-object sweep ─────────────────────────────────────────────────

const REFERENCE_PAGE_SIZE = 1000;

async function readAllPages(buildQuery, orderColumn) {
  const rows = [];
  for (let from = 0; ; from += REFERENCE_PAGE_SIZE) {
    const page = assertDbSuccess(
      await buildQuery()
        .order(orderColumn, { ascending: true })
        .range(from, from + REFERENCE_PAGE_SIZE - 1),
      "DB_READ_001"
    ) ?? [];
    rows.push(...page);
    if (page.length < REFERENCE_PAGE_SIZE) return rows;
  }
}

async function fetchReferencedKeys() {
  const referenced = new Set();

  const read = async (source, buildQuery, orderColumn) => {
    try {
      return await readAllPages(buildQuery, orderColumn);
    } catch (err) {
      await logError({
        error: { message: err.message, name: err.name },
        event: "retention.r2_orphan.failed",
        source,
      });
      return null;
    }
  };

  const driveRows = await read(
    "drive_items",
    () =>
      adminSupabase
        .from("drive_items")
        .select("name, metadata")
        .not("name", "is", null),
    "id"
  );
  if (!driveRows) return null;

  for (const row of driveRows) {
    if (row.name) referenced.add(row.name);
    const thumb = row.metadata?.thumbnail;
    if (typeof thumb === "string" && thumb) referenced.add(thumb);
  }

  const profileRows = await read(
    "user_profiles",
    () =>
      adminSupabase
        .from("user_profiles")
        .select("profile_pic_url")
        .not("profile_pic_url", "is", null),
    "user_id"
  );
  if (!profileRows) return null;

  for (const row of profileRows) {
    if (row.profile_pic_url) referenced.add(row.profile_pic_url);
  }

  return referenced;
}

async function sweepStaleOrphanObjects() {
  const client = buildR2Client();
  if (!client) return { outcome: JOB_OUTCOMES.SKIPPED, reason: "r2_not_configured" };

  try {
    const referenced = await fetchReferencedKeys();
    if (referenced === null) {
      return { outcome: JOB_OUTCOMES.FAILURE, reason: "referenced_keys_unavailable" };
    }
    const cutoff = Date.now() - ORPHAN_MAX_AGE_MS;
    const orphans = [];
    const prefixes = ["uploads/", "profile/"];

    for (const prefix of prefixes) {
      const objects = await listObjects(prefix);
      for (const object of objects) {
        const age = object.lastModified ?? Date.now();
        if (!referenced.has(object.key) && age < cutoff) {
          orphans.push(object.key);
        }
      }
    }

    if (orphans.length > 0) {
      await deleteObjects(orphans);
      logInfo("retention.r2_orphans", { deleted: orphans.length });
    }
    return { outcome: JOB_OUTCOMES.SUCCESS, deleted: orphans.length };
  } catch (err) {
    await logError({ error: { message: err.message, name: err.name }, event: "retention.r2_orphan.failed", source: "r2" });
    return {
      outcome: JOB_OUTCOMES.FAILURE,
      error: { message: err.message, name: err.name },
    };
  }
}

// ── Drive tombstone purge ────────────────────────────────────────────────────

function tombstoneObjectKeys(row) {
  const partnershipId = row.partnership_id;
  const prefix = `uploads/${partnershipId}/`;
  if (
    partnershipId == null ||
    typeof row.name !== "string" ||
    !row.name.startsWith(prefix)
  ) {
    return null;
  }

  const keys = [row.name];
  const thumbnail = row.metadata?.thumbnail;
  if (
    typeof thumbnail === "string" &&
    thumbnail.startsWith(prefix) &&
    thumbnail !== row.name
  ) {
    keys.push(thumbnail);
  }
  return keys;
}

async function purgeDriveTombstone(row) {
  const keys = tombstoneObjectKeys(row);
  if (!keys) {
    throw new AppError({
      errorKey: "SYS_FAIL_001",
      message: "Tombstone original key is missing or outside the partnership prefix",
    });
  }

  const deleted = await deleteObjects(keys);
  if (deleted !== keys.length) {
    throw new AppError({
      errorKey: "SYS_FAIL_001",
      message: `R2 deleted ${deleted} of ${keys.length} tombstone objects`,
    });
  }

  const { error } = await adminSupabase
    .from("drive_items")
    .delete()
    .eq("id", row.id)
    .eq("deleted_at", row.deleted_at);
  if (error) throw error;
}

async function sweepExpiredDriveTombstones() {
  if (!isConfigured()) return { outcome: JOB_OUTCOMES.SKIPPED, reason: "r2_not_configured" };

  const cutoff = new Date(
    Date.now() - DRIVE_TOMBSTONE_RETENTION_DAYS * 24 * 60 * 60 * 1000
  ).toISOString();

  let rows;
  try {
    rows =
      (await readAllPages(
        () =>
          adminSupabase
            .from("drive_items")
            .select("id, partnership_id, name, metadata, deleted_at")
            .not("deleted_at", "is", null)
            .lt("deleted_at", cutoff),
        "id"
      )) ?? [];
  } catch (err) {
    await logError({
      error: { message: err.message, name: err.name },
      event: "retention.drive_tombstones.failed",
      source: "drive_items",
    });
    return {
      outcome: JOB_OUTCOMES.FAILURE,
      error: { message: err.message, name: err.name },
      source: "drive_items",
    };
  }

  const counters = { purged: 0, failed: 0 };
  for (const row of rows) {
    try {
      await purgeDriveTombstone(row);
      counters.purged++;
      logInfo("retention.drive_tombstones.purged", { itemId: row.id });
    } catch (err) {
      counters.failed++;
      await logError({
        error: { message: err.message, name: err.name },
        event: "retention.drive_tombstones.failed",
        itemId: row.id,
      });
    }
  }

  if (counters.purged > 0 || counters.failed > 0) {
    logInfo("retention.drive_tombstones", counters);
  }
  return {
    outcome: counters.failed > 0 ? JOB_OUTCOMES.PARTIAL_FAILURE : JOB_OUTCOMES.SUCCESS,
    ...counters,
  };
}

// ── Startup & Lifecycle ───────────────────────────────────────────────────────

const RETENTION_JOB_DEFINITIONS = [
  {
    job: sweepExpiredNonces,
    monitorSlug: "retention-expired-nonces",
    monitorConfig: {
      schedule: { type: "interval", value: 6, unit: "hour" },
      checkinMargin: 5,
      maxRuntime: 10,
      timezone: "UTC",
    },
    intervalMs: NONCE_SWEEP_INTERVAL_MS,
  },
  {
    job: sweepOldLogs,
    monitorSlug: "retention-old-logs",
    monitorConfig: {
      schedule: { type: "interval", value: 24, unit: "hour" },
      checkinMargin: 10,
      maxRuntime: 30,
      timezone: "UTC",
    },
    intervalMs: LOG_SWEEP_INTERVAL_MS,
  },
  {
    job: sweepStaleUserDevices,
    monitorSlug: "retention-stale-user-devices",
    monitorConfig: {
      schedule: { type: "interval", value: 24, unit: "hour" },
      checkinMargin: 10,
      maxRuntime: 15,
      timezone: "UTC",
    },
    intervalMs: USER_DEVICE_SWEEP_INTERVAL_MS,
  },
  {
    job: sweepStaleMultipartUploads,
    monitorSlug: "retention-stale-multipart-uploads",
    monitorConfig: {
      schedule: { type: "interval", value: 6, unit: "hour" },
      checkinMargin: 5,
      maxRuntime: 15,
      timezone: "UTC",
    },
    intervalMs: MULTIPART_SWEEP_INTERVAL_MS,
  },
  {
    job: sweepStaleOrphanObjects,
    monitorSlug: "retention-stale-orphan-objects",
    monitorConfig: {
      schedule: { type: "interval", value: 6, unit: "hour" },
      checkinMargin: 5,
      maxRuntime: 30,
      timezone: "UTC",
    },
    intervalMs: ORPHAN_SWEEP_INTERVAL_MS,
  },
  {
    job: sweepExpiredInvitations,
    monitorSlug: "retention-expired-invitations",
    monitorConfig: {
      schedule: { type: "interval", value: 6, unit: "hour" },
      checkinMargin: 5,
      maxRuntime: 10,
      timezone: "UTC",
    },
    intervalMs: INVITATION_SWEEP_INTERVAL_MS,
  },
  {
    job: sweepSentNotifications,
    monitorSlug: "retention-sent-notifications",
    monitorConfig: {
      schedule: { type: "interval", value: 24, unit: "hour" },
      checkinMargin: 10,
      maxRuntime: 15,
      timezone: "UTC",
    },
    intervalMs: NOTIFICATION_OUTBOX_SWEEP_INTERVAL_MS,
  },
  {
    job: sweepExpiredCancellations,
    monitorSlug: "retention-expired-cancellations",
    monitorConfig: {
      schedule: { type: "interval", value: 6, unit: "hour" },
      checkinMargin: 5,
      maxRuntime: 10,
      timezone: "UTC",
    },
    intervalMs: CANCEL_SWEEP_INTERVAL_MS,
  },
  {
    job: sweepExpiredDriveTombstones,
    monitorSlug: "retention-expired-drive-tombstones",
    monitorConfig: {
      schedule: { type: "interval", value: 24, unit: "hour" },
      checkinMargin: 15,
      maxRuntime: 60,
      timezone: "UTC",
    },
    intervalMs: DRIVE_TOMBSTONE_SWEEP_INTERVAL_MS,
  },
];

let intervalIds = [];

function runDefinedJob(definition) {
  return runMonitoredJob({
    monitorSlug: definition.monitorSlug,
    monitorConfig: definition.monitorConfig,
    job: definition.job,
  });
}

function stopRetentionJobs() {
  for (const id of intervalIds) {
    clearInterval(id);
  }
  intervalIds = [];
}

async function startRetentionJobs() {
  stopRetentionJobs();

  // Run immediately on startup, then on schedule
  const initialSweeps = Promise.all(RETENTION_JOB_DEFINITIONS.map(runDefinedJob));

  intervalIds = RETENTION_JOB_DEFINITIONS.map((definition) =>
    setInterval(() => runDefinedJob(definition), definition.intervalMs)
  );

  logInfo("retention.started", {
    logRetentionDays: LOG_RETENTION_DAYS,
    userDeviceRetentionDays: USER_DEVICE_RETENTION_DAYS,
    invitationRetentionDays: INVITATION_RETENTION_DAYS,
    notificationOutboxRetentionDays: NOTIFICATION_OUTBOX_RETENTION_DAYS,
    driveTombstoneRetentionDays: DRIVE_TOMBSTONE_RETENTION_DAYS,
    nonceSweepIntervalH: NONCE_SWEEP_INTERVAL_MS / 3_600_000,
    r2MultipartMaxAgeH: MULTIPART_MAX_AGE_MS / 3_600_000,
    r2OrphanMaxAgeH: ORPHAN_MAX_AGE_MS / 3_600_000,
    driveTombstoneSweepIntervalH: DRIVE_TOMBSTONE_SWEEP_INTERVAL_MS / 3_600_000,
    invitationSweepIntervalH: INVITATION_SWEEP_INTERVAL_MS / 3_600_000,
    cancellationSweepIntervalH: CANCEL_SWEEP_INTERVAL_MS / 3_600_000,
  });

  await initialSweeps;
}

module.exports = {
  startRetentionJobs,
  stopRetentionJobs,
  fetchReferencedKeys,
  sweepExpiredNonces,
  sweepOldLogs,
  sweepStaleUserDevices,
  sweepStaleMultipartUploads,
  sweepStaleOrphanObjects,
  sweepExpiredInvitations,
  sweepSentNotifications,
  sweepExpiredCancellations,
  sweepExpiredDriveTombstones,
};

