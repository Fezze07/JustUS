const mockGetPartnerId = jest.fn(async () => 77);

jest.mock("../all_imports", () => ({
  adminSupabase: { from: jest.fn(), rpc: jest.fn() },
  assertDbSuccess: (result) => result?.data ?? null,
  logError: jest.fn(),
  logInfo: jest.fn(),
  logNotification: jest.fn(),
  getPartnerId: (...args) => mockGetPartnerId(...args),
  getCancellationPartnerId: jest.fn(),
  AppError: class AppError extends Error {
    constructor({ errorKey, message }) {
      super(message);
      this.code = errorKey;
    }
  },
  get sendNotificationToUser() {
    return require("../features/notifications/notification.service").sendNotificationToUser;
  },
}));

describe("notification module initialization", () => {
  beforeEach(() => {
    jest.resetModules();
    mockGetPartnerId.mockClear();
  });

  test("dispatchNotification reaches the outbox when the worker module loads first", async () => {
    require("../features/notifications/notificationWorker");
    const outbox = require("../features/notifications/notificationOutbox.service");
    const enqueue = jest.spyOn(outbox, "enqueueNotification").mockResolvedValue({
      job: { id: 9, status: "pending" },
      deduplicated: false,
    });
    const service = require("../features/notifications/notification.service");

    const result = await service.dispatchNotification({
      type: "partner",
      senderId: 42,
      payload: { notificationKey: "missyou" },
      idempotencyKey: "missyou:1",
    });

    expect(enqueue).toHaveBeenCalledTimes(1);
    expect(result).toMatchObject({ queued: true, jobId: 9, status: "pending" });
  });
});
