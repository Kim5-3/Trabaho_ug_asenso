'use strict';
const crypto = require('node:crypto');
const bcrypt = require('bcryptjs');
const jwt = require('jsonwebtoken');
const config = require('../config');
const logger = require('../utils/logger');
const { query, withTransaction } = require('../db/pool');
const { audit } = require('./audit.service');
const { sendMail } = require('./mailer.service');
const { badRequest, unauthorized, conflict, forbidden } = require('../utils/errors');

const sha256 = (value) => crypto.createHash('sha256').update(value).digest('hex');
const newRawToken = () => crypto.randomBytes(32).toString('base64url');

// A real hash used to equalise timing when the e-mail does not exist.
const DUMMY_HASH = bcrypt.hashSync('timing-equaliser-password', 4);

function signAccessToken(user) {
  return jwt.sign({ sub: user.id, role: user.role }, config.jwt.accessSecret, {
    algorithm: 'HS256',
    expiresIn: config.jwt.accessTtl,
  });
}

async function issueRefreshToken(runner, userId, { familyId = crypto.randomUUID(), req } = {}) {
  const raw = newRawToken();
  const expires = new Date(Date.now() + config.jwt.refreshTtlDays * 86_400_000);
  await runner.query(
    `INSERT INTO auth_tokens (user_id, type, token_hash, family_id, expires_at, user_agent, ip)
     VALUES ($1, 'refresh', $2, $3, $4, $5, $6)`,
    [userId, sha256(raw), familyId, expires, req ? String(req.headers['user-agent'] || '').slice(0, 300) : null, req ? req.ip : null]
  );
  return { raw, expires };
}

async function loadSessionUser(userId, runner = { query }) {
  const { rows } = await runner.query(
    `SELECT u.id, u.email, u.display_name, u.status, u.email_verified_at, r.code AS role,
            COALESCE(array_agg(p.code ORDER BY p.code) FILTER (WHERE p.code IS NOT NULL), '{}') AS permissions
       FROM users u
       JOIN roles r ON r.id = u.role_id
       LEFT JOIN role_permissions rp ON rp.role_id = r.id
       LEFT JOIN permissions p ON p.id = rp.permission_id
      WHERE u.id = $1 AND u.deleted_at IS NULL
      GROUP BY u.id, r.code`,
    [userId]
  );
  return rows[0] || null;
}

async function createEmailVerification(runner, user) {
  const raw = newRawToken();
  await runner.query(
    `INSERT INTO auth_tokens (user_id, type, token_hash, expires_at)
     VALUES ($1, 'email_verify', $2, now() + interval '2 days')`,
    [user.id, sha256(raw)]
  );
  return raw;
}

async function deliverVerificationEmail(user, rawToken) {
  const link = `${config.appPublicUrl}/#/verify-email?token=${rawToken}`;
  const result = await sendMail({
    to: user.email,
    subject: 'Verify your Trabaho ug Asenso account',
    text: `Hello ${user.display_name},\n\nPlease verify your e-mail address by opening this link:\n${link}\n\nThe link expires in 2 days.`,
  });
  if (result.status !== 'sent' && config.env === 'development') {
    logger.warn({ link }, 'DEV ONLY: e-mail verification link (SMTP not configured)');
  }
  return result.status;
}

/**
 * Register a self-service account (resident, employer or training provider).
 * Residents also get a resident_profiles row in the same transaction.
 */
async function register(input, req) {
  const { rows: roleRows } = await query('SELECT id, code, self_registrable FROM roles WHERE code = $1', [input.role]);
  const role = roleRows[0];
  if (!role || !role.self_registrable) throw forbidden('This account type cannot be self-registered');

  const passwordHash = await bcrypt.hash(input.password, config.auth.bcryptRounds);
  const displayName = `${input.firstName} ${input.lastName}`.trim();

  const { user, verifyToken } = await withTransaction(async (client) => {
    const existing = await client.query('SELECT 1 FROM users WHERE email = $1', [input.email]);
    if (existing.rowCount) throw conflict('An account with this e-mail already exists');

    const { rows } = await client.query(
      `INSERT INTO users (email, phone, password_hash, role_id, display_name, privacy_consent_at, privacy_consent_version, privacy_consent_method)
       VALUES ($1, $2, $3, $4, $5, now(), $6, 'online')
       RETURNING id, email, display_name`,
      [input.email, input.phone || null, passwordHash, role.id, displayName, input.privacyConsentVersion]
    );
    const created = rows[0];

    if (role.code === 'resident') {
      await client.query(
        `INSERT INTO resident_profiles (user_id, first_name, last_name, barangay_id, employment_status)
         VALUES ($1, $2, $3, $4, $5)`,
        [created.id, input.firstName, input.lastName, input.barangayId ?? null, input.employmentStatus || 'unemployed']
      );
    }
    const token = await createEmailVerification(client, created);
    await audit({ actorId: created.id, action: 'auth.register', entityType: 'user', entityId: created.id, details: { role: role.code }, req }, client);
    return { user: created, verifyToken: token };
  });

  const emailStatus = await deliverVerificationEmail(user, verifyToken);
  return { userId: user.id, verificationEmail: emailStatus };
}

