// In-memory stand-in for the `user_devices` table so the delete predicate can be
// exercised as behaviour (a filtered delete), not as a mocked call chain.
const mockDb = { rows: [], outbox: [] };

const handleOutboxQuery = (state, builder, filters) => ({
  insert: (row) => {
    state.op = "insert";
    state.payload = { id: mockDb.outbox.length + 1, ...row };
    return builder;
  },
  single: () => builder,
  maybeSingle: () => {
    state.single = true;
    return builder;
  },
  order: (column, { ascending } = {}) => {
    state.order = { column, ascending: ascending !== false };
    return builder;
  },
  limit: (count) => {
    state.limit = count;
    return builder;
  },
  then: (resolve) => {
    if (state.op === "insert") {
      mockDb.outbox.push(state.payload);
      return resolve({ data: state.payload, error: null });
    }
    let rows = mockDb.outbox.filter((row) =>
      filters.eq.every(([column, value]) => row[column] === value)
    );
    if (state.order) {
      const { column, ascending } = state.order;
      rows = [...rows].sort((a, b) => {
        const diff = new Date(a[column]).getTime() - new Date(b[column]).getTime();
        return ascending ? diff : -diff;
      });
    }
    if (state.limit) rows = rows.slice(0, state.limit);
    return resolve({ data: state.single ? (rows[0] ?? null) : rows, error: null });
  },
});

const mockQueryBuilder = (table) => {
  const filters = { eq: [], in: [] };
  let deleting = false;
  const outboxState = {
    op: "select",
    payload: null,
    order: null,
    limit: null,
    single: false,
  };
  const builder = {
    delete: () => {
      deleting = true;
      return builder;
    },
    select: () => builder,
    not: () => builder,
    eq: (column, value) => {
      filters.eq.push([column, value]);
      return builder;
    },
    in: (column, values) => {
      filters.in.push([column, values]);
      return builder;
    },
    ...(table === "notification_outbox"
      ? handleOutboxQuery(outboxState, null, filters)
      : {
          then: (resolve) => {
            if (table !== "user_devices") return resolve({ data: null, error: null });
            const matches = (row) =>
              filters.eq.every(([column, value]) => row[column] === value) &&
              filters.in.every(([column, values]) => values.includes(row[column]));
            if (!deleting) {
              return resolve({ data: mockDb.rows.filter(matches), error: null });
            }
            const deleted = mockDb.rows.filter(matches);
            mockDb.rows = mockDb.rows.filter((row) => !matches(row));
            resolve({ data: deleted, error: null });
          },
        }),
  };
  if (table === "notification_outbox") {
    Object.assign(builder, handleOutboxQuery(outboxState, builder, filters));
  }
  return builder;
};

const mockSendMulticast = jest.fn();
const mockGetPartnerId = jest.fn();
const mockGetCancellationPartnerId = jest.fn();
const mockLogNotification = jest.fn();
const mockTriggerNotificationWorker = jest.fn();

jest.mock("../features/notifications/notificationWorker", () => ({
  triggerNotificationWorker: (...args) => mockTriggerNotificationWorker(...args),
}));

