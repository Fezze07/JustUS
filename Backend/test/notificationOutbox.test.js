const mockOutbox = {
  nextId: 1,
  rows: [],
};

function cloneRow(row) {
  return row ? { ...row, payload: row.payload ? { ...row.payload } : {} } : null;
}

function mockOutboxBuilder() {
  const state = {
    op: "select",
    payload: null,
    eqFilters: [],
    onConflict: null,
    ignoreDuplicates: false,
    singleMode: null,
  };

  const matchRow = (row) => state.eqFilters.every(([col, val]) => row[col] === val);

  const execute = () => {
    if (state.op === "insert") {
      if (
        state.payload.idempotency_key &&
        mockOutbox.rows.some((r) => r.idempotency_key === state.payload.idempotency_key)
      ) {
        return { data: null, error: { code: "23505", message: "duplicate idempotency_key" } };
      }
      const created = {
        id: mockOutbox.nextId++,
        created_at: new Date().toISOString(),
        updated_at: new Date().toISOString(),
        next_attempt_at: new Date().toISOString(),
        ...state.payload,
      };
      mockOutbox.rows.push(created);
      return { data: cloneRow(created), error: null };
    }

    if (state.op === "upsert") {
      const existing = state.payload.idempotency_key
        ? mockOutbox.rows.find((r) => r.idempotency_key === state.payload.idempotency_key)
        : null;
      if (existing && state.ignoreDuplicates) {
        return { data: null, error: null };
      }
      const created = {
        id: mockOutbox.nextId++,
        created_at: new Date().toISOString(),
        updated_at: new Date().toISOString(),
        next_attempt_at: new Date().toISOString(),
        ...state.payload,
      };
      mockOutbox.rows.push(created);
      return { data: cloneRow(created), error: null };
    }

    if (state.op === "update") {
      const matched = mockOutbox.rows.filter(matchRow);
      matched.forEach((row) => {
        Object.assign(row, state.payload, { updated_at: new Date().toISOString() });
      });
      const first = matched[0] ? cloneRow(matched[0]) : null;
      return { data: state.singleMode ? first : matched.map(cloneRow), error: null };
    }

    const found = mockOutbox.rows.filter(matchRow).map(cloneRow);
    if (state.singleMode) {
      return { data: found[0] ?? null, error: null };
    }
    return { data: found, error: null };
  };

  const builder = {
    insert(row) {
      state.op = "insert";
      state.payload = { ...row };
      return builder;
    },
    upsert(row, opts = {}) {
      state.op = "upsert";
      state.payload = { ...row };
      state.onConflict = opts.onConflict ?? null;
      state.ignoreDuplicates = Boolean(opts.ignoreDuplicates);
      return builder;
    },
    update(patch) {
      state.op = "update";
      state.payload = { ...patch };
      return builder;
    },
    select() {
      return builder;
    },
    eq(col, val) {
      state.eqFilters.push([col, val]);
      return builder;
    },
    single() {
      state.singleMode = "single";
      return builder;
    },
    maybeSingle() {
      state.singleMode = "maybeSingle";
      return builder;
    },
    then(resolve) {
      resolve(execute());
    },
  };

  return builder;
}

function enqueueFromMockOutbox({
  p_receiver_id,
  p_sender_id = null,
  p_type = "partner",
  p_notification_key,
  p_payload = {},
  p_idempotency_key = null,
  p_max_attempts = 5,
  p_next_attempt_at = null,
}) {
  if (p_notification_key === "answerReminder" && p_sender_id == null) {
    return { data: null, error: { message: "answerReminder requires a sender" } };
  }

  if (p_idempotency_key) {
    const existing = mockOutbox.rows.find(
      (row) => row.idempotency_key === p_idempotency_key
    );
    if (existing) {
      return {
        data: {
          job: cloneRow(existing),
          deduplicated: true,
          ...(existing.notification_key === "answerReminder" && {
            available_at: new Date(
              new Date(existing.created_at).getTime() + 30 * 60_000
            ).toISOString(),
          }),
        },
        error: null,
      };
    }
  }

  if (p_notification_key === "answerReminder") {
    const last = mockOutbox.rows
      .filter(
        (row) =>
          row.notification_key === "answerReminder" && row.sender_id === p_sender_id
      )
      .sort((a, b) => new Date(b.created_at) - new Date(a.created_at))[0];
    if (last) {
      const availableAtMs = new Date(last.created_at).getTime() + 30 * 60_000;
      if (Date.now() < availableAtMs) {
        return {
          data: {
            job: null,
            deduplicated: false,
            cooldown: true,
            available_at: new Date(availableAtMs).toISOString(),
          },
          error: null,
        };
      }
    }
  }

  const createdAt = new Date().toISOString();
  const created = {
    id: mockOutbox.nextId++,
    receiver_id: p_receiver_id,
    sender_id: p_sender_id,
    type: p_type,
    notification_key: p_notification_key,
    payload: p_payload ? { ...p_payload } : {},
    idempotency_key: p_idempotency_key,
    status: "pending",
    attempts: 0,
    max_attempts: p_max_attempts,
    next_attempt_at: p_next_attempt_at || createdAt,
    created_at: createdAt,
    updated_at: createdAt,
  };
  mockOutbox.rows.push(created);
  return {
    data: {
      job: cloneRow(created),
      deduplicated: false,
      ...(p_notification_key === "answerReminder" && {
        available_at: new Date(
          new Date(createdAt).getTime() + 30 * 60_000
        ).toISOString(),
      }),
    },
    error: null,
  };
}

