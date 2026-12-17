const defaultMultipartSend = async (command) => {
  if (command._type === "list_multipart") {
    return {
      IsTruncated: false,
      Uploads: [
        { Key: "uploads/stale_multipart.jpg", UploadId: "upload-1", Initiated: new Date(Date.now() - 72 * 3600 * 1000).toISOString() },
        { Key: "uploads/fresh_multipart.jpg", UploadId: "upload-2", Initiated: new Date(Date.now() - 1 * 3600 * 1000).toISOString() },
      ],
    };
  }
  return {};
};
const mockS3Send = jest.fn(defaultMultipartSend);
const mockCaptureCheckIn = jest.fn(() => "check-in-1");

jest.mock("@sentry/node", () => ({
  captureCheckIn: mockCaptureCheckIn,
}));

jest.mock("@aws-sdk/client-s3", () => ({
  S3Client: jest.fn(() => ({ send: mockS3Send })),
  ListMultipartUploadsCommand: jest.fn((args) => ({ _type: "list_multipart", ...args })),
  AbortMultipartUploadCommand: jest.fn((args) => ({ _type: "abort_multipart", ...args })),
}));

const mockDeleteObjects = jest.fn().mockResolvedValue(1);
const mockDefaultListObjects = async (prefix) => {
  if (prefix === "uploads/") {
    return [
      { key: "uploads/active_file.jpg", lastModified: Date.now() - 1000 },
      { key: "uploads/stale_orphan.jpg", lastModified: Date.now() - 48 * 3600 * 1000 },
    ];
  }
  return [];
};
const mockListObjects = jest.fn(mockDefaultListObjects);
const mockIsConfigured = jest.fn().mockReturnValue(true);

jest.mock("../features/media/r2.service", () => ({
  listObjects: mockListObjects,
  deleteObjects: mockDeleteObjects,
  isConfigured: mockIsConfigured,
}));

jest.mock("../core/logger", () => ({
  logError: jest.fn().mockResolvedValue(undefined),
  logInfo: jest.fn(),
}));

jest.mock("../config/db", () => {
  const initialRows = () => ({
    drive_items: [{ name: "uploads/active_file.jpg", metadata: null }],
    user_profiles: [{ profile_pic_url: "profile/active_pic.jpg" }],
  });

  const tableState = {
    drive_items: { rows: initialRows().drive_items, error: null, errorByFrom: {} },
    user_profiles: { rows: initialRows().user_profiles, error: null, errorByFrom: {} },
  };
  const rangeCalls = [];
  const selectCalls = [];
  const filterCalls = [];
  const eqCalls = [];
  const deleteCalls = [];
  const deleteErrors = {};

  const createSelectQuery = (tableName) => {
    const query = {
      _columns: null,
      _notFilters: [],
      _ltFilters: [],
      delete: jest.fn(() => query),
      eq: jest.fn((column, value) => {
        eqCalls.push({ table: tableName, column, value });
        return query;
      }),
      not: jest.fn((column, operator, value) => {
        filterCalls.push({ table: tableName, kind: "not", column, operator, value });
        query._notFilters.push({ column, value });
        return query;
      }),
      lt: jest.fn((column, value) => {
        filterCalls.push({ table: tableName, kind: "lt", column, value });
        query._ltFilters.push({ column, value });
        return query;
      }),
      order: jest.fn((column) => {
        query._orderColumn = column;
        return query;
      }),
      range: jest.fn(async (from, to) => {
        rangeCalls.push({
          table: tableName,
          from,
          to,
          order: query._orderColumn,
          columns: query._columns,
        });
        const state = tableState[tableName];
        const error = state.errorByFrom[from] ?? state.error;
        if (error) return { data: null, error };
        let rows = state.rows;
        for (const filter of query._notFilters) {
          if (filter.column === "deleted_at") {
            rows = rows.filter((row) => row.deleted_at != null);
          }
          if (filter.column === "name") {
            rows = rows.filter((row) => row.name != null);
          }
        }
        for (const filter of query._ltFilters) {
          if (filter.column === "deleted_at") {
            const cutoff = new Date(filter.value).getTime();
            rows = rows.filter(
              (row) =>
                row.deleted_at != null &&
                new Date(row.deleted_at).getTime() < cutoff
            );
          }
        }
        return { data: rows.slice(from, to + 1), error: null };
      }),
      then: (resolve) =>
        Promise.resolve().then(() =>
          resolve({ data: null, error: deleteErrors[tableName] ?? null, count: 1 })
        ),
    };
    query.select = jest.fn((columns) => {
      query._columns = columns;
      selectCalls.push({ table: tableName, columns });
      return query;
    });
    return query;
  };

  function deleteLt(column, value) {
    const table = queryBuilder._table;
    deleteCalls.push({ table, column, value });
    const error = deleteErrors[table] ?? null;
    return Promise.resolve(error ? { error, count: null } : { error: null, count: 1 });
  }

  const queryBuilder = {
    delete: jest.fn().mockReturnThis(),
    select: jest.fn(() => queryBuilder),
    not: jest.fn(() => queryBuilder),
    eq: jest.fn().mockReturnThis(),
    lt: jest.fn(deleteLt),
  };

  const fromMock = jest.fn((tableName) => {
    queryBuilder._table = tableName;
    return tableState[tableName] ? createSelectQuery(tableName) : queryBuilder;
  });

  return {
    adminSupabase: {
      from: fromMock,
      rpc: jest.fn().mockResolvedValue({ data: 0, error: null }),
    },
    __queryBuilder: queryBuilder,
    __tableState: tableState,
    __rangeCalls: rangeCalls,
    __selectCalls: selectCalls,
    __filterCalls: filterCalls,
    __eqCalls: eqCalls,
    __deleteCalls: deleteCalls,
    __failDelete: (table, error) => {
      deleteErrors[table] = error;
    },
    __resetTables: () => {
      const rows = initialRows();
      tableState.drive_items = { rows: rows.drive_items, error: null, errorByFrom: {} };
      tableState.user_profiles = { rows: rows.user_profiles, error: null, errorByFrom: {} };
      rangeCalls.length = 0;
      selectCalls.length = 0;
      filterCalls.length = 0;
      eqCalls.length = 0;
      deleteCalls.length = 0;
      for (const table of Object.keys(deleteErrors)) delete deleteErrors[table];
      queryBuilder.lt.mockImplementation(deleteLt);
    },
  };
});

