'use strict';
process.env.NODE_ENV = 'test';
process.env.UPLOAD_DIR = './uploads-test';
const request = require('supertest');
const { createApp } = require('../src/app');
const { pool, query } = require('../src/db/pool');

const app = createApp();

/** Remove all user-generated data; reference tables (roles, skills, barangays...) are kept. */
async function resetData() {
  viewer = null;
  await query('TRUNCATE users, audit_logs RESTART IDENTITY CASCADE');
  // CASCADE also empties system_settings (its updated_by references users), so restore the settings rows.
  await query(SETTINGS_SEED);
}

// The system_settings INSERT from the reference seed (idempotent ON CONFLICT DO NOTHING).
const SETTINGS_SEED = (() => {
  const sql = require('node:fs').readFileSync(require('node:path').resolve(__dirname, '../../database/seeds/001_reference_data.sql'), 'utf8');
  const m = sql.match(/INSERT INTO system_settings[\s\S]*?ON CONFLICT \(key\) DO NOTHING;/);
  if (!m) throw new Error('system_settings seed block not found');
  return m[0];
})();

async function anyBarangayId() {
  const { rows } = await query('SELECT id FROM barangays ORDER BY id LIMIT 1');
  return rows[0].id;
}

async function registerResident(overrides = {}) {
  const body = {
    role: 'resident',
    email: `res${Date.now()}${Math.floor(Math.random() * 1e6)}@example.test`,
    password: 'Password123',
    firstName: 'Test',
    lastName: 'Resident',
    barangayId: await anyBarangayId(),
    privacyConsent: true,
    privacyConsentVersion: 'test',
    ...overrides,
  };
  const res = await request(app).post('/api/auth/register').send(body);
  return { res, body };
}

async function login(email, password = 'Password123') {
  return request(app).post('/api/auth/login').send({ email, password });
}

/** Create a user directly with a given role (for staff roles that cannot self-register). */
async function createUserWithRole(role, email = `${role}${Date.now()}${Math.floor(Math.random() * 1e6)}@example.test`) {
  const bcrypt = require('bcryptjs');
  const hash = await bcrypt.hash('Password123', 4);
  await query(
    `INSERT INTO users (email, password_hash, role_id, display_name, data_origin)
     VALUES ($1, $2, (SELECT id FROM roles WHERE code = $3), $4, 'test')`,
    [email, hash, role, `Test ${role}`]
  );
  const res = await login(email);
  return { email, token: res.body.accessToken, user: res.body.user };
}

// Listings, programmes and the map need a signed-in account. `asViewer` makes a GET as an ordinary
// signed-in resident (created once per test), to check what any account can see.
let viewer = null;
async function asViewer(path) {
  viewer ??= await createUserWithRole('resident');
  return request(app).get(path).set('Authorization', `Bearer ${viewer.token}`);
}

function refreshCookie(res) {
  const cookies = res.headers['set-cookie'] || [];
  return cookies.find((c) => c.startsWith('tua_rt='))?.split(';')[0];
}

module.exports = { app, request, pool, query, resetData, registerResident, login, createUserWithRole, refreshCookie, anyBarangayId, asViewer };
