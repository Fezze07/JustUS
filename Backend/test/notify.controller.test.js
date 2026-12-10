const mockDispatchNotification = jest.fn();
const mockGetReminderCooldown = jest.fn();

jest.mock("../all_imports", () => ({
  asyncHandler: (fn) => (req, res, next) => Promise.resolve(fn(req, res, next)).catch(next),
  dispatchNotification: (...args) => mockDispatchNotification(...args),
  getReminderCooldown: (...args) => mockGetReminderCooldown(...args),
  AppError: jest.requireActual("../core/errors/AppError").AppError,
}));

const {
  sendNotificationController,
  getReminderCooldownController,
} = require("../features/notifications/notify.controller");

function response() {
  return {
    status: jest.fn().mockReturnThis(),
    set: jest.fn().mockReturnThis(),
    json: jest.fn(),
  };
}

beforeEach(() => {
  mockDispatchNotification.mockReset();
  mockGetReminderCooldown.mockReset();
});

test("sendNotificationController returns 202 queued response immediately", async () => {
  mockDispatchNotification.mockResolvedValueOnce({
    queued: true,
    deduplicated: false,
    jobId: 7,
    status: "pending",
  });

  const req = { params: {}, user: { profileId: 42 }, body: { notificationKey: "missyou" } };
  const res = response();
  const next = jest.fn();

  await sendNotificationController(req, res, next);

  expect(next).not.toHaveBeenCalled();
  expect(mockDispatchNotification).toHaveBeenCalledWith({
    type: "partner",
    senderId: 42,
    payload: { notificationKey: "missyou" },
  });
  expect(res.status).toHaveBeenCalledWith(202);
  expect(res.json).toHaveBeenCalledWith({
    success: true,
    queued: true,
    deduplicated: false,
    jobId: 7,
    status: "pending",
  });
});

test("an accepted reminder returns the database reminderAvailableAt", async () => {
  const availableAt = new Date(Date.now() + 30 * 60_000).toISOString();
  mockDispatchNotification.mockResolvedValueOnce({
    queued: true,
    deduplicated: false,
    jobId: 8,
    status: "pending",
    availableAt,
  });

  const req = {
    params: {},
    user: { profileId: 42 },
    body: { notificationKey: "answerReminder" },
  };
  const res = response();
  const next = jest.fn();

  await sendNotificationController(req, res, next);

  expect(res.status).toHaveBeenCalledWith(202);
  expect(res.json).toHaveBeenCalledWith({
    success: true,
    queued: true,
    deduplicated: false,
    jobId: 8,
    status: "pending",
    reminderAvailableAt: availableAt,
  });
});

test("a cooldown rejection returns 429 with Retry-After and error details", async () => {
  const now = 1_000_000_000_000;
  const availableAt = new Date(now + 15 * 60_000).toISOString();
  jest.spyOn(Date, "now").mockReturnValue(now);
  mockDispatchNotification.mockResolvedValueOnce({
    queued: false,
    deduplicated: false,
    jobId: null,
    status: null,
    availableAt,
    cooldown: true,
  });

  const req = {
    params: {},
    user: { profileId: 42 },
    body: { notificationKey: "answerReminder" },
    requestId: "req-1",
  };
  const res = response();
  const next = jest.fn();

  await sendNotificationController(req, res, next);

  expect(next).not.toHaveBeenCalled();
  expect(res.set).toHaveBeenCalledWith("Retry-After", "900");
  expect(res.status).toHaveBeenCalledWith(429);
  expect(res.json).toHaveBeenCalledWith({
    success: false,
    request_id: "req-1",
    error: {
      code: "SEC-BLOCK-001",
      message: "Too many requests — access blocked",
      details: { availableAt, retryAfterSeconds: 900 },
    },
  });
});

test("cooldown metadata is visible even when ENABLE_ERROR_DETAILS is disabled", async () => {
  const previous = process.env.ENABLE_ERROR_DETAILS;
  process.env.ENABLE_ERROR_DETAILS = "false";
  const availableAt = new Date(Date.now() + 60_000).toISOString();
  mockDispatchNotification.mockResolvedValueOnce({
    queued: false,
    deduplicated: false,
    jobId: null,
    status: null,
    availableAt,
    cooldown: true,
  });

  try {
    const req = {
      params: {},
      user: { profileId: 42 },
      body: { notificationKey: "answerReminder" },
    };
    const res = response();

    await sendNotificationController(req, res, jest.fn());

    expect(res.json.mock.calls[0][0].error.details).toEqual({
      availableAt,
      retryAfterSeconds: expect.any(Number),
    });
  } finally {
    if (previous === undefined) delete process.env.ENABLE_ERROR_DETAILS;
    else process.env.ENABLE_ERROR_DETAILS = previous;
  }
});

test("getReminderCooldownController returns the authenticated sender's cooldown", async () => {
  const availableAt = new Date(Date.now() + 10 * 60_000).toISOString();
  mockGetReminderCooldown.mockResolvedValueOnce({ availableAt });

  const req = {
    user: { profileId: 42 },
    query: { senderId: "99" },
    body: { senderId: 99 },
  };
  const res = response();

  await getReminderCooldownController(req, res, jest.fn());

  expect(mockGetReminderCooldown).toHaveBeenCalledWith(42);
  expect(res.json).toHaveBeenCalledWith({ success: true, availableAt });
});

test("getReminderCooldownController returns null when no active cooldown exists", async () => {
  mockGetReminderCooldown.mockResolvedValueOnce({ availableAt: null });

  const res = response();

  await getReminderCooldownController({ user: { profileId: 42 } }, res, jest.fn());

  expect(res.json).toHaveBeenCalledWith({ success: true, availableAt: null });
});

test("a deduplicated reminder is a 202, not a cooldown rejection", async () => {
  const availableAt = new Date(Date.now() + 30 * 60_000).toISOString();
  mockDispatchNotification.mockResolvedValueOnce({
    queued: true,
    deduplicated: true,
    jobId: 9,
    status: "pending",
    availableAt,
  });

  const req = {
    params: {},
    user: { profileId: 42 },
    body: { notificationKey: "answerReminder" },
  };
  const res = response();

  await sendNotificationController(req, res, jest.fn());

  expect(res.status).toHaveBeenCalledWith(202);
  expect(res.json).toHaveBeenCalledWith(
    expect.objectContaining({ deduplicated: true, reminderAvailableAt: availableAt }),
  );
});