const {
  adminSupabase,
  __queryBuilder,
  __tableState,
  __rangeCalls,
  __selectCalls,
  __filterCalls,
  __eqCalls,
  __deleteCalls,
  __failDelete,
  __resetTables,
} = require("../config/db");
const {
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
} = require("../core/jobs/retentionJob");
const { JOB_OUTCOMES } = require("../core/jobs/cronMonitor");
const { env } = require("../config/env");
const { logError, logInfo } = require("../core/logger");
const { AbortMultipartUploadCommand } = require("@aws-sdk/client-s3");

describe("retentionJob - all cleanup jobs", () => {
  let now;

  beforeEach(() => {
    jest.clearAllMocks();
    mockS3Send.mockImplementation(defaultMultipartSend);
    mockListObjects.mockImplementation(mockDefaultListObjects);
    mockDeleteObjects.mockResolvedValue(1);
    mockIsConfigured.mockReturnValue(true);
    adminSupabase.rpc.mockResolvedValue({ data: 0, error: null });
    __resetTables();
    now = Date.now();
  });

  afterEach(() => {
    stopRetentionJobs();
  });

  test("runs all retention jobs on startup", async () => {
    await startRetentionJobs();

    // 1. Nonce sweep test
    expect(adminSupabase.from).toHaveBeenCalledWith("request_nonces");
    expect(__queryBuilder.delete).toHaveBeenCalledWith({ count: "exact" });
    expect(__queryBuilder.lt).toHaveBeenCalledWith("expires_at", expect.any(String));

    // 2. Old logs sweep test (security_events, api_access, api_errors,
    //    auth_failures, notifications)
    expect(adminSupabase.from).toHaveBeenCalledWith("logs_security_events");
    expect(adminSupabase.from).toHaveBeenCalledWith("logs_api_access");
    expect(adminSupabase.from).toHaveBeenCalledWith("logs_api_errors");
    expect(adminSupabase.from).toHaveBeenCalledWith("logs_auth_failures");
    expect(adminSupabase.from).toHaveBeenCalledWith("logs_notifications");
    const logCutoffCalls = __deleteCalls.filter(
      (call) => call.table.startsWith("logs_") && call.column === "created_at"
    );
    expect(logCutoffCalls).toHaveLength(5);

    // 3. User devices sweep test (dead-session prune + 30-day cutoff)
    expect(adminSupabase.from).toHaveBeenCalledWith("user_devices");
    expect(adminSupabase.rpc).toHaveBeenCalledWith(
      "device_purge_dead_sessions"
    );
    const userDeviceLtCalls = __queryBuilder.lt.mock.calls.filter(call => call[0] === "updated_at");
    expect(userDeviceLtCalls.length).toBeGreaterThan(0);
    const userDeviceCutoff = new Date(userDeviceLtCalls[0][1]).getTime();
    const expectedUserDeviceCutoff = now - 30 * 24 * 60 * 60 * 1000;
    expect(Math.abs(userDeviceCutoff - expectedUserDeviceCutoff)).toBeLessThan(5000);

    // 4. Partnership invitation sweep test (pending rows older than 30 days)
    const invitationCutoff = __deleteCalls.find(
      (call) => call.table === "partnerships" && call.column === "created_at"
    );
    expect(invitationCutoff).toBeDefined();
    expect(__queryBuilder.eq).toHaveBeenCalledWith("status", "pending");
    const expectedInvitationCutoff = now - 30 * 24 * 60 * 60 * 1000;
    expect(
      Math.abs(new Date(invitationCutoff.value).getTime() - expectedInvitationCutoff)
    ).toBeLessThan(5000);
    expect(logInfo).toHaveBeenCalledWith("retention.invitations", { deleted: 1 });

    // 5. R2 stale multipart upload sweep test
    expect(mockS3Send).toHaveBeenCalled();
    const abortCalls = mockS3Send.mock.calls.filter(
      call => call[0]._type === "abort_multipart"
    );
    expect(abortCalls.length).toBe(1);
    expect(AbortMultipartUploadCommand).toHaveBeenCalledWith(
      expect.objectContaining({
        Key: "uploads/stale_multipart.jpg",
        UploadId: "upload-1",
      })
    );

    // 6. R2 orphan object sweep test
    expect(__selectCalls).toContainEqual({
      table: "drive_items",
      columns: "name, metadata",
    });
    expect(__selectCalls).toContainEqual({
      table: "user_profiles",
      columns: "profile_pic_url",
    });
    expect(mockListObjects).toHaveBeenCalledWith("uploads/");
    expect(mockListObjects).toHaveBeenCalledWith("profile/");
    expect(mockDeleteObjects).toHaveBeenCalledWith(["uploads/stale_orphan.jpg"]);
  });

  test("paginates multipart listings and aborts stale uploads on every page", async () => {
    const listCalls = [];
    mockS3Send.mockImplementation(async (command) => {
      if (command._type !== "list_multipart") return {};
      listCalls.push(command);
      if (!command.KeyMarker) {
        return {
          IsTruncated: true,
          NextKeyMarker: "uploads/page2-key",
          NextUploadIdMarker: "upload-page2",
          Uploads: [
            { Key: "uploads/page1_stale.jpg", UploadId: "upload-p1", Initiated: new Date(Date.now() - 72 * 3600 * 1000).toISOString() },
          ],
        };
      }
      return {
        IsTruncated: false,
        Uploads: [
          { Key: "uploads/page2_stale.jpg", UploadId: "upload-p2", Initiated: new Date(Date.now() - 72 * 3600 * 1000).toISOString() },
        ],
      };
    });

    await startRetentionJobs();

    expect(listCalls).toHaveLength(2);
    expect(listCalls[1]).toEqual(
      expect.objectContaining({
        KeyMarker: "uploads/page2-key",
        UploadIdMarker: "upload-page2",
      })
    );
    const abortedKeys = mockS3Send.mock.calls
      .filter((call) => call[0]._type === "abort_multipart")
      .map((call) => call[0].Key);
    expect(abortedKeys).toEqual([
      "uploads/page1_stale.jpg",
      "uploads/page2_stale.jpg",
    ]);
  });

  test("attempts later aborts when one multipart abort fails", async () => {
    mockS3Send.mockImplementation(async (command) => {
      if (command._type === "list_multipart") {
        return {
          IsTruncated: false,
          Uploads: [
            { Key: "uploads/fail_abort.jpg", UploadId: "upload-fail", Initiated: new Date(Date.now() - 72 * 3600 * 1000).toISOString() },
            { Key: "uploads/after_fail.jpg", UploadId: "upload-after", Initiated: new Date(Date.now() - 72 * 3600 * 1000).toISOString() },
          ],
        };
      }
      if (
        command._type === "abort_multipart" &&
        command.Key === "uploads/fail_abort.jpg"
      ) {
        throw new Error("abort rejected");
      }
      return {};
    });

    await expect(startRetentionJobs()).resolves.toBeUndefined();

    const abortedKeys = mockS3Send.mock.calls
      .filter((call) => call[0]._type === "abort_multipart")
      .map((call) => call[0].Key);
    expect(abortedKeys).toEqual([
      "uploads/fail_abort.jpg",
      "uploads/after_fail.jpg",
    ]);
    expect(logError).toHaveBeenCalledWith(
      expect.objectContaining({
        event: "retention.r2_multipart.abort_failed",
        key: "uploads/fail_abort.jpg",
      })
    );
    expect(logInfo).toHaveBeenCalledWith("retention.r2_multipart", {
      aborted: 1,
      failed: 1,
    });
  });

  test("fetchReferencedKeys includes a seeded drive item key", async () => {
    const keys = await fetchReferencedKeys();

    expect(keys.has("uploads/active_file.jpg")).toBe(true);
  });

  test("preserves partnership-scoped Drive objects and thumbnails while sweeping orphans", async () => {
    __tableState.drive_items.rows = [
      {
        name: "uploads/5/main.jpg",
        metadata: { thumbnail: "uploads/5/thumb.jpg" },
      },
    ];
    __tableState.user_profiles.rows = [
      { profile_pic_url: "profile/42/avatar.jpg" },
    ];
    mockListObjects.mockImplementation(async (prefix) => {
      if (prefix === "uploads/") {
        return [
          { key: "uploads/5/main.jpg", lastModified: now - 48 * 3600 * 1000 },
          { key: "uploads/5/thumb.jpg", lastModified: now - 48 * 3600 * 1000 },
          { key: "uploads/5/orphan.jpg", lastModified: now - 48 * 3600 * 1000 },
        ];
      }
      if (prefix === "profile/") {
        return [
          { key: "profile/42/avatar.jpg", lastModified: now - 48 * 3600 * 1000 },
          { key: "profile/42/old.jpg", lastModified: now - 48 * 3600 * 1000 },
        ];
      }
      return [];
    });

    await startRetentionJobs();

    expect(mockDeleteObjects).toHaveBeenCalledWith([
      "uploads/5/orphan.jpg",
      "profile/42/old.jpg",
    ]);
  });

  test("logs a failed referenced-key source and still runs the multipart sweep", async () => {
    __tableState.drive_items.error = {
      message: "column drive_items.name does not exist",
      code: "42703",
    };

    await startRetentionJobs();

    expect(logError).toHaveBeenCalledWith(
      expect.objectContaining({
        event: "retention.r2_orphan.failed",
        source: "drive_items",
      })
    );
    expect(mockS3Send).toHaveBeenCalled();
    expect(mockDeleteObjects).not.toHaveBeenCalled();
  });

  test("paginates drive_items and keeps an object referenced on the second page", async () => {
    const rows = Array.from({ length: 1001 }, (_, i) => ({
      name: `uploads/u/filler-${i}.jpg`,
      metadata: null,
    }));
    rows[1000] = { name: "uploads/u/keep.jpg", metadata: null };
    __tableState.drive_items.rows = rows;
    mockListObjects.mockImplementation(async (prefix) =>
      prefix === "uploads/"
        ? [
            { key: "uploads/u/keep.jpg", lastModified: now - 48 * 3600 * 1000 },
            { key: "uploads/u/orphan.jpg", lastModified: now - 48 * 3600 * 1000 },
          ]
        : []
    );

    await startRetentionJobs();

    expect(
      __rangeCalls.filter(
        (call) => call.table === "drive_items" && call.columns === "name, metadata"
      )
    ).toEqual([
      {
        table: "drive_items",
        from: 0,
        to: 999,
        order: "id",
        columns: "name, metadata",
      },
      {
        table: "drive_items",
        from: 1000,
        to: 1999,
        order: "id",
        columns: "name, metadata",
      },
    ]);
    expect(mockDeleteObjects).toHaveBeenCalledWith(["uploads/u/orphan.jpg"]);
  });

  test("paginates user_profiles and keeps a picture referenced on the second page", async () => {
    const rows = Array.from({ length: 1001 }, (_, i) => ({
      profile_pic_url: `profile/pic-${i}.jpg`,
    }));
    rows[1000] = { profile_pic_url: "profile/keep_pic.jpg" };
    __tableState.user_profiles.rows = rows;
    mockListObjects.mockImplementation(async (prefix) =>
      prefix === "profile/"
        ? [
            { key: "profile/keep_pic.jpg", lastModified: now - 48 * 3600 * 1000 },
            { key: "profile/orphan_pic.jpg", lastModified: now - 48 * 3600 * 1000 },
          ]
        : []
    );

    await startRetentionJobs();

    expect(
      __rangeCalls.filter(
        (call) =>
          call.table === "user_profiles" && call.columns === "profile_pic_url"
      )
    ).toEqual([
      {
        table: "user_profiles",
        from: 0,
        to: 999,
        order: "user_id",
        columns: "profile_pic_url",
      },
      {
        table: "user_profiles",
        from: 1000,
        to: 1999,
        order: "user_id",
        columns: "profile_pic_url",
      },
    ]);
    expect(mockDeleteObjects).toHaveBeenCalledWith(["profile/orphan_pic.jpg"]);
  });

  test("aborts the sweep when a later reference page fails", async () => {
    __tableState.drive_items.rows = Array.from({ length: 1000 }, (_, i) => ({
      name: `uploads/u/filler-${i}.jpg`,
      metadata: null,
    }));
    __tableState.drive_items.errorByFrom[1000] = {
      message: "connection reset",
      code: "08006",
    };

    await startRetentionJobs();

    expect(logError).toHaveBeenCalledWith(
      expect.objectContaining({
        event: "retention.r2_orphan.failed",
        source: "drive_items",
      })
    );
    expect(mockDeleteObjects).not.toHaveBeenCalled();
  });

  test("ages out unrefreshed rows even when the dead-session prune found none", async () => {
    adminSupabase.rpc.mockResolvedValue({ data: 4, error: null });
    __queryBuilder.lt.mockResolvedValue({ error: null, count: 2 });

    await startRetentionJobs();

    expect(adminSupabase.rpc).toHaveBeenCalledWith(
      "device_purge_dead_sessions"
    );
    expect(__queryBuilder.lt).toHaveBeenCalledWith(
      "updated_at",
      expect.any(String)
    );
  });

  test("swallows a dead-session prune failure so the remaining sweeps still run", async () => {
    adminSupabase.rpc.mockResolvedValue({
      data: null,
      error: { message: "rpc rejected" },
    });

    await expect(startRetentionJobs()).resolves.toBeUndefined();
  });

  test("purges sent notification outbox records older than the retention period", async () => {
    await startRetentionJobs();

    const outboxDeletes = __deleteCalls.filter(
      (call) => call.table === "notification_outbox"
    );
    expect(outboxDeletes).toHaveLength(1);
    expect(outboxDeletes[0].column).toBe("updated_at");
    // Only delivered jobs are eligible; pending, processing and exhausted stay.
    expect(__queryBuilder.eq).toHaveBeenCalledWith("status", "sent");

    const expectedCutoff = now - 30 * 24 * 60 * 60 * 1000;
    expect(
      Math.abs(new Date(outboxDeletes[0].value).getTime() - expectedCutoff)
    ).toBeLessThan(5000);
    expect(logInfo).toHaveBeenCalledWith("retention.notification_outbox", {
      deleted: 1,
    });
  });

  test("logs an outbox purge failure without stopping the other sweeps", async () => {
    __failDelete("notification_outbox", {
      message: "delete rejected",
      code: "XX000",
    });

    await expect(startRetentionJobs()).resolves.toBeUndefined();

    expect(logError).toHaveBeenCalledWith(
      expect.objectContaining({
        event: "retention.notification_outbox.failed",
      })
    );
    expect(__deleteCalls.some((call) => call.table === "logs_api_access")).toBe(
      true
    );
  });

  const daysAgo = (days) => new Date(now - days * 24 * 60 * 60 * 1000).toISOString();

  test("purges 90-day tombstones after deleting the original and thumbnail", async () => {
    mockListObjects.mockResolvedValue([]);
    mockDeleteObjects.mockResolvedValue(2);
    const deletedAt = daysAgo(91);
    __tableState.drive_items.rows = [
      {
        id: 1,
        partnership_id: 7,
        name: "uploads/7/old.jpg",
        metadata: { thumbnail: "uploads/7/old_thumb.jpg" },
        deleted_at: deletedAt,
      },
      {
        id: 2,
        partnership_id: 7,
        name: "uploads/7/recent.jpg",
        metadata: null,
        deleted_at: daysAgo(89),
      },
    ];

    await startRetentionJobs();

    const cutoffFilter = __filterCalls.find(
      (call) =>
        call.table === "drive_items" &&
        call.kind === "lt" &&
        call.column === "deleted_at"
    );
    expect(
      Math.abs(new Date(cutoffFilter.value).getTime() - now + 90 * 24 * 3600 * 1000)
    ).toBeLessThan(5000);

    expect(mockDeleteObjects).toHaveBeenCalledWith([
      "uploads/7/old.jpg",
      "uploads/7/old_thumb.jpg",
    ]);
    expect(mockDeleteObjects).not.toHaveBeenCalledWith(["uploads/7/recent.jpg"]);
    expect(__eqCalls).toEqual(
      expect.arrayContaining([
        { table: "drive_items", column: "id", value: 1 },
        { table: "drive_items", column: "deleted_at", value: deletedAt },
      ])
    );
    expect(__eqCalls).not.toContainEqual({
      table: "drive_items",
      column: "id",
      value: 2,
    });
    expect(logInfo).toHaveBeenCalledWith("retention.drive_tombstones.purged", {
      itemId: 1,
    });
    expect(logInfo).toHaveBeenCalledWith("retention.drive_tombstones", {
      purged: 1,
      failed: 0,
    });
    expect(logInfo).toHaveBeenCalledWith(
      "retention.started",
      expect.objectContaining({
        driveTombstoneRetentionDays: 90,
        driveTombstoneSweepIntervalH: 24,
      })
    );
  });

  test("pages through expired tombstones in id order", async () => {
    mockListObjects.mockResolvedValue([]);
    mockDeleteObjects.mockResolvedValue(1);
    const deletedAt = daysAgo(91);
    __tableState.drive_items.rows = Array.from({ length: 1001 }, (_, i) => ({
      id: i + 1,
      partnership_id: 7,
      name: `uploads/7/filler-${i}.jpg`,
      metadata: null,
      deleted_at: deletedAt,
    }));

    await startRetentionJobs();

    const tombstonePages = __rangeCalls.filter(
      (call) =>
        call.table === "drive_items" &&
        call.columns === "id, partnership_id, name, metadata, deleted_at"
    );
    expect(tombstonePages).toEqual([
      {
        table: "drive_items",
        from: 0,
        to: 999,
        order: "id",
        columns: "id, partnership_id, name, metadata, deleted_at",
      },
      {
        table: "drive_items",
        from: 1000,
        to: 1999,
        order: "id",
        columns: "id, partnership_id, name, metadata, deleted_at",
      },
    ]);
    expect(mockDeleteObjects).toHaveBeenCalledTimes(1001);
  });

  test("deduplicates a thumbnail that repeats the original key", async () => {
    mockListObjects.mockResolvedValue([]);
    mockDeleteObjects.mockResolvedValue(1);
    __tableState.drive_items.rows = [
      {
        id: 3,
        partnership_id: 7,
        name: "uploads/7/same.jpg",
        metadata: { thumbnail: "uploads/7/same.jpg" },
        deleted_at: daysAgo(120),
      },
    ];

    await startRetentionJobs();

    expect(mockDeleteObjects).toHaveBeenCalledWith(["uploads/7/same.jpg"]);
    expect(mockDeleteObjects).toHaveBeenCalledTimes(1);
  });

  test("retains a tombstone whose key is outside its partnership prefix without blocking others", async () => {
    mockListObjects.mockResolvedValue([]);
    mockDeleteObjects.mockResolvedValue(1);
    __tableState.drive_items.rows = [
      {
        id: 5,
        partnership_id: 7,
        name: "uploads/9/foreign.jpg",
        metadata: null,
        deleted_at: daysAgo(100),
      },
      {
        id: 6,
        partnership_id: 7,
        name: "uploads/7/valid.jpg",
        metadata: null,
        deleted_at: daysAgo(100),
      },
    ];

    await startRetentionJobs();

    expect(mockDeleteObjects).toHaveBeenCalledTimes(1);
    expect(mockDeleteObjects).toHaveBeenCalledWith(["uploads/7/valid.jpg"]);
    expect(logError).toHaveBeenCalledWith(
      expect.objectContaining({
        event: "retention.drive_tombstones.failed",
        itemId: 5,
      })
    );
    expect(__eqCalls).toContainEqual({
      table: "drive_items",
      column: "id",
      value: 6,
    });
    expect(__eqCalls).not.toContainEqual({
      table: "drive_items",
      column: "id",
      value: 5,
    });
  });

  test("skips the purge entirely when R2 is not configured", async () => {
    mockIsConfigured.mockReturnValue(false);
    mockListObjects.mockResolvedValue([]);
    __tableState.drive_items.rows = [
      {
        id: 8,
        partnership_id: 7,
        name: "uploads/7/old.jpg",
        metadata: null,
        deleted_at: daysAgo(200),
      },
    ];

    await startRetentionJobs();

    expect(
      __filterCalls.some(
        (call) => call.table === "drive_items" && call.column === "deleted_at"
      )
    ).toBe(false);
    expect(mockDeleteObjects).not.toHaveBeenCalled();
    expect(
      __eqCalls.filter((call) => call.table === "drive_items")
    ).toHaveLength(0);
  });

  test("retains the row when R2 deletes only part of the requested keys", async () => {
    mockListObjects.mockResolvedValue([]);
    mockDeleteObjects.mockImplementation(async (keys) =>
      keys.length === 2 ? 1 : keys.length
    );
    __tableState.drive_items.rows = [
      {
        id: 10,
        partnership_id: 7,
        name: "uploads/7/partial.jpg",
        metadata: { thumbnail: "uploads/7/partial_thumb.jpg" },
        deleted_at: daysAgo(100),
      },
      {
        id: 11,
        partnership_id: 7,
        name: "uploads/7/whole.jpg",
        metadata: null,
        deleted_at: daysAgo(100),
      },
    ];

    await startRetentionJobs();

    expect(logError).toHaveBeenCalledWith(
      expect.objectContaining({
        event: "retention.drive_tombstones.failed",
        itemId: 10,
      })
    );
    expect(__eqCalls).not.toContainEqual({
      table: "drive_items",
      column: "id",
      value: 10,
    });
    expect(__eqCalls).toContainEqual({
      table: "drive_items",
      column: "id",
      value: 11,
    });
  });

  test("retains the row when an R2 delete rejects and still purges the next tombstone", async () => {
    mockListObjects.mockResolvedValue([]);
    mockDeleteObjects.mockImplementation(async (keys) => {
      if (keys[0] === "uploads/7/rejected.jpg") throw new Error("R2 timeout");
      return keys.length;
    });
    __tableState.drive_items.rows = [
      {
        id: 12,
        partnership_id: 7,
        name: "uploads/7/rejected.jpg",
        metadata: null,
        deleted_at: daysAgo(100),
      },
      {
        id: 13,
        partnership_id: 7,
        name: "uploads/7/accepted.jpg",
        metadata: null,
        deleted_at: daysAgo(100),
      },
    ];

    await expect(startRetentionJobs()).resolves.toBeUndefined();

    expect(logError).toHaveBeenCalledWith(
      expect.objectContaining({
        event: "retention.drive_tombstones.failed",
        itemId: 12,
      })
    );
    expect(__eqCalls).not.toContainEqual({
      table: "drive_items",
      column: "id",
      value: 12,
    });
    expect(__eqCalls).toContainEqual({
      table: "drive_items",
      column: "id",
      value: 13,
    });
  });

  test("keeps the tombstone when the row delete fails and retries the R2 deletion on the next run", async () => {
    mockListObjects.mockResolvedValue([]);
    mockDeleteObjects.mockResolvedValue(1);
    __failDelete("drive_items", { message: "delete rejected", code: "XX000" });
    __tableState.drive_items.rows = [
      {
        id: 14,
        partnership_id: 7,
        name: "uploads/7/retry.jpg",
        metadata: null,
        deleted_at: daysAgo(100),
      },
    ];

    await expect(startRetentionJobs()).resolves.toBeUndefined();
    expect(logError).toHaveBeenCalledWith(
      expect.objectContaining({
        event: "retention.drive_tombstones.failed",
        itemId: 14,
      })
    );

    await expect(startRetentionJobs()).resolves.toBeUndefined();

    expect(mockDeleteObjects).toHaveBeenCalledTimes(2);
    expect(mockDeleteObjects).toHaveBeenNthCalledWith(1, [
      "uploads/7/retry.jpg",
    ]);
    expect(mockDeleteObjects).toHaveBeenNthCalledWith(2, [
      "uploads/7/retry.jpg",
    ]);
  });
});

