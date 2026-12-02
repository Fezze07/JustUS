const mockDispatchNotification = jest.fn();

jest.mock("../all_imports", () => ({
  asyncHandler: (fn) => (req, res, next) => Promise.resolve(fn(req, res, next)).catch(next),
  dispatchNotification: (...args) => mockDispatchNotification(...args),
}));

const { sendNotificationController } = require("../features/notifications/notify.controller");

test("sendNotificationController returns 202 queued response immediately", async () => {
  mockDispatchNotification.mockResolvedValueOnce({
    queued: true,
    deduplicated: false,
    jobId: 7,
    status: "pending",
  });

  const req = { params: {}, user: { profileId: 42 }, body: { notificationKey: "missyou" } };
  const res = {
    status: jest.fn().mockReturnThis(),
    json: jest.fn(),
  };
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
