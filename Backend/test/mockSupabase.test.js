const { createQueryBuilder } = require("./support/mockSupabase");

describe("mockSupabase query builder", () => {
  test("rejects an unconfigured maybeSingle terminal", async () => {
    await expect(createQueryBuilder().maybeSingle()).rejects.toMatchObject({
      code: "MOCK-SUPABASE-UNCONFIGURED",
      message: expect.stringContaining("maybeSingle()"),
    });
  });

  test("rejects an unconfigured single terminal", async () => {
    await expect(createQueryBuilder().single()).rejects.toMatchObject({
      code: "MOCK-SUPABASE-UNCONFIGURED",
      message: expect.stringContaining("single()"),
    });
  });

  test("rejects an unconfigured upsert terminal", async () => {
    await expect(createQueryBuilder().upsert({ id: 1 })).rejects.toMatchObject({
      code: "MOCK-SUPABASE-UNCONFIGURED",
      message: expect.stringContaining("upsert()"),
    });
  });

  test("rejects awaiting a query builder without an awaitResult", async () => {
    const query = createQueryBuilder().delete().eq("id", 1);

    await expect(query).rejects.toMatchObject({
      code: "MOCK-SUPABASE-UNCONFIGURED",
      message: expect.stringContaining("await <query>"),
    });
  });

  test("resolves the explicitly configured terminals", async () => {
    const query = createQueryBuilder({
      maybeSingle: jest.fn().mockResolvedValue({ data: { id: 1 }, error: null }),
      awaitResult: { data: null, error: null },
    });

    await expect(query.maybeSingle()).resolves.toEqual({ data: { id: 1 }, error: null });
    await expect(query).resolves.toEqual({ data: null, error: null });
  });
});
