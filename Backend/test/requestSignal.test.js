const {
  requestSignal,
  fetchWithRequestSignal,
} = require("../core/infra/requestSignal");

describe("fetchWithRequestSignal", () => {
  const originalFetch = globalThis.fetch;

  afterEach(() => {
    globalThis.fetch = originalFetch;
  });

  test("injects the current request signal into Supabase fetches", async () => {
    globalThis.fetch = jest.fn().mockResolvedValue({ ok: true });
    const controller = new globalThis.AbortController();

    await requestSignal.run(controller.signal, () =>
      fetchWithRequestSignal("https://example.test/rest/v1/users", {
        method: "GET",
      })
    );

    expect(globalThis.fetch).toHaveBeenCalledWith(
      "https://example.test/rest/v1/users",
      { method: "GET", signal: controller.signal }
    );
  });

  test("leaves requests outside a request context unchanged", async () => {
    globalThis.fetch = jest.fn().mockResolvedValue({ ok: true });

    await fetchWithRequestSignal("https://example.test/rest/v1/users", {
      method: "GET",
    });

    expect(globalThis.fetch).toHaveBeenCalledWith(
      "https://example.test/rest/v1/users",
      { method: "GET" }
    );
  });

  test("aborting the request rejects the in-flight Supabase fetch", async () => {
    globalThis.fetch = jest.fn(
      (_input, init) =>
        new Promise((_resolve, reject) => {
          init.signal.addEventListener("abort", () => {
            reject(Object.assign(new Error("aborted"), { name: "AbortError" }));
          });
        })
    );
    const controller = new globalThis.AbortController();

    const pending = requestSignal.run(controller.signal, () =>
      fetchWithRequestSignal("https://example.test/rest/v1/users", {
        method: "GET",
      })
    );
    controller.abort();

    await expect(pending).rejects.toMatchObject({ name: "AbortError" });
  });
});
