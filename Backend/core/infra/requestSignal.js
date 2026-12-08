const { AsyncLocalStorage } = require("node:async_hooks");

// Carries the current request's AbortSignal into the Supabase clients' fetch,
// so aborting a timed-out request also aborts its in-flight HTTP calls.
const requestSignal = new AsyncLocalStorage();

function fetchWithRequestSignal(input, init) {
  const signal = requestSignal.getStore();
  return globalThis.fetch(input, signal ? { ...init, signal } : init);
}

module.exports = { requestSignal, fetchWithRequestSignal };
