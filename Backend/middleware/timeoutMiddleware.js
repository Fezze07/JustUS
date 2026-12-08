const { AppError } = require("../all_imports");
const { requestSignal } = require("../core/infra/requestSignal");

// The timeout response is already complete; a late controller must not write to
// the ended response, which would throw ERR_HTTP_HEADERS_SENT.
function suppressLateWrites(res) {
  const noop = () => res;
  for (const method of ["json", "jsonp", "send", "sendStatus", "end", "write", "redirect"]) {
    if (typeof res[method] === "function") res[method] = noop;
  }
}

function timeoutMiddleware(timeoutMs) {
  return (req, res, next) => {
    req.timedOut = false;
    req.abortController = new globalThis.AbortController();
    req.signal = req.abortController.signal;

    // One socket timeout registration; the flag makes it single-shot.
    res.setTimeout(timeoutMs, () => {
      if (req.timedOut || res.writableEnded || res.destroyed) return;
      req.timedOut = true;
      req.abortController.abort();

      // The error handler writes the 504 synchronously, before it awaits
      // logging, so the response is already ended when this returns.
      next(new AppError({ errorKey: "API_TIMEOUT_001", message: "Request timeout" }));

      if (res.writableEnded || res.destroyed) suppressLateWrites(res);
    });

    requestSignal.run(req.signal, next);
  };
}

module.exports = timeoutMiddleware;
