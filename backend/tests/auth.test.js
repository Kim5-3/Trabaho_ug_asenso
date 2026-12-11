'use strict';
const h = require('./helpers');
const { app, request } = h;

beforeEach(h.resetData);
afterAll(() => h.pool.end());

describe('health', () => {
  test('reports database connectivity and PostGIS', async () => {
    const res = await request(app).get('/api/health');
    expect(res.status).toBe(200);
    expect(res.body.database.connected).toBe(true);
    expect(res.body.database.postgis_version).toBeTruthy();
    expect(res.body.database.migrations_applied).toBeGreaterThanOrEqual(7);
  });
});

describe('registration', () => {
  test('registers a resident with a profile and hashed password', async () => {
    const { res, body } = await h.registerResident();
    expect(res.status).toBe(201);
    expect(res.body.verificationEmail).toBe('skipped_not_configured'); // no false delivery claim

    const { rows } = await h.query(
      `SELECT u.password_hash, u.privacy_consent_at, rp.first_name, r.code AS role
         FROM users u JOIN roles r ON r.id = u.role_id
         JOIN resident_profiles rp ON rp.user_id = u.id WHERE u.email = $1`,
      [body.email]
    );
    expect(rows[0].role).toBe('resident');
    expect(rows[0].first_name).toBe('Test');
    expect(rows[0].password_hash).not.toContain('Password123');
    expect(rows[0].password_hash).toMatch(/^\$2[aby]\$/);
    expect(rows[0].privacy_consent_at).not.toBeNull();
  });

  test('rejects duplicate e-mail (case-insensitive)', async () => {
    const { body } = await h.registerResident();
    const { res } = await h.registerResident({ email: body.email.toUpperCase() });
    expect(res.status).toBe(409);
  });

  test('rejects staff roles from self-registration', async () => {
    const { res } = await h.registerResident({ role: 'super_admin' });
    expect(res.status).toBe(400);
  });

  test('requires privacy consent and validates fields', async () => {
    const { res } = await h.registerResident({ privacyConsent: false, password: 'short', email: 'bad' });
    expect(res.status).toBe(400);
    const paths = res.body.error.details.map((d) => d.path);
    expect(paths).toEqual(expect.arrayContaining(['privacyConsent', 'password', 'email']));
  });

  test('requires barangay for residents', async () => {
    const { res } = await h.registerResident({ barangayId: undefined });
    expect(res.status).toBe(400);
  });

  test('employer registration does not create a resident profile', async () => {
    const { res, body } = await h.registerResident({ role: 'employer', barangayId: undefined });
    expect(res.status).toBe(201);
    const { rowCount } = await h.query('SELECT 1 FROM resident_profiles rp JOIN users u ON u.id = rp.user_id WHERE u.email = $1', [body.email]);
    expect(rowCount).toBe(0);
  });
});

describe('login and session', () => {
  test('logs in, returns permissions, sets httpOnly refresh cookie', async () => {
    const { body } = await h.registerResident();
    const res = await h.login(body.email);
    expect(res.status).toBe(200);
    expect(res.body.accessToken).toBeTruthy();
    expect(res.body.user.role).toBe('resident');
    expect(res.body.user.permissions).toContain('jobs.apply');
    const cookie = res.headers['set-cookie'].find((c) => c.startsWith('tua_rt='));
    expect(cookie).toMatch(/HttpOnly/i);

    const me = await request(app).get('/api/auth/me').set('Authorization', `Bearer ${res.body.accessToken}`);
    expect(me.status).toBe(200);
    expect(me.body.user.email).toBe(body.email);
  });

  test('wrong password gives a generic error; unknown e-mail gives the same error', async () => {
    const { body } = await h.registerResident();
    const a = await h.login(body.email, 'WrongPass999');
    const b = await h.login('nobody@example.test', 'WrongPass999');
    expect(a.status).toBe(401);
    expect(b.status).toBe(401);
    expect(a.body.error.message).toBe(b.body.error.message);
  });

  test('locks the account after repeated failures', async () => {
    const { body } = await h.registerResident();
    for (let i = 0; i < 5; i++) await h.login(body.email, 'WrongPass999');
    const res = await h.login(body.email); // correct password, but locked
    expect(res.status).toBe(401);
    expect(res.body.error.message).toMatch(/Too many failed attempts/);
  });

  test('rejects missing / tampered tokens', async () => {
    expect((await request(app).get('/api/auth/me')).status).toBe(401);
    const bad = await request(app).get('/api/auth/me').set('Authorization', 'Bearer abc.def.ghi');
    expect(bad.status).toBe(401);
  });

  test('suspended users are rejected even with a valid token', async () => {
    const { body } = await h.registerResident();
    const res = await h.login(body.email);
    await h.query(`UPDATE users SET status = 'suspended' WHERE email = $1`, [body.email]);
    const me = await request(app).get('/api/auth/me').set('Authorization', `Bearer ${res.body.accessToken}`);
    expect(me.status).toBe(401);
  });
});