jest.mock("../all_imports", () => ({
  adminSupabase: {
    from: (table) => mockQueryBuilder(table),
    rpc: (fnName, params) => {
      if (fnName !== "notification_outbox_enqueue") {
        return Promise.resolve({ data: null, error: null });
      }
      if (params.p_notification_key === "answerReminder" && params.p_sender_id == null) {
        return Promise.resolve({
          data: null,
          error: { message: "answerReminder requires a sender" },
        });
      }
      if (params.p_idempotency_key) {
        const existing = mockDb.outbox.find(
          (row) => row.idempotency_key === params.p_idempotency_key
        );
        if (existing) {
          return Promise.resolve({
            data: { job: { ...existing }, deduplicated: true },
            error: null,
          });
        }
      }
      if (params.p_notification_key === "answerReminder") {
        const last = mockDb.outbox
          .filter(
            (row) =>
              row.notification_key === "answerReminder" &&
              row.sender_id === params.p_sender_id
          )
          .sort((a, b) => new Date(b.created_at) - new Date(a.created_at))[0];
        if (last) {
          const availableAtMs = new Date(last.created_at).getTime() + 30 * 60_000;
          if (Date.now() < availableAtMs) {
            return Promise.resolve({
              data: {
                job: null,
                deduplicated: false,
                cooldown: true,
                available_at: new Date(availableAtMs).toISOString(),
              },
              error: null,
            });
          }
        }
      }
      const createdAt = new Date().toISOString();
      const job = {
        id: mockDb.outbox.length + 1,
        receiver_id: params.p_receiver_id,
        sender_id: params.p_sender_id,
        type: params.p_type,
        notification_key: params.p_notification_key,
        payload: params.p_payload,
        idempotency_key: params.p_idempotency_key,
        status: "pending",
        attempts: 0,
        max_attempts: params.p_max_attempts,
        created_at: createdAt,
      };
      mockDb.outbox.push(job);
      return Promise.resolve({
        data: {
          job,
          deduplicated: false,
          ...(params.p_notification_key === "answerReminder" && {
            available_at: new Date(
              new Date(createdAt).getTime() + 30 * 60_000
            ).toISOString(),
          }),
        },
        error: null,
      });
    },
  },
  sendMulticastNotification: (...args) => mockSendMulticast(...args),
  assertDbSuccess: (result) => {
    if (result?.error) throw new Error(result.error.message ?? "db error");
    return result?.data ?? null;
  },
  getPartnerId: (...args) => mockGetPartnerId(...args),
  getCancellationPartnerId: (...args) => mockGetCancellationPartnerId(...args),
  logNotification: (...args) => mockLogNotification(...args),
  AppError: jest.requireActual("../core/errors/AppError").AppError,
}));

const {
  deleteInvalidInstallations,
  dispatchNotification,
  getReminderCooldown,
  resolveNotificationTarget,
  sendNotificationToUser,
} = require("../features/notifications/notification.service");
const {
  deliverToBatches,
} = require("../features/notifications/notification.utils");

beforeEach(() => {
  mockDb.rows = [];
  mockDb.outbox = [];
  mockSendMulticast.mockReset();
  mockGetPartnerId.mockReset();
  mockGetCancellationPartnerId.mockReset();
  mockLogNotification.mockReset();
  mockTriggerNotificationWorker.mockReset();
});

describe("deleteInvalidInstallations user scoping", () => {
  test("leaves an installation reassigned to another user untouched", async () => {
    const row = { id: 1, user_id: 2, installation_id: "fid-shared" };
    mockDb.rows = [{ ...row }];

    const removed = await deleteInvalidInstallations(1, ["fid-shared"]);

    expect(removed).toBe(1);
    expect(mockDb.rows).toEqual([row]);
  });

  test("deletes the row when the installation still belongs to the caller", async () => {
    mockDb.rows = [
      { id: 1, user_id: 1, installation_id: "fid-mine" },
      { id: 2, user_id: 2, installation_id: "fid-other" },
    ];

    await deleteInvalidInstallations(1, ["fid-mine"]);

    expect(mockDb.rows).toEqual([{ id: 2, user_id: 2, installation_id: "fid-other" }]);
  });

  test("returns 0 without querying when every installation id is falsy", async () => {
    expect(await deleteInvalidInstallations(1, [])).toBe(0);
    expect(await deleteInvalidInstallations(1, [null, undefined, ""])).toBe(0);
  });
});

