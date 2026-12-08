/**
 * Wraps a controller function to catch async errors and pass them to the next middleware.
 */
const asyncHandler = (fn) => (req, res, next) => {
  return Promise.resolve(fn(req, res, next)).catch((err) => {
    // The timeout response is already sent and logged; a late failure must not
    // invoke the error handler a second time.
    if (!req.timedOut) next(err);
  });
};

module.exports = { asyncHandler };
