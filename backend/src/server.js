'use strict';
const config = require('./config');
const logger = require('./utils/logger');
const { pool } = require('./db/pool');
const { createApp } = require('./app');
const { expireVacancies } = require('./services/vacancy.service');
const { expirePrograms } = require('./services/trainingProgram.service');
const livelihood = require('./services/livelihood.service');
const { sendReminders } = require('./services/referral.service');
const { dispatchEmails } = require('./services/notification.service');

const server = createApp().listen(config.port, () => {
  logger.info(`Trabaho ug Asenso API listening on http://localhost:${config.port} (${config.env})`);
});

// Mark past-deadline vacancies as expired at start-up and hourly (queries also filter by deadline).
async function runExpiry() {
  try {
    const n = await expireVacancies();
    if (n) logger.info(`Expired ${n} vacancies past their deadline`);
    const p = await expirePrograms();
    if (p) logger.info(`Expired ${p} training programmes past their deadline`);
    const l = await livelihood.expirePrograms();
    if (l) logger.info(`Expired ${l} livelihood programmes past their deadline`);
    const r = await sendReminders();
    if (r) logger.info(`Sent reminders for ${r} open referral(s)`);
  } catch (err) {
    logger.error({ err }, 'Hourly job (expiry / referral reminders) failed');
  }
}
runExpiry();
const expiryTimer = setInterval(runExpiry, 60 * 60 * 1000);

// E-mail copies of notifications for users who opted in, every minute (after the actions have committed).
let dispatching = false;
async function runEmailDispatch() {
  if (dispatching) return;
  dispatching = true;
  try {
    const c = await dispatchEmails();
    if (c.sent || c.failed) logger.info(c, 'Notification e-mails processed');
  } catch (err) {
    logger.error({ err }, 'Notification e-mail job failed');
  } finally {
    dispatching = false;
  }
}
const emailTimer = setInterval(runEmailDispatch, 60 * 1000);

function shutdown(signal) {
  clearInterval(expiryTimer);
  clearInterval(emailTimer);
  logger.info(`${signal} received, shutting down`);
  server.close(() => pool.end().finally(() => process.exit(0)));
  setTimeout(() => process.exit(1), 10_000).unref();
}
process.on('SIGINT', shutdown);
process.on('SIGTERM', shutdown);
