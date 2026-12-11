'use strict';
const config = require('../config');
const logger = require('../utils/logger');

let transport = null;

function isConfigured() {
  return Boolean(config.smtp.host && config.smtp.from);
}

function getTransport() {
  if (!transport) {
    const nodemailer = require('nodemailer');
    transport = nodemailer.createTransport({
      host: config.smtp.host,
      port: config.smtp.port,
      secure: config.smtp.port === 465,
      auth: config.smtp.user ? { user: config.smtp.user, pass: config.smtp.pass } : undefined,
    });
  }
  return transport;
}

/**
 * Send an e-mail if SMTP is configured.
 * Returns the real outcome: { status: 'sent', messageId } | { status: 'failed', error } |
 * { status: 'skipped_not_configured' }. Callers must never report delivery unless status === 'sent'.
 */
async function sendMail({ to, subject, text }) {
  if (!isConfigured()) {
    logger.info({ to, subject }, 'SMTP not configured; e-mail not sent');
    return { status: 'skipped_not_configured' };
  }
  try {
    const info = await getTransport().sendMail({ from: config.smtp.from, to, subject, text });
    return { status: 'sent', messageId: info.messageId };
  } catch (err) {
    logger.error({ err, to, subject }, 'E-mail delivery failed');
    return { status: 'failed', error: err.message };
  }
}

module.exports = { sendMail, isConfigured };