describe('refresh token rotation', () => {
  test('rotates the refresh token and detects reuse', async () => {
    const { body } = await h.registerResident();
    const first = h.refreshCookie(await h.login(body.email));

    const r1 = await request(app).post('/api/auth/refresh').set('Cookie', first);
    expect(r1.status).toBe(200);
    const second = h.refreshCookie(r1);
    expect(second).not.toBe(first);

    // Re-using the old token revokes the whole family...
    const reuse = await request(app).post('/api/auth/refresh').set('Cookie', first);
    expect(reuse.status).toBe(401);
    // ...so the newer token no longer works either.
    const after = await request(app).post('/api/auth/refresh').set('Cookie', second);
    expect(after.status).toBe(401);
  });

  test('logout revokes the session', async () => {
    const { body } = await h.registerResident();
    const cookie = h.refreshCookie(await h.login(body.email));
    expect((await request(app).post('/api/auth/logout').set('Cookie', cookie)).status).toBe(204);
    expect((await request(app).post('/api/auth/refresh').set('Cookie', cookie)).status).toBe(401);
  });
});

describe('password reset and e-mail verification', () => {
  const crypto = require('node:crypto');
  const sha = (v) => crypto.createHash('sha256').update(v).digest('hex');

  test('forgot-password response does not reveal whether the account exists', async () => {
    const { body } = await h.registerResident();
    const a = await request(app).post('/api/auth/forgot-password').send({ email: body.email });
    const b = await request(app).post('/api/auth/forgot-password').send({ email: 'nobody@example.test' });
    expect(a.status).toBe(200);
    expect(a.body).toEqual(b.body);
  });

  test('a valid reset token changes the password once and revokes sessions', async () => {
    const { body } = await h.registerResident();
    const oldCookie = h.refreshCookie(await h.login(body.email));
    const { rows } = await h.query('SELECT id FROM users WHERE email = $1', [body.email]);
    const raw = 'test-reset-token-'.padEnd(40, 'x');
    await h.query(
      `INSERT INTO auth_tokens (user_id, type, token_hash, expires_at) VALUES ($1, 'password_reset', $2, now() + interval '1 hour')`,
      [rows[0].id, sha(raw)]
    );
    const ok = await request(app).post('/api/auth/reset-password').send({ token: raw, password: 'NewPassword456' });
    expect(ok.status).toBe(200);
    expect((await request(app).post('/api/auth/reset-password').send({ token: raw, password: 'Another789xx' })).status).toBe(400);
    expect((await h.login(body.email, 'NewPassword456')).status).toBe(200);
    expect((await request(app).post('/api/auth/refresh').set('Cookie', oldCookie)).status).toBe(401);
  });

  test('verifies an e-mail address with a valid token', async () => {
    const { body } = await h.registerResident();
    const { rows } = await h.query('SELECT id FROM users WHERE email = $1', [body.email]);
    const raw = 'test-verify-token-'.padEnd(40, 'y');
    await h.query(
      `INSERT INTO auth_tokens (user_id, type, token_hash, expires_at) VALUES ($1, 'email_verify', $2, now() + interval '1 day')`,
      [rows[0].id, sha(raw)]
    );
    expect((await request(app).post('/api/auth/verify-email').send({ token: raw })).status).toBe(200);
    const u = await h.query('SELECT email_verified_at FROM users WHERE id = $1', [rows[0].id]);
    expect(u.rows[0].email_verified_at).not.toBeNull();
  });
});

describe('audit log', () => {
  test('records registration and failed logins', async () => {
    const { body } = await h.registerResident();
    await h.login(body.email, 'WrongPass999');
    const { rows } = await h.query(`SELECT action FROM audit_logs ORDER BY id`);
    expect(rows.map((r) => r.action)).toEqual(expect.arrayContaining(['auth.register', 'auth.login_failed']));
  });
});

describe('reference data', () => {
  test('lists the 31 seeded barangays, marked unverified', async () => {
    const res = await request(app).get('/api/reference/barangays');
    expect(res.status).toBe(200);
    expect(res.body.data).toHaveLength(31);
    expect(res.body.data.every((b) => b.reference_verified === false)).toBe(true);
  });
});