async function login({ email, password }, req) {
  const { rows } = await query(
    `SELECT id, password_hash, status, failed_login_count, locked_until FROM users
      WHERE email = $1 AND deleted_at IS NULL`,
    [email]
  );
  const user = rows[0];
  const genericError = unauthorized('Incorrect e-mail or password');

  if (!user) {
    await bcrypt.compare(password, DUMMY_HASH);
    await audit({ action: 'auth.login_failed', details: { reason: 'unknown_email' }, req });
    throw genericError;
  }
  if (user.locked_until && new Date(user.locked_until) > new Date()) {
    throw unauthorized('Too many failed attempts. Please try again later or reset your password.');
  }

  const ok = await bcrypt.compare(password, user.password_hash);
  if (!ok) {
    const failed = user.failed_login_count + 1;
    const lock = failed >= config.auth.maxFailedLogins;
    await query(
      `UPDATE users SET failed_login_count = $2,
              locked_until = CASE WHEN $3 THEN now() + make_interval(mins => $4) ELSE locked_until END
        WHERE id = $1`,
      [user.id, lock ? 0 : failed, lock, config.auth.lockMinutes]
    );
    await audit({ actorId: user.id, action: lock ? 'auth.account_locked' : 'auth.login_failed', entityType: 'user', entityId: user.id, req });
    throw genericError;
  }
  if (user.status !== 'active') throw forbidden(`This account is ${user.status}. Please contact the administrator.`);

  return withTransaction(async (client) => {
    await client.query(
      'UPDATE users SET failed_login_count = 0, locked_until = NULL, last_login_at = now() WHERE id = $1',
      [user.id]
    );
    const session = await loadSessionUser(user.id, client);
    const refresh = await issueRefreshToken(client, user.id, { req });
    await audit({ actorId: user.id, action: 'auth.login', entityType: 'user', entityId: user.id, req }, client);
    return { user: session, accessToken: signAccessToken(session), refresh };
  });
}

/** Rotate a refresh token. Reuse of an already-used token revokes the whole token family. */
async function refresh(rawToken, req) {
  if (!rawToken) throw unauthorized('No session');
  return withTransaction(async (client) => {
    const { rows } = await client.query(
      `SELECT id, user_id, family_id, expires_at, used_at, revoked_at FROM auth_tokens
        WHERE token_hash = $1 AND type = 'refresh' FOR UPDATE`,
      [sha256(rawToken)]
    );
    const token = rows[0];
    if (!token) throw unauthorized('Session expired. Please sign in again.');

    if (token.used_at || token.revoked_at) {
      await client.query(
        `UPDATE auth_tokens SET revoked_at = now() WHERE family_id = $1 AND revoked_at IS NULL`,
        [token.family_id]
      );
      await audit({ actorId: token.user_id, action: 'auth.refresh_reuse_detected', entityType: 'user', entityId: token.user_id, req }, client);
      return { reuseDetected: true };
    }
    if (new Date(token.expires_at) <= new Date()) throw unauthorized('Session expired. Please sign in again.');

    const session = await loadSessionUser(token.user_id, client);
    if (!session || session.status !== 'active') throw unauthorized('Account is not active');

    await client.query('UPDATE auth_tokens SET used_at = now() WHERE id = $1', [token.id]);
    const next = await issueRefreshToken(client, token.user_id, { familyId: token.family_id, req });
    return { user: session, accessToken: signAccessToken(session), refresh: next };
  }).then((result) => {
    if (result.reuseDetected) throw unauthorized('Session was invalidated for security reasons. Please sign in again.');
    return result;
  });
}

async function logout(rawToken, userId, req) {
  if (rawToken) {
    await query(
      `UPDATE auth_tokens SET revoked_at = now()
        WHERE family_id = (SELECT family_id FROM auth_tokens WHERE token_hash = $1 AND type = 'refresh')
          AND revoked_at IS NULL`,
      [sha256(rawToken)]
    );
  }
  if (userId) await audit({ actorId: userId, action: 'auth.logout', entityType: 'user', entityId: userId, req });
}

