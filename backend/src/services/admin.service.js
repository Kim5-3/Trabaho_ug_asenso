'use strict';
/**
 * System administration: user accounts and staff roles (users.manage), the audit log (audit.read) and system settings
 * (settings.manage). Every change is audit-logged in the same transaction as the change.
 */
const crypto = require('node:crypto');
const config = require('../config');
const { query, withTransaction } = require('../db/pool');
const { audit } = require('./audit.service');
const { sendMail } = require('./mailer.service');
const { activeAdminCount } = require('./erasure.service');
const { notFound, conflict, forbidden, unprocessable } = require('../utils/errors');

const STAFF_ROLES = ['peso_officer', 'barangay_staff', 'super_admin'];
const SETUP_LINK_HOURS = 72;

const sha256 = (s) => crypto.createHash('sha256').update(s).digest('hex');

// Placeholder addresses (staff-assisted residents without e-mail, erased accounts) end in .invalid: never show them.
const PUBLIC_EMAIL = `CASE WHEN u.email LIKE '%.invalid' THEN NULL ELSE u.email END AS email`;
const STAFF_MANAGED = `(u.password_hash = '!assisted') AS staff_managed`;

// ---------------------------------------------------------------- users

async function listUsers({ q, role, status, page, pageSize }) {
  const where = ['u.deleted_at IS NULL'];
  const params = [];
  if (q) {
    params.push(`%${q}%`);
    where.push(`(u.email ILIKE $${params.length} OR u.display_name ILIKE $${params.length})`);
  }
  if (role) {
    params.push(role);
    where.push(`r.code = $${params.length}`);
  }
  if (status) {
    params.push(status);
    where.push(`u.status = $${params.length}`);
  }
  const base = `FROM users u JOIN roles r ON r.id = u.role_id WHERE ${where.join(' AND ')}`;
  const total = (await query(`SELECT count(*)::int n ${base}`, params)).rows[0].n;
  params.push(pageSize, (page - 1) * pageSize);
  const { rows } = await query(
    `SELECT u.id, ${PUBLIC_EMAIL}, u.display_name, r.code AS role, r.name AS role_name, u.status, u.data_origin,
            u.created_at, u.last_login_at, u.locked_until > now() AS locked, ${STAFF_MANAGED},
            (SELECT COALESCE(json_agg(b.name ORDER BY b.name), '[]') FROM barangay_staff_assignments a JOIN barangays b ON b.id = a.barangay_id
              WHERE a.user_id = u.id) AS barangays
       ${base}
      ORDER BY (r.code = 'resident'), r.code, u.display_name
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  const counts = (await query(
    `SELECT r.code AS role, count(u.id)::int AS n FROM roles r LEFT JOIN users u ON u.role_id = r.id AND u.deleted_at IS NULL
      GROUP BY r.code ORDER BY r.code`)).rows;
  return { data: rows, total, page, pageSize, countsByRole: Object.fromEntries(counts.map((c) => [c.role, c.n])) };
}

/** Account detail for administrators; each view is audit-logged (it shows personal data). */
async function getUser(actor, id, req) {
  const { rows } = await query(
    `SELECT u.id, ${PUBLIC_EMAIL}, ${STAFF_MANAGED}, u.privacy_consent_method,
            u.display_name, u.phone, r.code AS role, r.name AS role_name, u.status, u.data_origin,
            u.email_verified_at, u.created_at, u.last_login_at, u.locked_until, u.failed_login_count, u.privacy_consent_at,
            u.privacy_consent_version, u.password_changed_at,
            (SELECT COALESCE(json_agg(json_build_object('id', b.id, 'name', b.name, 'assigned_at', a.assigned_at) ORDER BY b.name), '[]')
               FROM barangay_staff_assignments a JOIN barangays b ON b.id = a.barangay_id WHERE a.user_id = u.id) AS barangays,
            (SELECT count(*)::int FROM auth_tokens t WHERE t.user_id = u.id AND t.type = 'refresh' AND t.revoked_at IS NULL
                AND t.used_at IS NULL AND t.expires_at > now()) AS active_sessions
       FROM users u JOIN roles r ON r.id = u.role_id
      WHERE u.id = $1 AND u.deleted_at IS NULL`,
    [id]
  );
  if (!rows[0]) throw notFound('Account not found');
  const recent = await query(
    `SELECT a.id, a.action, a.entity_type, a.entity_id, a.created_at, (a.actor_user_id = $1) AS by_this_user
       FROM audit_logs a WHERE a.actor_user_id = $1 OR (a.entity_type = 'user' AND a.entity_id = $1::text)
      ORDER BY a.created_at DESC LIMIT 20`,
    [id]
  );
  await audit({ actorId: actor.id, action: 'user.view', entityType: 'user', entityId: id, req });
  return { ...rows[0], recentActivity: recent.rows };
}

/** One-time link that lets the person choose their own password (valid SETUP_LINK_HOURS). E-mailed when SMTP is set up. */
async function issueSetupLink(client, user, { purpose }) {
  const raw = crypto.randomBytes(32).toString('base64url');
  await client.query(`UPDATE auth_tokens SET revoked_at = now() WHERE user_id = $1 AND type = 'password_reset' AND used_at IS NULL AND revoked_at IS NULL`, [user.id]);
  await client.query(
    `INSERT INTO auth_tokens (user_id, type, token_hash, expires_at) VALUES ($1, 'password_reset', $2, now() + make_interval(hours => $3))`,
    [user.id, sha256(raw), SETUP_LINK_HOURS]
  );
  const link = `${config.appPublicUrl}/#/reset-password?token=${raw}`;
  return { link, expiresInHours: SETUP_LINK_HOURS, purpose };
}

async function mailLink(email, displayName, link, purpose) {
  const intro = purpose === 'setup'
    ? 'An account was created for you on Trabaho ug Asenso. Choose your password with this link'
    : 'The administrator issued a password reset for your Trabaho ug Asenso account. Choose a new password with this link';
  const r = await sendMail({ to: email, subject: 'Your Trabaho ug Asenso account', text: `Hello ${displayName},\n\n${intro} (valid ${SETUP_LINK_HOURS} hours):\n${link}\n` });
  return r.status;
}

async function createStaff(actor, { email, displayName, role, barangayIds }, req) {
  if (!STAFF_ROLES.includes(role)) throw unprocessable('Only staff accounts are created here; residents, employers and providers register themselves.');
  const out = await withTransaction(async (client) => {
    const exists = await client.query('SELECT 1 FROM users WHERE email = $1', [email]);
    if (exists.rowCount) throw conflict('An account with this e-mail already exists');
    // No usable password until the person opens the setup link.
    const { rows } = await client.query(
      `INSERT INTO users (email, password_hash, role_id, display_name, status)
       VALUES ($1, '!setup-pending', (SELECT id FROM roles WHERE code = $2), $3, 'active') RETURNING id, email, display_name`,
      [email, role, displayName]
    );
    const user = rows[0];
    if (role === 'barangay_staff' && barangayIds?.length) await setAssignments(client, user.id, barangayIds, actor.id);
    const setup = await issueSetupLink(client, user, { purpose: 'setup' });
    await audit({ actorId: actor.id, action: 'user.create_staff', entityType: 'user', entityId: user.id, req,
      details: { role, barangay_ids: role === 'barangay_staff' ? barangayIds ?? [] : [] } }, client);
    return { user, setup };
  });
  const emailStatus = await mailLink(out.user.email, out.user.display_name, out.setup.link, 'setup');
  return { id: out.user.id, setupLink: out.setup.link, expiresInHours: out.setup.expiresInHours, emailStatus };
}

async function lockTarget(client, actor, id) {
  const { rows } = await client.query(
    `SELECT u.id, u.email, u.display_name, u.status, r.code AS role FROM users u JOIN roles r ON r.id = u.role_id
      WHERE u.id = $1 AND u.deleted_at IS NULL FOR UPDATE OF u`, [id]);
  if (!rows[0]) throw notFound('Account not found');
  if (actor.id === id) throw forbidden('You cannot change your own account here.');
  return rows[0];
}

async function setStatus(actor, id, { status, reason }, req) {
  return withTransaction(async (client) => {
    const u = await lockTarget(client, actor, id);
    if (u.status === status) return { id, status };
    if (u.role === 'super_admin' && status !== 'active' && (await activeAdminCount(client, id)) === 0) {
      throw unprocessable('This is the only active administrator. Add another administrator first.');
    }
    await client.query(
      `UPDATE users SET status = $2::text, failed_login_count = CASE WHEN $2::text = 'active' THEN 0 ELSE failed_login_count END,
              locked_until = CASE WHEN $2::text = 'active' THEN NULL ELSE locked_until END
        WHERE id = $1`, [id, status]);
    let sessionsEnded = 0;
    if (status !== 'active') {
      sessionsEnded = (await client.query(
        `UPDATE auth_tokens SET revoked_at = now() WHERE user_id = $1 AND type = 'refresh' AND revoked_at IS NULL`, [id])).rowCount;
    }
    await audit({ actorId: actor.id, action: status === 'active' ? 'user.activate' : `user.${status === 'suspended' ? 'suspend' : 'deactivate'}`,
      entityType: 'user', entityId: id, req, details: { from: u.status, to: status, reason: reason ?? null, sessions_ended: sessionsEnded } }, client);
    return { id, status, sessionsEnded };
  });
}

async function setRole(actor, id, { role, reason }, req) {
  if (!STAFF_ROLES.includes(role)) throw unprocessable('Roles can only be changed between staff roles.');
  return withTransaction(async (client) => {
    const u = await lockTarget(client, actor, id);
    if (!STAFF_ROLES.includes(u.role)) {
      throw unprocessable('Residents, employers and training providers keep their role: their records depend on it. Create a separate staff account instead.');
    }
    if (u.role === role) return { id, role };
    if (u.role === 'super_admin' && u.status === 'active' && (await activeAdminCount(client, id)) === 0) {
      throw unprocessable('This is the only active administrator. Add another administrator first.');
    }
    await client.query('UPDATE users SET role_id = (SELECT id FROM roles WHERE code = $2) WHERE id = $1', [id, role]);
    if (role !== 'barangay_staff') await client.query('DELETE FROM barangay_staff_assignments WHERE user_id = $1', [id]);
    // End sessions so the new permissions apply from the next sign-in (access checks already use the new role).
    await client.query(`UPDATE auth_tokens SET revoked_at = now() WHERE user_id = $1 AND type = 'refresh' AND revoked_at IS NULL`, [id]);
    await audit({ actorId: actor.id, action: 'user.role_change', entityType: 'user', entityId: id, req,
      details: { from: u.role, to: role, reason: reason ?? null } }, client);
    return { id, role };
  });
}

async function setAssignments(client, userId, barangayIds, actorId) {
  await client.query('DELETE FROM barangay_staff_assignments WHERE user_id = $1 AND NOT (barangay_id = ANY($2::int[]))', [userId, barangayIds]);
  await client.query(
    `INSERT INTO barangay_staff_assignments (user_id, barangay_id, assigned_by)
     SELECT $1, b.id, $3 FROM barangays b WHERE b.id = ANY($2::int[]) ON CONFLICT DO NOTHING`,
    [userId, barangayIds, actorId]
  );
}

async function setBarangays(actor, id, { barangayIds }, req) {
  return withTransaction(async (client) => {
    const { rows } = await client.query(
      `SELECT r.code AS role FROM users u JOIN roles r ON r.id = u.role_id WHERE u.id = $1 AND u.deleted_at IS NULL FOR UPDATE OF u`, [id]);
    if (!rows[0]) throw notFound('Account not found');
    if (rows[0].role !== 'barangay_staff') throw unprocessable('Only barangay personnel are assigned to barangays.');
    const known = (await client.query('SELECT id FROM barangays WHERE id = ANY($1::int[])', [barangayIds])).rows.map((r) => r.id);
    if (known.length !== new Set(barangayIds).size) throw unprocessable('Unknown barangay');
    const before = (await client.query('SELECT barangay_id FROM barangay_staff_assignments WHERE user_id = $1 ORDER BY 1', [id])).rows.map((r) => r.barangay_id);
    await setAssignments(client, id, barangayIds, actor.id);
    await audit({ actorId: actor.id, action: 'user.barangays_assign', entityType: 'user', entityId: id, req,
      details: { from: before, to: [...new Set(barangayIds)].sort((a, b) => a - b) } }, client);
    return { id, barangayIds: [...new Set(barangayIds)] };
  });
}

async function resetLink(actor, id, req) {
  const out = await withTransaction(async (client) => {
    const u = await lockTarget(client, actor, id);
    // A staff-managed resident has only a placeholder address: a password set through this link would create a
    // sign-in nobody but the administrator knows. Their own address is added with "Give online access" instead.
    if (u.email.endsWith('.invalid')) {
      throw unprocessable('This account has no e-mail address. For a staff-managed resident, use "Give online access" on the resident record.');
    }
    const link = await issueSetupLink(client, u, { purpose: 'reset' });
    await audit({ actorId: actor.id, action: 'user.password_reset_issued', entityType: 'user', entityId: id, req }, client);
    return { u, link };
  });
  const emailStatus = await mailLink(out.u.email, out.u.display_name, out.link.link, 'reset');
  return { setupLink: out.link.link, expiresInHours: out.link.expiresInHours, emailStatus };
}

// ---------------------------------------------------------------- audit log

async function listAudit({ from, to, action, actor, entityType, entityId, page, pageSize }) {
  const where = [`(a.created_at AT TIME ZONE 'Asia/Manila')::date BETWEEN $1::date AND $2::date`];
  const params = [from, to];
  const add = (sql, v) => { params.push(v); where.push(sql.replaceAll('?', `$${params.length}`)); };
  if (action) add(`a.action LIKE ? || '%'`, action);
  if (actor) add(`(au.email ILIKE '%' || ? || '%' OR au.display_name ILIKE '%' || ? || '%')`, actor);
  if (entityType) add('a.entity_type = ?', entityType);
  if (entityId) add('a.entity_id = ?', entityId);
  const base = `FROM audit_logs a LEFT JOIN users au ON au.id = a.actor_user_id LEFT JOIN roles ar ON ar.id = au.role_id WHERE ${where.join(' AND ')}`;
  const total = (await query(`SELECT count(*)::int n ${base}`, params)).rows[0].n;
  params.push(pageSize, (page - 1) * pageSize);
  const { rows } = await query(
    `SELECT a.id, a.created_at, a.action, a.entity_type, a.entity_id, a.details, host(a.ip) AS ip, a.user_agent,
            a.actor_user_id, au.display_name AS actor_name, au.email AS actor_email, ar.code AS actor_role, au.deleted_at IS NOT NULL AS actor_erased
       ${base} ORDER BY a.created_at DESC, a.id DESC LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  return { data: rows, total, page, pageSize };
}

async function auditActions() {
  const { rows } = await query('SELECT action, count(*)::int AS n FROM audit_logs GROUP BY action ORDER BY action');
  return rows;
}

// ---------------------------------------------------------------- settings

/** Settings editable here, with their allowed values. Matching weights have their own page (matching.configure). */
const EDITABLE_SETTINGS = {
  'analytics.small_count_threshold': { label: 'Small-count threshold', help: 'Counts below this are hidden in barangay-level and breakdown figures (privacy).', type: 'int', min: 3, max: 20 },
  'referrals.reminder_days': { label: 'Referral reminder (days)', help: 'Days an open referral waits before one reminder is sent.', type: 'int', min: 1, max: 90 },
  'privacy.notice_version': { label: 'Privacy notice version', help: 'Shown at registration and stored with each consent. Change it only when the DPO approves a new notice.', type: 'string', maxLength: 20 },
};

async function listSettings() {
  const { rows } = await query(
    `SELECT s.key, s.value, s.description, s.updated_at, u.display_name AS updated_by_name
       FROM system_settings s LEFT JOIN users u ON u.id = s.updated_by WHERE s.key = ANY($1) ORDER BY s.key`,
    [Object.keys(EDITABLE_SETTINGS)]
  );
  return rows.map((r) => ({ ...r, ...EDITABLE_SETTINGS[r.key] }));
}

async function updateSetting(actor, key, value, req) {
  const def = EDITABLE_SETTINGS[key];
  if (!def) throw notFound('Unknown setting');
  if (def.type === 'int' && !(Number.isInteger(value) && value >= def.min && value <= def.max)) {
    throw unprocessable(`${def.label} must be a whole number from ${def.min} to ${def.max}`);
  }
  if (def.type === 'string' && !(typeof value === 'string' && value.trim().length > 0 && value.trim().length <= def.maxLength)) {
    throw unprocessable(`${def.label} must be 1–${def.maxLength} characters`);
  }
  const v = def.type === 'string' ? value.trim() : value;
  return withTransaction(async (client) => {
    const before = (await client.query('SELECT value FROM system_settings WHERE key = $1 FOR UPDATE', [key])).rows[0];
    if (!before) throw notFound('Setting not found');
    await client.query('UPDATE system_settings SET value = $2::jsonb, updated_by = $3, updated_at = now() WHERE key = $1',
      [key, JSON.stringify(v), actor.id]);
    await audit({ actorId: actor.id, action: 'settings.update', entityType: 'setting', entityId: key, req, details: { from: before.value, to: v } }, client);
    return { key, value: v };
  });
}

module.exports = {
  STAFF_ROLES, issueSetupLink, listUsers, getUser, createStaff, setStatus, setRole, setBarangays, resetLink,
  listAudit, auditActions, listSettings, updateSetting, EDITABLE_SETTINGS,
};
