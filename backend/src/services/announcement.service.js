'use strict';
/**
 * PESO announcements (notifications.broadcast): an in-app notification to every active user of the chosen audience at the
 * time of sending, optionally only residents of one barangay. Links must be in-app paths, so an announcement can never send
 * users to an outside site. Every announcement is stored and audited.
 */
const { query, withTransaction } = require('../db/pool');
const { audit } = require('./audit.service');
const { notifyUsers } = require('./notification.service');

const AUDIENCE_ROLES = {
  all: null,
  residents: ['resident'],
  employers: ['employer'],
  training_providers: ['training_provider'],
  staff: ['peso_officer', 'barangay_staff', 'super_admin'],
};

function recipientsSql(audience, barangayId) {
  const where = [`u.status = 'active'`, 'u.deleted_at IS NULL'];
  const params = [];
  const roles = AUDIENCE_ROLES[audience];
  if (roles) {
    params.push(roles);
    where.push(`r.code = ANY($${params.length})`);
  }
  if (barangayId) {
    params.push(barangayId);
    where.push(`EXISTS (SELECT 1 FROM resident_profiles rp WHERE rp.user_id = u.id AND rp.barangay_id = $${params.length})`);
  }
  return { sql: `FROM users u JOIN roles r ON r.id = u.role_id WHERE ${where.join(' AND ')}`, params };
}

async function countRecipients({ audience, barangayId }) {
  const { sql, params } = recipientsSql(audience, barangayId);
  const { rows } = await query(`SELECT count(*)::int AS n ${sql}`, params);
  return { recipients: rows[0].n };
}

async function send(user, { title, body, link, audience, barangayId }, req) {
  const id = await withTransaction(async (client) => {
    const { sql, params } = recipientsSql(audience, barangayId);
    const { rows: users } = await client.query(`SELECT u.id ${sql}`, params);
    const { rows } = await client.query(
      `INSERT INTO announcements (title, body, link, audience, barangay_id, recipient_count, created_by)
       VALUES ($1, $2, $3, $4, $5, $6, $7) RETURNING id`,
      [title, body, link ?? null, audience, barangayId ?? null, users.length, user.id]
    );
    await notifyUsers(users.map((u) => u.id), { type: 'announcement', title, body, link: link ?? null, data: { announcement_id: rows[0].id } }, client);
    await audit({ actorId: user.id, action: 'announcement.send', entityType: 'announcement', entityId: rows[0].id, req,
      details: { audience, barangay_id: barangayId ?? null, recipients: users.length } }, client);
    return rows[0].id;
  });
  return get(id);
}

async function get(id) {
  const { rows } = await query(
    `SELECT a.*, u.display_name AS created_by_name, b.name AS barangay_name,
            (SELECT count(*)::int FROM notifications n WHERE n.data->>'announcement_id' = a.id::text AND n.read_at IS NOT NULL) AS read_count
       FROM announcements a LEFT JOIN users u ON u.id = a.created_by LEFT JOIN barangays b ON b.id = a.barangay_id
      WHERE a.id = $1`,
    [id]
  );
  return rows[0];
}

async function list({ page, pageSize }) {
  const { rows } = await query(
    `SELECT count(*) OVER () AS total, a.id, a.title, a.body, a.link, a.audience, a.barangay_id, a.recipient_count, a.created_at,
            u.display_name AS created_by_name, b.name AS barangay_name,
            (SELECT count(*)::int FROM notifications n WHERE n.data->>'announcement_id' = a.id::text AND n.read_at IS NOT NULL) AS read_count
       FROM announcements a LEFT JOIN users u ON u.id = a.created_by LEFT JOIN barangays b ON b.id = a.barangay_id
      ORDER BY a.created_at DESC LIMIT $1 OFFSET $2`,
    [pageSize, (page - 1) * pageSize]
  );
  return { data: rows.map(({ total: _t, ...r }) => r), total: rows[0]?.total ?? 0, page, pageSize };
}

module.exports = { countRecipients, send, list, AUDIENCE_ROLES };