/** Always resolves the same way whether or not the e-mail exists (prevents account enumeration). */
async function requestPasswordReset(email, req) {
  const { rows } = await query(
    `SELECT id, email, display_name FROM users WHERE email = $1 AND deleted_at IS NULL AND status = 'active'`,
    [email]
  );
  const user = rows[0];
  // Same silent answer for unknown addresses and for placeholders (staff-assisted residents, erased accounts).
  if (!user || user.email.endsWith('.invalid')) return;

  const raw = newRawToken();
  await query(
    `INSERT INTO auth_tokens (user_id, type, token_hash, expires_at) VALUES ($1, 'password_reset', $2, now() + interval '1 hour')`,
    [user.id, sha256(raw)]
  );
  const link = `${config.appPublicUrl}/#/reset-password?token=${raw}`;
  const result = await sendMail({
    to: user.email,
    subject: 'Reset your Trabaho ug Asenso password',
    text: `Hello ${user.display_name},\n\nA password reset was requested for your account. Open this link within 1 hour:\n${link}\n\nIf you did not request this, you can ignore this message.`,
  });
  if (result.status !== 'sent' && config.env === 'development') {
    logger.warn({ link }, 'DEV ONLY: password reset link (SMTP not configured)');
  }
  await audit({ actorId: user.id, action: 'auth.password_reset_requested', entityType: 'user', entityId: user.id, details: { email_status: result.status }, req });
}

async function resetPassword({ token, password }, req) {
  const passwordHash = await bcrypt.hash(password, config.auth.bcryptRounds);
  await withTransaction(async (client) => {
    const { rows } = await client.query(
      `UPDATE auth_tokens SET used_at = now()
        WHERE token_hash = $1 AND type = 'password_reset' AND used_at IS NULL AND revoked_at IS NULL AND expires_at > now()
        RETURNING user_id`,
      [sha256(token)]
    );
    if (!rows[0]) throw badRequest('This reset link is invalid or has expired');
    const userId = rows[0].user_id;
    await client.query(
      `UPDATE users SET password_hash = $2, password_changed_at = now(), failed_login_count = 0, locked_until = NULL WHERE id = $1`,
      [userId, passwordHash]
    );
    // Sign out every existing session.
    await client.query(`UPDATE auth_tokens SET revoked_at = now() WHERE user_id = $1 AND type = 'refresh' AND revoked_at IS NULL`, [userId]);
    await audit({ actorId: userId, action: 'auth.password_reset', entityType: 'user', entityId: userId, req }, client);
  });
}

async function changePassword(userId, { currentPassword, newPassword }, req) {
  const { rows } = await query('SELECT password_hash FROM users WHERE id = $1', [userId]);
  if (!rows[0] || !(await bcrypt.compare(currentPassword, rows[0].password_hash))) {
    throw badRequest('Current password is incorrect');
  }
  const hash = await bcrypt.hash(newPassword, config.auth.bcryptRounds);
  await withTransaction(async (client) => {
    await client.query('UPDATE users SET password_hash = $2, password_changed_at = now() WHERE id = $1', [userId, hash]);
    await client.query(`UPDATE auth_tokens SET revoked_at = now() WHERE user_id = $1 AND type = 'refresh' AND revoked_at IS NULL`, [userId]);
    await audit({ actorId: userId, action: 'auth.password_changed', entityType: 'user', entityId: userId, req }, client);
  });
}

async function verifyEmail(token) {
  const { rows } = await query(
    `WITH t AS (
       UPDATE auth_tokens SET used_at = now()
        WHERE token_hash = $1 AND type = 'email_verify' AND used_at IS NULL AND expires_at > now()
        RETURNING user_id)
     UPDATE users SET email_verified_at = COALESCE(email_verified_at, now())
      WHERE id = (SELECT user_id FROM t) RETURNING id`,
    [sha256(token)]
  );
  if (!rows[0]) throw badRequest('This verification link is invalid or has expired');
}

async function resendVerification(userId) {
  const { rows } = await query('SELECT id, email, display_name, email_verified_at FROM users WHERE id = $1', [userId]);
  const user = rows[0];
  if (!user || user.email_verified_at) return { verificationEmail: 'already_verified' };
  const raw = await createEmailVerification({ query }, user);
  return { verificationEmail: await deliverVerificationEmail(user, raw) };
}

module.exports = {
  register, login, refresh, logout, requestPasswordReset, resetPassword, changePassword,
  verifyEmail, resendVerification, loadSessionUser, sha256,
};
