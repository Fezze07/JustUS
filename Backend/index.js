const {
  env,
  initSentry,
  closeSentry,
  startRetentionJobs,
  stopRetentionJobs,
  startNotificationWorker,
  stopNotificationWorker,
} = require("./all_imports");

// Must run before app.js loads: createApp() registers Sentry's error middleware
// only when the client is initialized.
initSentry();

const { createApp } = require("./app");

const app = createApp();

function registerShutdownHandlers(server) {
  let shuttingDown = false;

  const shutdown = async () => {
    if (shuttingDown) return;
    shuttingDown = true;

    const forceExitTimer = setTimeout(() => process.exit(0), 5_000);
    if (typeof forceExitTimer.unref === "function") {
      forceExitTimer.unref();
    }

    stopRetentionJobs();
    await stopNotificationWorker();
    server.close(() => {
      clearTimeout(forceExitTimer);
      void closeSentry().finally(() => process.exit(0));
    });
  };

  process.once("SIGTERM", () => {
    void shutdown();
  });
  process.once("SIGINT", () => {
    void shutdown();
  });
}

if (require.main === module) {
  const server = app.listen(env.port, "127.0.0.1", () => {
    console.log(`Server ${env.nodeEnv} attivo su ${env.port}`);
    startRetentionJobs();
    startNotificationWorker();
  });
  registerShutdownHandlers(server);
}

module.exports = {
  app,
  registerShutdownHandlers,
};