function claimFromMockOutbox({ p_worker_id, p_limit = 10, p_lease_seconds = 60 }) {
  const nowMs = Date.now();

  for (const row of mockOutbox.rows) {
    if (
      row.status === "processing" &&
      row.locked_until &&
      new Date(row.locked_until).getTime() <= nowMs
    ) {
      if (row.attempts >= row.max_attempts) {
        row.status = "exhausted";
        row.exhausted_at = row.exhausted_at || new Date(nowMs).toISOString();
        row.last_error = row.last_error || "Worker lease expired after max attempts";
      } else {
        row.status = "pending";
        row.next_attempt_at = new Date(nowMs).toISOString();
        row.last_error = row.last_error || "Worker lease expired; recovered for retry";
      }
      row.locked_at = null;
      row.locked_until = null;
      row.locked_by = null;
    }
  }

  const due = mockOutbox.rows
    .filter(
      (row) =>
        row.status === "pending" && new Date(row.next_attempt_at).getTime() <= nowMs
    )
    .sort((a, b) => new Date(a.next_attempt_at) - new Date(b.next_attempt_at) || a.id - b.id)
    .slice(0, p_limit);

  const leaseUntil = new Date(nowMs + p_lease_seconds * 1000).toISOString();
  const lockedAt = new Date(nowMs).toISOString();

  return due.map((row) => {
    row.status = "processing";
    row.attempts += 1;
    row.locked_at = lockedAt;
    row.locked_until = leaseUntil;
    row.locked_by = p_worker_id;
    return cloneRow(row);
  });
}

const mockLogError = jest.fn().mockResolvedValue(undefined);
const mockLogInfo = jest.fn();
const mockSendNotificationToUser = jest.fn();
const mockRpc = jest.fn((fnName, params) => {
  if (fnName === "notification_outbox_claim") {
    return Promise.resolve({ data: claimFromMockOutbox(params), error: null });
  }
  if (fnName === "notification_outbox_enqueue") {
    return Promise.resolve(enqueueFromMockOutbox(params));
  }
  return Promise.resolve({ data: null, error: null });
});

jest.mock("../all_imports", () => ({
  adminSupabase: {
    from: (table) => {
      if (table === "notification_outbox") return mockOutboxBuilder();
      throw new Error(`Unexpected table ${table}`);
    },
    rpc: (...args) => mockRpc(...args),
  },
  assertDbSuccess: (result) => {
    if (result?.error) throw new Error(result.error.message ?? "db error");
    return result?.data ?? null;
  },
  logError: (...args) => mockLogError(...args),
  logInfo: (...args) => mockLogInfo(...args),
  sendNotificationToUser: (...args) => mockSendNotificationToUser(...args),
}));

const {
  computeBackoffMs,
  enqueueNotification,
  claimOutboxBatch,
  processOutboxJob,
} = require("../features/notifications/notificationOutbox.service");
const {
  runNotificationWorkerOnce,
  drainNotificationOutbox,
  startNotificationWorker,
  stopNotificationWorker,
  triggerNotificationWorker,
  getNotificationWorkerState,
} = require("../features/notifications/notificationWorker");

beforeEach(async () => {
  await stopNotificationWorker();
  mockOutbox.nextId = 1;
  mockOutbox.rows = [];
  mockLogError.mockReset();
  mockLogInfo.mockReset();
  mockSendNotificationToUser.mockReset();
  mockRpc.mockClear();
});

afterEach(async () => {
  await stopNotificationWorker();
});

