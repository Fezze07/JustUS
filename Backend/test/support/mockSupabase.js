function unconfiguredResult(operation, hint) {
  const error = new Error(
    `mockSupabase: ${operation} was called without a configured result. ${hint}`
  );
  error.code = "MOCK-SUPABASE-UNCONFIGURED";
  return Promise.reject(error);
}

function createQueryBuilder({ awaitResult, then: thenOverride, ...overrides } = {}) {
  const builder = {
    select: jest.fn(() => builder),
    insert: jest.fn(() => builder),
    update: jest.fn(() => builder),
    delete: jest.fn(() => builder),
    upsert: jest.fn(() =>
      unconfiguredResult(
        "upsert()",
        "Configure it explicitly: createQueryBuilder({ upsert: jest.fn().mockResolvedValue({ data, error }) })."
      )
    ),
    eq: jest.fn(() => builder),
    neq: jest.fn(() => builder),
    is: jest.fn(() => builder),
    ilike: jest.fn(() => builder),
    or: jest.fn(() => builder),
    order: jest.fn(() => builder),
    limit: jest.fn(() => builder),
    maybeSingle: jest.fn(() =>
      unconfiguredResult(
        "maybeSingle()",
        "Configure it explicitly: createQueryBuilder({ maybeSingle: jest.fn().mockResolvedValue({ data, error }) })."
      )
    ),
    single: jest.fn(() =>
      unconfiguredResult(
        "single()",
        "Configure it explicitly: createQueryBuilder({ single: jest.fn().mockResolvedValue({ data, error }) })."
      )
    ),
    ...overrides,
  };

  builder.then =
    thenOverride ||
    ((resolve, reject) => {
      if (awaitResult === undefined) {
        unconfiguredResult(
          "await <query> (insert/update/delete)",
          "Configure it explicitly: createQueryBuilder({ awaitResult: { data, error } })."
        ).then(resolve, reject);
        return;
      }
      resolve(awaitResult);
    });

  return builder;
}

module.exports = {
  createQueryBuilder,
};
