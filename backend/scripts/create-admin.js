'use strict';
/**
 * Creates (or promotes) a super administrator. No default admin password is ever seeded.
 *
 * Usage (PowerShell):
 *   $env:ADMIN_EMAIL='admin@example.gov.ph'; $env:ADMIN_PASSWORD='<strong password>'; $env:ADMIN_NAME='System Administrator'
 *   npm run create-admin
 */
const bcrypt = require('bcryptjs');
const config = require('../src/config');
const { pool } = require('../src/db/pool');

async function main() {
  const email = (process.env.ADMIN_EMAIL || '').trim().toLowerCase();
  const password = process.env.ADMIN_PASSWORD || '';
  const name = process.env.ADMIN_NAME || 'System Administrator';
  if (!email || password.length < 12 || !/[A-Za-z]/.test(password) || !/\d/.test(password)) {
    throw new Error('Set ADMIN_EMAIL and ADMIN_PASSWORD (min 12 chars, letters and numbers).');
  }
  // Never turn an existing resident, employer, provider or staff account into an administrator here: that would
  // replace its password and leave its profile under an admin role. Re-running for an existing administrator
  // (e.g. a forgotten password) is allowed.
  const existing = await pool.query(
    `SELECT r.code AS role, u.deleted_at FROM users u JOIN roles r ON r.id = u.role_id WHERE u.email = $1`, [email]);
  if (existing.rows[0] && (existing.rows[0].role !== 'super_admin' || existing.rows[0].deleted_at)) {
    throw new Error(`${email} already belongs to a ${existing.rows[0].deleted_at ? 'deleted' : existing.rows[0].role} account. `
      + 'Use a separate e-mail address for the administrator account.');
  }
  const hash = await bcrypt.hash(password, config.auth.bcryptRounds);
  const { rows } = await pool.query(
    `INSERT INTO users (email, password_hash, role_id, display_name, email_verified_at)
     VALUES ($1, $2, (SELECT id FROM roles WHERE code = 'super_admin'), $3, now())
     ON CONFLICT (email) DO UPDATE
       SET password_hash = EXCLUDED.password_hash, role_id = EXCLUDED.role_id, status = 'active'
     RETURNING id`,
    [email, hash, name]
  );
  await pool.query(
    `INSERT INTO audit_logs (actor_user_id, action, entity_type, entity_id, details)
     VALUES (NULL, 'admin.created_via_cli', 'user', $1, '{}')`,
    [rows[0].id]
  );
  console.log(`Super administrator ready: ${email}`);
}

main()
  .catch((err) => {
    console.error(err.message);
    process.exitCode = 1;
  })
  .finally(() => pool.end());
