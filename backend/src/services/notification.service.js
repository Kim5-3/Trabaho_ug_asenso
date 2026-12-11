'use strict';
const { query } = require('../db/pool');

/**
 * Create in-app notifications. External delivery (e-mail/SMS) is a separate, optional step
 * recorded in notification_deliveries only when actually attempted.
 * @param {string[]} userIds
 * @param {{type:string,title:string,body:string,link?:string,data?:object}} n
 * @param {{query:Function}} [runner] transaction client, so notifications commit with the action
 */
async function notifyUsers(userIds, n, runner = { query }) {
  const unique = [...new Set(userIds.filter(Boolean))];
  if (!unique.length) return;
  await runner.query(
    `INSERT INTO notifications (user_id, type, title, body, link, data)
     SELECT u, $2, $3, $4, $5, $6 FROM unnest($1::uuid[]) AS u`,
    [unique, n.type, n.title, n.body, n.link ?? null, n.data ?? {}]
  );
}

/** Notify every active user holding a permission (e.g. all verifiers when a business submits documents). */
async function notifyPermissionHolders(permissionCode, n, runner = { query }) {
  const { rows } = await runner.query(
    `SELECT u.id FROM users u
       JOIN role_permissions rp ON rp.role_id = u.role_id
       JOIN permissions p ON p.id = rp.permission_id
      WHERE p.code = $1 AND u.status = 'active' AND u.deleted_at IS NULL`,
    [permissionCode]
  );
  await notifyUsers(rows.map((r) => r.id), n, runner);
}

module.exports = { notifyUsers, notifyPermissionHolders };

// ---------------------------------------------------------------- inbox

async function listForUser(userId, { unread, page, pageSize }) {
  const { rows } = await query(
    `SELECT count(*) OVER () AS total, id, type, title, body, link, read_at, created_at
       FROM notifications WHERE user_id = $1 ${unread ? 'AND read_at IS NULL' : ''}
      ORDER BY created_at DESC LIMIT $2 OFFSET $3`,
    [userId, pageSize, (page - 1) * pageSize]
  );
  return { data: rows.map(({ total: _t, ...r }) => r), total: rows[0]?.total ?? 0, page, pageSize, unread: await unreadCount(userId) };
}

async function unreadCount(userId) {
  const { rows } = await query('SELECT count(*)::int AS n FROM notifications WHERE user_id = $1 AND read_at IS NULL', [userId]);
  return rows[0].n;
}

/** Marks one of the user's notifications read; 404 for anyone else's. */
async function markRead(userId, id) {
  const { rowCount } = await query('UPDATE notifications SET read_at = COALESCE(read_at, now()) WHERE id = $1 AND user_id = $2', [id, userId]);
  if (!rowCount) throw require('../utils/errors').notFound('Notification not found');
  return { unread: await unreadCount(userId) };
}

async function markAllRead(userId) {
  await query('UPDATE notifications SET read_at = now() WHERE user_id = $1 AND read_at IS NULL', [userId]);
  return { unread: 0 };
}

// ---------------------------------------------------------------- e-mail preference and delivery

async function getSettings(userId) {
  const { rows } = await query('SELECT email_enabled FROM user_notification_settings WHERE user_id = $1', [userId]);
  return { emailEnabled: rows[0]?.email_enabled ?? false, emailAvailable: require('./mailer.service').isConfigured() };
}

async function updateSettings(userId, { emailEnabled }, req) {
  await query(
    `INSERT INTO user_notification_settings (user_id, email_enabled, email_enabled_at, updated_at)
     VALUES ($1, $2, CASE WHEN $2 THEN now() END, now())
     ON CONFLICT (user_id) DO UPDATE SET
       email_enabled = EXCLUDED.email_enabled,
       email_enabled_at = CASE WHEN EXCLUDED.email_enabled AND NOT user_notification_settings.email_enabled THEN now()
                               WHEN EXCLUDED.email_enabled THEN user_notification_settings.email_enabled_at END,
       updated_at = now()`,
    [userId, emailEnabled]
  );
  await require('./audit.service').audit({ actorId: userId, action: 'notifications.settings_update', entityType: 'user', entityId: userId, req,
    details: { email_enabled: emailEnabled } });
  return getSettings(userId);
}

/**
 * Sends e-mail copies of new notifications to users who opted in (created after opting in, not yet attempted).
 * Records the real result per notification; nothing is reported as sent unless the SMTP server accepted it.
 * Runs outside request transactions (server timer), so a notification is only e-mailed once its action has committed.
 */
async function dispatchEmails({ limit = 50 } = {}) {
  const { sendMail } = require('./mailer.service');
  const config = require('../config');
  const { rows } = await query(
    `SELECT n.id, n.title, n.body, n.link, u.email
       FROM notifications n
       JOIN user_notification_settings s ON s.user_id = n.user_id AND s.email_enabled
       JOIN users u ON u.id = n.user_id AND u.status = 'active' AND u.deleted_at IS NULL AND u.email IS NOT NULL
                     AND u.email NOT LIKE '%.invalid' -- placeholder addresses of staff-assisted and erased accounts
      WHERE n.created_at >= s.email_enabled_at AND n.read_at IS NULL
        AND NOT EXISTS (SELECT 1 FROM notification_deliveries d WHERE d.notification_id = n.id AND d.channel = 'email')
      ORDER BY n.created_at LIMIT $1`,
    [limit]
  );
  const counts = { sent: 0, failed: 0, skipped_not_configured: 0 };
  for (const n of rows) {
    const link = n.link ? `\n\nOpen: ${config.appPublicUrl}/#${n.link}` : ''; // the web app uses hash URLs
    const result = await sendMail({
      to: n.email,
      subject: `${n.title} — Trabaho ug Asenso`,
      text: `${n.body}${link}\n\nYou receive this because e-mail notifications are on in your account settings.`,
    });
    await query(
      `INSERT INTO notification_deliveries (notification_id, channel, status, provider_message_id, error)
       VALUES ($1, 'email', $2, $3, $4) ON CONFLICT (notification_id, channel) DO NOTHING`,
      [n.id, result.status, result.messageId ?? null, result.error ?? null]
    );
    counts[result.status] += 1;
  }
  return counts;
}

module.exports.listForUser = listForUser;
module.exports.unreadCount = unreadCount;
module.exports.markRead = markRead;
module.exports.markAllRead = markAllRead;
module.exports.getSettings = getSettings;
module.exports.updateSettings = updateSettings;
module.exports.dispatchEmails = dispatchEmails;
