const express = require("express");
const request = require("supertest");

const mockLogAppError = jest.fn();

jest.mock("../all_imports", () => ({
  AppError: require("../core/errors/AppError").AppError,
  logAppError: (...args) => mockLogAppError(...args),
  sanitizePayload: (payload) => payload,
}));

const timeoutMiddleware = require("../middleware/timeoutMiddleware");
const errorHandler = require("../middleware/errorHandler");
const { asyncHandler } = require("../utils/misc/controllerUtils");

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

function makeApp(handler, timeoutMs = 50) {
  const app = express();
  app.use(timeoutMiddleware(timeoutMs));
  app.get("/slow", handler);
  app.use(errorHandler);
  return app;
}

function makeReq(overrides = {}) {
  return {
    requestId: "req-timeout",
    method: "GET",
    originalUrl: "/slow",
    ip: "127.0.0.1",
    ...overrides,
  };
}

beforeEach(() => {
  mockLogAppError.mockReset();
});

describe("timeoutMiddleware", () => {
  test("a delayed controller cannot write a second response after the 504", async () => {
    let aborted = false;
    const app = makeApp(
      asyncHandler(async (req, res) => {
        req.signal.addEventListener("abort", () => {
          aborted = true;
        });
        await sleep(150);
        res.json({ late: true });
      })
    );

    const response = await request(app).get("/slow");

    expect(response.status).toBe(504);
    expect(response.body.error.code).toBe("API-TIMEOUT-001");

    await sleep(200);

    expect(aborted).toBe(true);
    expect(mockLogAppError).toHaveBeenCalledTimes(1);
    expect(mockLogAppError.mock.calls[0][0].code).toBe("API-TIMEOUT-001");
  });

  test("a manually caught late error is not logged a second time", async () => {
    const app = makeApp(async (_req, _res, next) => {
      await sleep(150);
      next(new Error("late failure"));
    });

    const response = await request(app).get("/slow");

    expect(response.status).toBe(504);

    await sleep(200);

    expect(mockLogAppError).toHaveBeenCalledTimes(1);
    expect(mockLogAppError.mock.calls[0][0].code).toBe("API-TIMEOUT-001");
  });

  test("a controller finishing before the timeout keeps its response", async () => {
    const app = makeApp(
      asyncHandler(async (_req, res) => {
        res.json({ ok: true });
      }),
      500
    );

    const response = await request(app).get("/slow");

    expect(response.status).toBe(200);
    expect(response.body).toEqual({ ok: true });
    expect(mockLogAppError).not.toHaveBeenCalled();
  });
});

describe("errorHandler after the response is gone", () => {
  test("does not write to an already ended response but still logs", async () => {
    const res = {
      headersSent: true,
      writableEnded: true,
      destroyed: false,
      status: jest.fn(() => res),
      json: jest.fn(() => res),
    };

    await errorHandler(new Error("boom"), makeReq(), res, () => {});

    expect(res.status).not.toHaveBeenCalled();
    expect(res.json).not.toHaveBeenCalled();
    expect(mockLogAppError).toHaveBeenCalledTimes(1);
  });

  test("sends the response before asynchronous logging finishes", async () => {
    let resolveLog;
    mockLogAppError.mockImplementationOnce(
      () =>
        new Promise((resolve) => {
          resolveLog = resolve;
        })
    );

    const res = {
      headersSent: false,
      writableEnded: false,
      destroyed: false,
      status: jest.fn(() => res),
      json: jest.fn(() => res),
    };

    const pending = errorHandler(new Error("boom"), makeReq(), res, () => {});

    expect(res.status).toHaveBeenCalledWith(500);
    expect(res.json).toHaveBeenCalledTimes(1);

    resolveLog();
    await pending;
  });
});