describe("notification outbox persistence, claiming, backoff and exhaustion", () => {
  test("computes bounded exponential backoff per attempt", () => {
    expect(computeBackoffMs(1, 5_000, 60_000)).toBe(5_000);
    expect(computeBackoffMs(2, 5_000, 60_000)).toBe(10_000);
    expect(computeBackoffMs(3, 5_000, 60_000)).toBe(20_000);
    expect(computeBackoffMs(10, 5_000, 60_000)).toBe(60_000);
  });

  test("deduplicates repeated enqueue calls with the same idempotencyKey while allowing null keys", async () => {
    const first = await enqueueNotification({
      receiverId: 77,
      senderId: 42,
      notificationKey: "driveItemAdded",
      payload: { notificationKey: "driveItemAdded" },
      idempotencyKey: "drive-item:99",
    });
    const duplicate = await enqueueNotification({
      receiverId: 77,
      senderId: 42,
      notificationKey: "driveItemAdded",
      payload: { notificationKey: "driveItemAdded" },
      idempotencyKey: "drive-item:99",
    });

    const tapOne = await enqueueNotification({
      receiverId: 77,
      senderId: 42,
      notificationKey: "missyou",
    });
    const tapTwo = await enqueueNotification({
      receiverId: 77,
      senderId: 42,
      notificationKey: "missyou",
    });

    expect(first.deduplicated).toBe(false);
    expect(duplicate.deduplicated).toBe(true);
    expect(duplicate.job.id).toBe(first.job.id);
    expect(tapOne.job.id).not.toBe(tapTwo.job.id);
    expect(mockOutbox.rows).toHaveLength(3);
  });

  test("enforces the answerReminder cooldown per sender and returns available_at", async () => {
    const first = await enqueueNotification({
      receiverId: 77,
      senderId: 42,
      notificationKey: "answerReminder",
    });
    const second = await enqueueNotification({
      receiverId: 88,
      senderId: 42,
      notificationKey: "answerReminder",
    });
    const otherSender = await enqueueNotification({
      receiverId: 77,
      senderId: 43,
      notificationKey: "answerReminder",
    });

    expect(first.cooldown).toBe(false);
    expect(first.availableAt).toBeTruthy();
    expect(second).toMatchObject({
      cooldown: true,
      job: null,
      deduplicated: false,
      availableAt: first.availableAt,
    });
    expect(otherSender.cooldown).toBe(false);
    expect(mockOutbox.rows).toHaveLength(2);
  });

  test("resolves a repeated answerReminder idempotency key before the cooldown", async () => {
    const first = await enqueueNotification({
      receiverId: 77,
      senderId: 42,
      notificationKey: "answerReminder",
      idempotencyKey: "reminder:1",
    });
    const duplicate = await enqueueNotification({
      receiverId: 88,
      senderId: 42,
      notificationKey: "answerReminder",
      idempotencyKey: "reminder:1",
    });

    expect(duplicate.deduplicated).toBe(true);
    expect(duplicate.cooldown).toBe(false);
    expect(duplicate.job.id).toBe(first.job.id);
    expect(mockOutbox.rows).toHaveLength(1);
  });

  test("propagates the uploadId from the outbox payload into enqueue and delivery logs", async () => {
    const { job } = await enqueueNotification({
      receiverId: 77,
      senderId: 42,
      notificationKey: "driveItemAdded",
      payload: { notificationKey: "driveItemAdded", uploadId: "upload-abc" },
      idempotencyKey: "drive-item:upload-abc",
    });

    expect(mockLogInfo).toHaveBeenCalledWith(
      "notification.outbox_enqueued",
      expect.objectContaining({ job_id: job.id, upload_id: "upload-abc" })
    );

    mockSendNotificationToUser.mockResolvedValueOnce({
      success: true,
      delivered: 1,
      failed: 0,
      invalidInstallationsRemoved: 0,
      deviceCount: 1,
      configured: true,
    });

    await runNotificationWorkerOnce({ workerId: "worker-upload" });

    expect(mockLogInfo).toHaveBeenCalledWith(
      "notification.outbox_sent",
      expect.objectContaining({ job_id: job.id, upload_id: "upload-abc" })
    );
  });

  test("concurrent workers do not claim the same active job", async () => {
    await enqueueNotification({ receiverId: 77, notificationKey: "missyou" });
    await enqueueNotification({ receiverId: 77, notificationKey: "moodUpdated" });

    const [batchA, batchB] = await Promise.all([
      claimOutboxBatch({ workerId: "worker-a", limit: 5, leaseSeconds: 60 }),
      claimOutboxBatch({ workerId: "worker-b", limit: 5, leaseSeconds: 60 }),
    ]);

    expect(batchA).toHaveLength(2);
    expect(batchB).toHaveLength(0);
    expect(mockOutbox.rows.every((r) => r.locked_by === "worker-a")).toBe(true);
  });

  test("retries transient delivery failures with backoff and exhausts at maxAttempts", async () => {
    const { job } = await enqueueNotification({
      receiverId: 77,
      senderId: 42,
      notificationKey: "missyou",
      payload: { notificationKey: "missyou", senderId: 42 },
      maxAttempts: 2,
    });

    mockSendNotificationToUser
      .mockRejectedValueOnce(new Error("FCM temporary 503"))
      .mockResolvedValueOnce({
        success: false,
        delivered: 0,
        failed: 1,
        invalidInstallationsRemoved: 0,
        deviceCount: 1,
        configured: true,
      });

    const firstPass = await runNotificationWorkerOnce({
      workerId: "worker-1",
      baseBackoffMs: 1_000,
    });
    expect(firstPass).toEqual({ claimed: 1, sent: 0, retried: 1, exhausted: 0 });
    expect(mockOutbox.rows[0]).toMatchObject({
      id: job.id,
      status: "pending",
      attempts: 1,
      last_error: "FCM temporary 503",
      locked_by: null,
    });

    // Advance eligibility as if backoff elapsed
    mockOutbox.rows[0].next_attempt_at = new Date(Date.now() - 10).toISOString();

    const secondPass = await runNotificationWorkerOnce({
      workerId: "worker-1",
      baseBackoffMs: 1_000,
    });
    expect(secondPass).toEqual({ claimed: 1, sent: 0, retried: 0, exhausted: 1 });
    expect(mockOutbox.rows[0]).toMatchObject({
      id: job.id,
      status: "exhausted",
      attempts: 2,
      last_error: "FCM delivery failed for 1 device(s)",
    });
    expect(mockOutbox.rows[0].exhausted_at).toBeTruthy();
    expect(mockLogError).toHaveBeenCalledWith(
      expect.objectContaining({ event: "notification.outbox_exhausted", job_id: job.id })
    );
  });

  test("marks permanent non-error outcomes (no devices, unconfigured, only invalid FIDs) as sent without retrying", async () => {
    await enqueueNotification({ receiverId: 77, notificationKey: "noDevices" });
    await enqueueNotification({ receiverId: 77, notificationKey: "unconfigured" });
    await enqueueNotification({ receiverId: 77, notificationKey: "deadFidOnly" });

    mockSendNotificationToUser
      .mockResolvedValueOnce({ success: true, delivered: 0, failed: 0, invalidInstallationsRemoved: 0, deviceCount: 0, configured: true })
      .mockResolvedValueOnce({ success: false, delivered: 0, failed: 0, invalidInstallationsRemoved: 0, deviceCount: 1, configured: false })
      .mockResolvedValueOnce({ success: false, delivered: 0, failed: 1, invalidInstallationsRemoved: 1, deviceCount: 1, configured: true });

    const summary = await drainNotificationOutbox({ workerId: "worker-1", batchSize: 10 });

    expect(summary).toEqual({ claimed: 3, sent: 3, retried: 0, exhausted: 0 });
    expect(mockOutbox.rows.every((r) => r.status === "sent")).toBe(true);
  });

  test("recovers expired processing leases and ignores stale worker completion", async () => {
    await enqueueNotification({ receiverId: 77, notificationKey: "missyou" });

    const [staleClaim] = await claimOutboxBatch({ workerId: "worker-crashed" });
    mockOutbox.rows[0].locked_until = new Date(Date.now() - 5_000).toISOString();

    mockSendNotificationToUser.mockResolvedValueOnce({
      success: true,
      delivered: 1,
      failed: 0,
      invalidInstallationsRemoved: 0,
      deviceCount: 1,
      configured: true,
    });

    const summary = await runNotificationWorkerOnce({ workerId: "worker-healthy" });
    expect(summary).toEqual({ claimed: 1, sent: 1, retried: 0, exhausted: 0 });
    expect(mockOutbox.rows[0]).toMatchObject({ status: "sent", attempts: 2 });

    // Stale worker finishing later must not clobber the already-sent row
    await processOutboxJob(staleClaim, {
      workerId: "worker-crashed",
      deliver: jest.fn().mockRejectedValue(new Error("late failure")),
    });
    expect(mockOutbox.rows[0].status).toBe("sent");
    expect(mockOutbox.rows[0].last_error).toBeNull();
  });

  test("drains persisted backlog on worker startup and stops cleanly via lifecycle", async () => {
    await enqueueNotification({ receiverId: 77, notificationKey: "missyou" });
    mockSendNotificationToUser.mockResolvedValue({
      success: true,
      delivered: 1,
      failed: 0,
      invalidInstallationsRemoved: 0,
      deviceCount: 1,
      configured: true,
    });

    triggerNotificationWorker();
    expect(mockSendNotificationToUser).not.toHaveBeenCalled();

    await startNotificationWorker({ workerId: "worker-boot", pollIntervalMs: 60_000 });
    expect(mockSendNotificationToUser).toHaveBeenCalledTimes(1);
    expect(mockOutbox.rows[0].status).toBe("sent");
    expect(getNotificationWorkerState()).toMatchObject({
      running: true,
      workerId: "worker-boot",
      hasTimer: true,
    });

    await stopNotificationWorker();
    expect(getNotificationWorkerState()).toMatchObject({
      running: false,
      hasTimer: false,
      inFlight: false,
    });
  });
});