describe("resolveNotificationTarget receiver authorization", () => {
  test("rejects a partnerless sender instead of trusting the body receiverId", async () => {
    mockGetPartnerId.mockResolvedValueOnce(null);

    await expect(
      dispatchNotification({
        type: "missyou",
        senderId: 1,
        payload: { notificationKey: "missyou", receiverId: 77 },
      }),
    ).rejects.toMatchObject({ code: "AUTH-FAIL-004", status: 403 });
    expect(mockLogNotification).not.toHaveBeenCalled();
    expect(mockDb.outbox).toHaveLength(0);
  });

  test("dispatchNotification persists an outbox job without calling FCM synchronously", async () => {
    mockGetPartnerId.mockResolvedValueOnce(77);

    const queued = await dispatchNotification({
      type: "partner",
      senderId: 42,
      payload: { notificationKey: "missyou", params: { partnerName: "Alex" } },
    });

    expect(queued).toEqual({
      queued: true,
      deduplicated: false,
      jobId: 1,
      status: "pending",
    });
    expect(mockDb.outbox).toHaveLength(1);
    expect(mockDb.outbox[0]).toMatchObject({
      receiver_id: 77,
      sender_id: 42,
      type: "partner",
      notification_key: "missyou",
      status: "pending",
    });
    expect(mockSendMulticast).not.toHaveBeenCalled();
  });

  test("resolves the receiver from the partnership, not from the body", async () => {
    mockGetPartnerId.mockResolvedValue(42);

    await expect(
      resolveNotificationTarget(
        "missyou",
        { notificationKey: "missyou", receiverId: 42 },
        1,
      ),
    ).resolves.toMatchObject({ receiverId: 42 });

    await expect(
      resolveNotificationTarget(
        "missyou",
        { notificationKey: "missyou", receiverId: 77 },
        1,
      ),
    ).rejects.toMatchObject({ code: "AUTH-FAIL-004" });
  });
});

describe("dispatchNotification answerReminder cooldown", () => {
  const reminder = () => ({
    type: "partner",
    senderId: 42,
    payload: { notificationKey: "answerReminder" },
  });

  test("returns the database available_at and wakes the worker only for a new job", async () => {
    mockGetPartnerId.mockResolvedValue(77);

    const queued = await dispatchNotification(reminder());

    expect(queued).toMatchObject({ queued: true, deduplicated: false, jobId: 1 });
    expect(queued.availableAt).toBeTruthy();
    expect(mockTriggerNotificationWorker).toHaveBeenCalledTimes(1);
  });

  test("returns a cooldown result without inserting or waking the worker", async () => {
    mockGetPartnerId.mockResolvedValue(77);
    const first = await dispatchNotification(reminder());
    mockTriggerNotificationWorker.mockClear();

    const second = await dispatchNotification(reminder());

    expect(second).toEqual({
      queued: false,
      deduplicated: false,
      jobId: null,
      status: null,
      availableAt: first.availableAt,
      cooldown: true,
    });
    expect(mockDb.outbox).toHaveLength(1);
    expect(mockTriggerNotificationWorker).not.toHaveBeenCalled();
  });

  test("a deduplicated reminder keeps the original job and does not wake the worker", async () => {
    mockGetPartnerId.mockResolvedValue(77);
    const first = await dispatchNotification({
      ...reminder(),
      idempotencyKey: "reminder:1",
    });
    mockTriggerNotificationWorker.mockClear();

    const duplicate = await dispatchNotification({
      ...reminder(),
      idempotencyKey: "reminder:1",
    });

    expect(duplicate).toMatchObject({
      queued: true,
      deduplicated: true,
      jobId: first.jobId,
    });
    expect(mockDb.outbox).toHaveLength(1);
    expect(mockTriggerNotificationWorker).not.toHaveBeenCalled();
  });
});