describe("retentionJob - explicit outcomes", () => {
  let now;

  beforeEach(() => {
    jest.clearAllMocks();
    mockS3Send.mockImplementation(defaultMultipartSend);
    mockListObjects.mockImplementation(mockDefaultListObjects);
    mockDeleteObjects.mockResolvedValue(1);
    mockIsConfigured.mockReturnValue(true);
    adminSupabase.rpc.mockResolvedValue({ data: 0, error: null });
    __resetTables();
    now = Date.now();
  });

  afterEach(() => {
    stopRetentionJobs();
  });

  const daysAgo = (days) => new Date(now - days * 24 * 60 * 60 * 1000).toISOString();

  test("sweepExpiredNonces reports success and failure with the original error", async () => {
    await expect(sweepExpiredNonces()).resolves.toEqual({
      outcome: JOB_OUTCOMES.SUCCESS,
      deleted: 1,
    });

    __failDelete("request_nonces", { message: "nonce delete failed", name: "DbError" });

    await expect(sweepExpiredNonces()).resolves.toEqual({
      outcome: JOB_OUTCOMES.FAILURE,
      error: { message: "nonce delete failed", name: "DbError" },
    });
    expect(logError).toHaveBeenLastCalledWith(
      expect.objectContaining({
        event: "retention.nonces.failed",
        error: { message: "nonce delete failed", name: "DbError" },
      })
    );
  });

  test("sweepOldLogs reports partial failure when a table fails and still processes the rest", async () => {
    await expect(sweepOldLogs()).resolves.toEqual({
      outcome: JOB_OUTCOMES.SUCCESS,
    });

    __failDelete("logs_security_events", { message: "logs delete failed", name: "DbError" });

    await expect(sweepOldLogs()).resolves.toEqual({
      outcome: JOB_OUTCOMES.PARTIAL_FAILURE,
      failedTables: ["logs_security_events"],
    });
    expect(logError).toHaveBeenCalledWith(
      expect.objectContaining({
        event: "retention.logs.failed",
        table: "logs_security_events",
      })
    );
    expect(logInfo).toHaveBeenCalledWith("retention.logs", {
      table: "logs_notifications",
      deleted: 1,
    });
  });

  test("sweepStaleUserDevices reports success and failure", async () => {
    await expect(sweepStaleUserDevices()).resolves.toEqual({
      outcome: JOB_OUTCOMES.SUCCESS,
      deleted: 1,
    });

    adminSupabase.rpc.mockResolvedValue({
      data: null,
      error: { message: "rpc rejected", name: "RpcError" },
    });

    await expect(sweepStaleUserDevices()).resolves.toEqual({
      outcome: JOB_OUTCOMES.FAILURE,
      error: { message: "rpc rejected", name: "RpcError" },
    });
    expect(logError).toHaveBeenLastCalledWith(
      expect.objectContaining({ event: "retention.user_devices.failed" })
    );
  });

  test("sweepStaleMultipartUploads reports success, partial failure, failure and skip", async () => {
    await expect(sweepStaleMultipartUploads()).resolves.toEqual({
      outcome: JOB_OUTCOMES.SUCCESS,
      aborted: 1,
      failed: 0,
    });

    const stale = new Date(Date.now() - 72 * 3600 * 1000).toISOString();
    mockS3Send.mockImplementation(async (command) => {
      if (command._type === "list_multipart") {
        return {
          IsTruncated: false,
          Uploads: [
            { Key: "uploads/fail.jpg", UploadId: "1", Initiated: stale },
            { Key: "uploads/ok.jpg", UploadId: "2", Initiated: stale },
          ],
        };
      }
      if (command._type === "abort_multipart" && command.Key === "uploads/fail.jpg") {
        throw new Error("abort rejected");
      }
      return {};
    });

    await expect(sweepStaleMultipartUploads()).resolves.toEqual({
      outcome: JOB_OUTCOMES.PARTIAL_FAILURE,
      aborted: 1,
      failed: 1,
    });

    mockS3Send.mockRejectedValueOnce(new Error("list failed"));

    await expect(sweepStaleMultipartUploads()).resolves.toEqual({
      outcome: JOB_OUTCOMES.FAILURE,
      error: { message: "list failed", name: "Error" },
    });

    const savedKey = env.r2AccessKeyId;
    env.r2AccessKeyId = "";
    try {
      await expect(sweepStaleMultipartUploads()).resolves.toEqual({
        outcome: JOB_OUTCOMES.SKIPPED,
        reason: "r2_not_configured",
      });
    } finally {
      env.r2AccessKeyId = savedKey;
    }
  });

  test("fetchReferencedKeys distinguishes an empty result from a read error", async () => {
    __tableState.drive_items.rows = [];
    __tableState.user_profiles.rows = [];

    const empty = await fetchReferencedKeys();
    expect(empty).toBeInstanceOf(Set);
    expect(empty.size).toBe(0);

    __tableState.user_profiles.error = {
      message: "profile read failed",
      name: "DbError",
    };

    await expect(fetchReferencedKeys()).resolves.toBeNull();
  });

  test("sweepStaleOrphanObjects reports success, failure, failure on reference read and skip", async () => {
    await expect(sweepStaleOrphanObjects()).resolves.toEqual({
      outcome: JOB_OUTCOMES.SUCCESS,
      deleted: 1,
    });

    mockListObjects.mockRejectedValueOnce(new Error("r2 list failed"));

    await expect(sweepStaleOrphanObjects()).resolves.toEqual({
      outcome: JOB_OUTCOMES.FAILURE,
      error: { message: "r2 list failed", name: "Error" },
    });

    __tableState.drive_items.error = {
      message: "drive read failed",
      name: "DbError",
    };

    await expect(sweepStaleOrphanObjects()).resolves.toEqual({
      outcome: JOB_OUTCOMES.FAILURE,
      reason: "referenced_keys_unavailable",
    });
    expect(logError).toHaveBeenCalledWith(
      expect.objectContaining({
        event: "retention.r2_orphan.failed",
        source: "drive_items",
      })
    );

    const savedKey = env.r2AccessKeyId;
    env.r2AccessKeyId = "";
    try {
      await expect(sweepStaleOrphanObjects()).resolves.toEqual({
        outcome: JOB_OUTCOMES.SKIPPED,
        reason: "r2_not_configured",
      });
    } finally {
      env.r2AccessKeyId = savedKey;
    }
  });

  test("sweepExpiredInvitations reports success and failure", async () => {
    await expect(sweepExpiredInvitations()).resolves.toEqual({
      outcome: JOB_OUTCOMES.SUCCESS,
      deleted: 1,
    });

    __failDelete("partnerships", { message: "invite delete failed", name: "DbError" });

    await expect(sweepExpiredInvitations()).resolves.toEqual({
      outcome: JOB_OUTCOMES.FAILURE,
      error: { message: "invite delete failed", name: "DbError" },
    });
    expect(logError).toHaveBeenLastCalledWith(
      expect.objectContaining({ event: "retention.invitations.failed" })
    );
  });

  test("sweepSentNotifications reports success and failure", async () => {
    await expect(sweepSentNotifications()).resolves.toEqual({
      outcome: JOB_OUTCOMES.SUCCESS,
      deleted: 1,
    });

    __failDelete("notification_outbox", {
      message: "outbox delete failed",
      name: "DbError",
    });

    await expect(sweepSentNotifications()).resolves.toEqual({
      outcome: JOB_OUTCOMES.FAILURE,
      error: { message: "outbox delete failed", name: "DbError" },
    });
    expect(logError).toHaveBeenLastCalledWith(
      expect.objectContaining({ event: "retention.notification_outbox.failed" })
    );
  });

  test("sweepExpiredCancellations reports success and failure", async () => {
    await expect(sweepExpiredCancellations()).resolves.toEqual({
      outcome: JOB_OUTCOMES.SUCCESS,
      reverted: 0,
    });

    adminSupabase.rpc.mockResolvedValue({
      data: null,
      error: { message: "rpc failed", name: "RpcError" },
    });

    await expect(sweepExpiredCancellations()).resolves.toEqual({
      outcome: JOB_OUTCOMES.FAILURE,
      error: { message: "rpc failed", name: "RpcError" },
    });
    expect(logError).toHaveBeenLastCalledWith(
      expect.objectContaining({ event: "retention.cancellations.failed" })
    );
  });

  test("sweepExpiredDriveTombstones reports success, partial failure, failure and skip", async () => {
    mockListObjects.mockResolvedValue([]);
    mockDeleteObjects.mockResolvedValue(1);
    __tableState.drive_items.rows = [
      {
        id: 1,
        partnership_id: 7,
        name: "uploads/7/old.jpg",
        metadata: null,
        deleted_at: daysAgo(100),
      },
    ];

    await expect(sweepExpiredDriveTombstones()).resolves.toEqual({
      outcome: JOB_OUTCOMES.SUCCESS,
      purged: 1,
      failed: 0,
    });

    mockDeleteObjects.mockImplementation(async (keys) =>
      keys[0] === "uploads/7/bad.jpg" ? 0 : keys.length
    );
    __tableState.drive_items.rows = [
      {
        id: 2,
        partnership_id: 7,
        name: "uploads/7/bad.jpg",
        metadata: null,
        deleted_at: daysAgo(100),
      },
      {
        id: 3,
        partnership_id: 7,
        name: "uploads/7/good.jpg",
        metadata: null,
        deleted_at: daysAgo(100),
      },
    ];

    await expect(sweepExpiredDriveTombstones()).resolves.toEqual({
      outcome: JOB_OUTCOMES.PARTIAL_FAILURE,
      purged: 1,
      failed: 1,
    });

    __tableState.drive_items.error = {
      message: "tombstone read failed",
      name: "DbError",
    };

    await expect(sweepExpiredDriveTombstones()).resolves.toEqual({
      outcome: JOB_OUTCOMES.FAILURE,
      error: { message: "tombstone read failed", name: "AppError" },
      source: "drive_items",
    });

    mockIsConfigured.mockReturnValue(false);

    await expect(sweepExpiredDriveTombstones()).resolves.toEqual({
      outcome: JOB_OUTCOMES.SKIPPED,
      reason: "r2_not_configured",
    });
  });
});