describe("getReminderCooldown", () => {
  const minutesAgo = (minutes) =>
    new Date(Date.now() - minutes * 60_000).toISOString();

  const reminderRow = (overrides = {}) => ({
    id: 1,
    sender_id: 42,
    notification_key: "answerReminder",
    status: "pending",
    created_at: minutesAgo(10),
    ...overrides,
  });

  const expirationOf = (createdAt) =>
    new Date(new Date(createdAt).getTime() + 30 * 60_000).toISOString();

  test("returns the expiration of the sender's latest active reminder", async () => {
    mockDb.outbox = [reminderRow()];

    await expect(getReminderCooldown(42)).resolves.toEqual({
      availableAt: expirationOf(mockDb.outbox[0].created_at),
    });
  });

  test("uses the latest reminder when several exist", async () => {
    const latest = reminderRow({ id: 2, created_at: minutesAgo(5) });
    mockDb.outbox = [reminderRow({ id: 1, created_at: minutesAgo(20) }), latest];

    await expect(getReminderCooldown(42)).resolves.toEqual({
      availableAt: expirationOf(latest.created_at),
    });
  });

  test("ignores another sender's newer reminder", async () => {
    const mine = reminderRow({ created_at: minutesAgo(20) });
    mockDb.outbox = [
      mine,
      reminderRow({ id: 2, sender_id: 99, created_at: minutesAgo(1) }),
    ];

    await expect(getReminderCooldown(42)).resolves.toEqual({
      availableAt: expirationOf(mine.created_at),
    });
  });

  test("ignores other notification keys", async () => {
    const mine = reminderRow({ created_at: minutesAgo(20) });
    mockDb.outbox = [
      mine,
      reminderRow({
        id: 2,
        notification_key: "missyou",
        created_at: minutesAgo(1),
      }),
    ];

    await expect(getReminderCooldown(42)).resolves.toEqual({
      availableAt: expirationOf(mine.created_at),
    });
  });

  test.each(["pending", "processing", "sent", "exhausted"])(
    "counts a %s reminder toward the cooldown",
    async (status) => {
      mockDb.outbox = [reminderRow({ status, created_at: minutesAgo(5) })];

      const { availableAt } = await getReminderCooldown(42);

      expect(availableAt).not.toBeNull();
    },
  );

  test("returns null when the last reminder has expired", async () => {
    mockDb.outbox = [reminderRow({ created_at: minutesAgo(31) })];

    await expect(getReminderCooldown(42)).resolves.toEqual({ availableAt: null });
  });

  test("returns null when the sender has no reminder", async () => {
    mockDb.outbox = [];

    await expect(getReminderCooldown(42)).resolves.toEqual({ availableAt: null });
  });
});

describe("sendNotificationToUser targets installation ids", () => {
  test("sends fids and deletes a row FCM reports as not registered", async () => {
    mockDb.rows = [
      {
        id: 1,
        user_id: 1,
        installation_id: "fid-dead-0001",
        device_type: "android",
        notifications_enabled: true,
        locale: "en",
      },
    ];
    mockSendMulticast.mockResolvedValueOnce({
      configured: true,
      successCount: 0,
      failureCount: 1,
      responses: [
        {
          success: false,
          error: {
            code: "messaging/installation-id-not-registered",
            message: "not registered",
          },
        },
      ],
    });

    const result = await sendNotificationToUser({
      userId: 1,
      type: "partner",
      title: "Hi",
      body: "There",
    });

    // The send must address Firebase Installation IDs, not registration tokens.
    expect(mockSendMulticast).toHaveBeenCalledWith(
      expect.objectContaining({ fids: ["fid-dead-0001"] })
    );
    expect(result.invalidInstallationsRemoved).toBe(1);
    expect(mockDb.rows).toEqual([]);
  });

  test("keeps the row when the per-message failure is not a dead FID", async () => {
    mockDb.rows = [
      {
        id: 1,
        user_id: 1,
        installation_id: "fid-live-0001",
        device_type: "android",
        notifications_enabled: true,
        locale: "en",
      },
    ];
    mockSendMulticast.mockResolvedValueOnce({
      configured: true,
      successCount: 0,
      failureCount: 1,
      responses: [
        {
          success: false,
          error: { code: "messaging/internal-error", message: "boom" },
        },
      ],
    });

    const result = await sendNotificationToUser({
      userId: 1,
      type: "partner",
      title: "Hi",
      body: "There",
    });

    expect(result.invalidInstallationsRemoved).toBe(0);
    expect(mockDb.rows).toHaveLength(1);
  });

  test("skips non-mobile device types such as web", async () => {
    mockDb.rows = [
      {
        id: 1,
        user_id: 1,
        installation_id: "fid-web-0001",
        device_type: "web",
        notifications_enabled: true,
        locale: "en",
      },
      {
        id: 2,
        user_id: 1,
        installation_id: "fid-mobile-0001",
        device_type: "ios",
        notifications_enabled: true,
        locale: "en",
      },
    ];
    mockSendMulticast.mockResolvedValueOnce({
      configured: true,
      successCount: 1,
      failureCount: 0,
      responses: [{ success: true }],
    });

    await sendNotificationToUser({ userId: 1, type: "partner", title: "Hi" });

    expect(mockSendMulticast).toHaveBeenCalledWith(
      expect.objectContaining({ fids: ["fid-mobile-0001"] })
    );
  });

  test("skips an installation whose owner disabled notifications", async () => {
    mockDb.rows = [
      {
        id: 1,
        user_id: 1,
        installation_id: "fid-off-0001",
        device_type: "android",
        notifications_enabled: false,
        locale: "en",
      },
      {
        id: 2,
        user_id: 1,
        installation_id: "fid-on-0001",
        device_type: "android",
        notifications_enabled: true,
        locale: "en",
      },
    ];
    mockSendMulticast.mockResolvedValueOnce({
      configured: true,
      successCount: 1,
      failureCount: 0,
      responses: [{ success: true }],
    });

    await sendNotificationToUser({ userId: 1, type: "partner", title: "Hi" });

    expect(mockSendMulticast).toHaveBeenCalledWith(
      expect.objectContaining({ fids: ["fid-on-0001"] })
    );
  });

  test("retries a transient FCM failure before giving up", async () => {
    mockDb.rows = [
      {
        id: 1,
        user_id: 1,
        installation_id: "fid-retry-0001",
        device_type: "android",
        notifications_enabled: true,
        locale: "en",
      },
    ];
    mockSendMulticast
      .mockRejectedValueOnce(new Error("transient boom"))
      .mockResolvedValueOnce({
        configured: true,
        successCount: 1,
        failureCount: 0,
        responses: [{ success: true }],
      });

    const result = await sendNotificationToUser({
      userId: 1,
      type: "partner",
      title: "Hi",
    });

    expect(mockSendMulticast).toHaveBeenCalledTimes(2);
    expect(result.delivered).toBe(1);
    expect(result.success).toBe(true);
  });

  test("stops sending further batches once FCM reports it is not configured", async () => {
    mockDb.rows = [
      {
        id: 1,
        user_id: 1,
        installation_id: "fid-en-0001",
        device_type: "android",
        notifications_enabled: true,
        locale: "en",
      },
      {
        id: 2,
        user_id: 1,
        installation_id: "fid-it-0001",
        device_type: "android",
        locale: "it",
      },
    ];
    mockSendMulticast.mockResolvedValueOnce({ configured: false });

    const result = await sendNotificationToUser({
      userId: 1,
      type: "partner",
      title: "Hi",
    });

    expect(mockSendMulticast).toHaveBeenCalledTimes(1);
    expect(result.configured).toBe(false);
    expect(result.delivered).toBe(0);
  });
});

describe("notification locale fallback", () => {
  test("unknown or missing device locales fall back to English", async () => {
    mockSendMulticast.mockResolvedValue({
      configured: true,
      successCount: 1,
      failureCount: 0,
      responses: [{ success: true }],
    });

    await deliverToBatches({
      userId: 1,
      type: "partner",
      title: "Hi",
      data: { notificationKey: "missyou", params: { partnerName: "Alex" } },
      devices: [
        {
          installation_id: "fid-null-0001",
          device_type: "android",
          locale: null,
        },
        {
          installation_id: "fid-fr-0001",
          device_type: "android",
          locale: "fr",
        },
      ],
    });

    const messages = mockSendMulticast.mock.calls.map(([message]) => message);
    expect(messages).toHaveLength(2);
    for (const message of messages) {
      expect(message.notification.title).toBe("Miss You");
      expect(message.notification.body).toBe("Alex misses you");
    }
  });
});

describe("buildFcmMessage APNS payload", () => {
  test("sends no badge so the iOS icon cannot stick at a stale count", async () => {
    mockSendMulticast.mockResolvedValueOnce({
      configured: true,
      successCount: 1,
      failureCount: 0,
      responses: [{ success: true }],
    });

    await deliverToBatches({
      userId: 1,
      type: "partner",
      title: "Hi",
      data: { notificationKey: "missyou" },
      devices: [
        {
          installation_id: "fid-ios-0001",
          device_type: "ios",
          locale: "en",
        },
      ],
    });

    const message = mockSendMulticast.mock.calls[0][0];
    expect(message.apns.payload.aps.alert).toBeDefined();
    expect(message.apns.payload.aps.sound).toBe("default");
    expect(message.apns.payload.aps).not.toHaveProperty("badge");
  });
});