describe("retentionJob - Sentry cron monitoring", () => {
  const sixHour = { type: "interval", value: 6, unit: "hour" };
  const twentyFourHour = { type: "interval", value: 24, unit: "hour" };
  const expectedMonitors = {
    "retention-expired-nonces": {
      schedule: sixHour,
      checkinMargin: 5,
      maxRuntime: 10,
      timezone: "UTC",
    },
    "retention-old-logs": {
      schedule: twentyFourHour,
      checkinMargin: 10,
      maxRuntime: 30,
      timezone: "UTC",
    },
    "retention-stale-user-devices": {
      schedule: twentyFourHour,
      checkinMargin: 10,
      maxRuntime: 15,
      timezone: "UTC",
    },
    "retention-stale-multipart-uploads": {
      schedule: sixHour,
      checkinMargin: 5,
      maxRuntime: 15,
      timezone: "UTC",
    },
    "retention-stale-orphan-objects": {
      schedule: sixHour,
      checkinMargin: 5,
      maxRuntime: 30,
      timezone: "UTC",
    },
    "retention-expired-invitations": {
      schedule: sixHour,
      checkinMargin: 5,
      maxRuntime: 10,
      timezone: "UTC",
    },
    "retention-sent-notifications": {
      schedule: twentyFourHour,
      checkinMargin: 10,
      maxRuntime: 15,
      timezone: "UTC",
    },
    "retention-expired-cancellations": {
      schedule: sixHour,
      checkinMargin: 5,
      maxRuntime: 10,
      timezone: "UTC",
    },
    "retention-expired-drive-tombstones": {
      schedule: twentyFourHour,
      checkinMargin: 15,
      maxRuntime: 60,
      timezone: "UTC",
    },
  };
  const sixHoursMs = 6 * 60 * 60 * 1000;
  const twentyFourHoursMs = 24 * 60 * 60 * 1000;

  beforeEach(() => {
    jest.clearAllMocks();
    mockS3Send.mockImplementation(defaultMultipartSend);
    mockListObjects.mockImplementation(mockDefaultListObjects);
    mockDeleteObjects.mockResolvedValue(1);
    mockIsConfigured.mockReturnValue(true);
    adminSupabase.rpc.mockResolvedValue({ data: 0, error: null });
    __resetTables();
  });

  afterEach(() => {
    stopRetentionJobs();
  });

  test("wraps all nine startup jobs with their monitor slug and schedule", async () => {
    await startRetentionJobs();

    expect(mockCaptureCheckIn).toHaveBeenCalledTimes(18);
    for (const [slug, monitorConfig] of Object.entries(expectedMonitors)) {
      const calls = mockCaptureCheckIn.mock.calls.filter(
        ([checkIn]) => checkIn.monitorSlug === slug
      );
      expect(calls).toHaveLength(2);
      expect(calls[0][0]).toEqual({
        monitorSlug: slug,
        status: "in_progress",
      });
      expect(calls[0][1]).toEqual(monitorConfig);
      expect(calls[1][0]).toEqual(
        expect.objectContaining({
          monitorSlug: slug,
          status: "ok",
          checkInId: "check-in-1",
          duration: expect.any(Number),
        })
      );
      expect(calls[1][1]).toBeUndefined();
    }
  });

  test("keeps the existing intervals and monitors each periodic execution", async () => {
    const scheduled = [];
    jest.spyOn(global, "setInterval").mockImplementation((fn, ms) => {
      scheduled.push({ fn, ms });
      return scheduled.length;
    });
    const clearIntervalSpy = jest
      .spyOn(global, "clearInterval")
      .mockImplementation(() => {});

    await startRetentionJobs();

    expect(scheduled.map(({ ms }) => ms)).toEqual([
      sixHoursMs,
      twentyFourHoursMs,
      twentyFourHoursMs,
      sixHoursMs,
      sixHoursMs,
      sixHoursMs,
      twentyFourHoursMs,
      sixHoursMs,
      twentyFourHoursMs,
    ]);

    mockCaptureCheckIn.mockClear();
    await Promise.all(scheduled.map(({ fn }) => fn()));

    expect(mockCaptureCheckIn).toHaveBeenCalledTimes(18);
    for (const slug of Object.keys(expectedMonitors)) {
      const statuses = mockCaptureCheckIn.mock.calls
        .filter(([checkIn]) => checkIn.monitorSlug === slug)
        .map(([checkIn]) => checkIn.status);
      expect(statuses).toEqual(["in_progress", "ok"]);
    }

    stopRetentionJobs();
    expect(clearIntervalSpy.mock.calls.map(([id]) => id)).toEqual([
      1, 2, 3, 4, 5, 6, 7, 8, 9,
    ]);
  });

  test("reports a failed periodic execution as an error check-in", async () => {
    const scheduled = [];
    jest.spyOn(global, "setInterval").mockImplementation((fn, ms) => {
      scheduled.push({ fn, ms });
      return scheduled.length;
    });
    jest.spyOn(global, "clearInterval").mockImplementation(() => {});

    await startRetentionJobs();
    mockCaptureCheckIn.mockClear();
    __failDelete("request_nonces", { message: "delete failed", name: "DbError" });

    await scheduled[0].fn();

    expect(
      mockCaptureCheckIn.mock.calls.map(([checkIn]) => [
        checkIn.monitorSlug,
        checkIn.status,
      ])
    ).toEqual([
      ["retention-expired-nonces", "in_progress"],
      ["retention-expired-nonces", "error"],
    ]);
  });
});

