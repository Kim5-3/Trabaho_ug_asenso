'use strict';
const fs = require('node:fs');
const path = require('node:path');
const h = require('./helpers');
const { app, request } = h;
const config = require('../src/config');
const { phDate } = require('../src/utils/dates');

const auth = (token) => ({ Authorization: `Bearer ${token}` });
beforeEach(h.resetData);
afterAll(() => {
  fs.rmSync(config.uploads.dir, { recursive: true, force: true });
  return h.pool.end();
});

const one = async (sql, params) => (await h.query(sql, params)).rows[0].id;
const tokenFrom = (link) => new URL(link.replace('/#/', '/')).searchParams.get('token');

describe('staff accounts', () => {
  test('admin creates a barangay staff account; the person sets a password with the one-time link and gets barangay scope', async () => {
    const admin = await h.createUserWithRole('super_admin');
    const [b1, b2] = (await h.query('SELECT id FROM barangays ORDER BY id LIMIT 2')).rows.map((r) => r.id);
    const created = await request(app).post('/api/admin/users').set(auth(admin.token))
      .send({ email: 'New.Staff@example.test', displayName: 'New Staff', role: 'barangay_staff', barangayIds: [b1] });
    expect(created.status).toBe(201);
    expect(created.body.setupLink).toMatch(/\/#\/reset-password\?token=/);
    expect(created.body.emailStatus).toBeDefined();
    // No usable password before setup.
    expect((await h.login('new.staff@example.test', 'Password123')).status).toBe(401);
    const reset = await request(app).post('/api/auth/reset-password').send({ token: tokenFrom(created.body.setupLink), password: 'Password123' });
    expect(reset.status).toBeLessThan(300);
    const login = await h.login('new.staff@example.test', 'Password123');
    expect(login.status).toBe(200);
    expect(login.body.user.role).toBe('barangay_staff');

    expect((await request(app).post('/api/admin/users').set(auth(admin.token))
      .send({ email: 'new.staff@example.test', displayName: 'Dup', role: 'peso_officer' })).status).toBe(409);
    expect((await request(app).post('/api/admin/users').set(auth(admin.token))
      .send({ email: 'x@example.test', displayName: 'X', role: 'resident' })).status).toBe(400);

    const id = created.body.id;
    const assign = await request(app).put(`/api/admin/users/${id}/barangays`).set(auth(admin.token)).send({ barangayIds: [b1, b2] });
    expect(assign.status).toBe(200);
    const detail = await request(app).get(`/api/admin/users/${id}`).set(auth(admin.token));
    expect(detail.body.barangays.map((b) => b.id).sort()).toEqual([b1, b2].sort());
    expect(detail.body.recentActivity.map((a) => a.action)).toEqual(expect.arrayContaining(['user.create_staff', 'user.barangays_assign']));

    const actions = (await h.query(`SELECT action FROM audit_logs WHERE entity_id = $1 ORDER BY id`, [id])).rows.map((r) => r.action);
    expect(actions).toEqual(expect.arrayContaining(['user.create_staff', 'auth.password_reset', 'user.barangays_assign', 'user.view']));
  });

  test('only users.manage holders; PESO cannot manage users', async () => {
    const peso = await h.createUserWithRole('peso_officer');
    expect((await request(app).get('/api/admin/users').set(auth(peso.token))).status).toBe(403);
    expect((await request(app).get('/api/admin/audit').set(auth(peso.token))).status).toBe(403);
    expect((await request(app).get('/api/admin/settings').set(auth(peso.token))).status).toBe(403);
    const admin = await h.createUserWithRole('super_admin');
    const list = await request(app).get('/api/admin/users?role=peso_officer').set(auth(admin.token));
    expect(list.status).toBe(200);
    expect(list.body.total).toBe(1);
    expect(list.body.countsByRole.super_admin).toBe(1);
  });

  test('suspension ends sessions at once; the last administrator cannot be removed; nobody changes their own account', async () => {
    const admin = await h.createUserWithRole('super_admin');
    const peso = await h.createUserWithRole('peso_officer');
    expect((await request(app).get('/api/auth/me').set(auth(peso.token))).status).toBe(200);
    const s = await request(app).patch(`/api/admin/users/${peso.user.id}/status`).set(auth(admin.token)).send({ status: 'suspended', reason: 'Left office' });
    expect(s.status).toBe(200);
    expect(s.body.sessionsEnded).toBeGreaterThanOrEqual(1);
    expect((await request(app).get('/api/auth/me').set(auth(peso.token))).status).toBe(401);
    expect((await h.login(peso.email)).status).toBe(403);
    await request(app).patch(`/api/admin/users/${peso.user.id}/status`).set(auth(admin.token)).send({ status: 'active' });
    expect((await h.login(peso.email)).status).toBe(200);

    expect((await request(app).patch(`/api/admin/users/${admin.user.id}/status`).set(auth(admin.token)).send({ status: 'suspended' })).status).toBe(403);
    // A second admin cannot remove the only other active admin's role... but can once there are two.
    const admin2 = await h.createUserWithRole('super_admin');
    const demote = await request(app).patch(`/api/admin/users/${admin.user.id}/role`).set(auth(admin2.token)).send({ role: 'peso_officer' });
    expect(demote.status).toBe(200);
    const login = await h.login(admin.email);
    const last = await request(app).patch(`/api/admin/users/${admin2.user.id}/status`).set(auth(login.body.accessToken)).send({ status: 'suspended' });
    expect(last.status).toBe(403); // admin is now a PESO officer: no users.manage

    // Resident roles never change.
    const { body } = await h.registerResident();
    const rid = (await h.query('SELECT id FROM users WHERE email = $1', [body.email])).rows[0].id;
    expect((await request(app).patch(`/api/admin/users/${rid}/role`).set(auth(admin2.token)).send({ role: 'peso_officer' })).status).toBe(422);
    expect((await request(app).put(`/api/admin/users/${rid}/barangays`).set(auth(admin2.token)).send({ barangayIds: [] })).status).toBe(422);
  });

  test('the only active administrator cannot be suspended or erased', async () => {
    const admin = await h.createUserWithRole('super_admin');
    const other = await h.createUserWithRole('super_admin');
    await h.query(`UPDATE users SET status = 'suspended' WHERE id = $1`, [admin.user.id]);
    // "other" is the only active admin; a suspended admin cannot act, so check through the service directly.
    const svc = require('../src/services/admin.service');
    await expect(svc.setStatus({ id: admin.user.id }, other.user.id, { status: 'suspended' }, null)).rejects.toMatchObject({ status: 422 });
    const erasure = require('../src/services/erasure.service');
    await expect(erasure.eraseByAdmin({ id: admin.user.id }, other.user.id, 'x', null)).rejects.toMatchObject({ status: 422 });
  });
});

describe('production configuration guard', () => {
  test('lists unsafe settings; a safe set passes', () => {
    const { productionProblems } = require('../src/config');
    const base = { jwt: { accessSecret: 'x'.repeat(48) }, corsOrigins: ['https://trabaho.example.gov.ph'], appPublicUrl: 'https://trabaho.example.gov.ph',
      mlService: { url: '', token: '' } };
    expect(productionProblems(base)).toEqual([]);
    const bad = productionProblems({ jwt: { accessSecret: 'short' }, corsOrigins: ['http://x'], appPublicUrl: 'http://x', mlService: { url: 'http://ml', token: '' } });
    expect(bad).toHaveLength(4);
    expect(productionProblems({ ...base, corsOrigins: [] })).toEqual(['CORS_ORIGINS must list the web app origin(s)']);
  });
});

describe('audit log and settings', () => {
  test('audit list filters by period, action and actor; settings update validated and audited', async () => {
    const admin = await h.createUserWithRole('super_admin');
    await h.query(`INSERT INTO audit_logs (action, entity_type, entity_id, created_at) VALUES ('old.thing', 'x', '1', now() - interval '30 days')`);
    const list = await request(app).get('/api/admin/audit').set(auth(admin.token));
    expect(list.status).toBe(200);
    expect(list.body.data.some((a) => a.action === 'auth.login')).toBe(true);
    expect(list.body.data.some((a) => a.action === 'old.thing')).toBe(false);
    const wide = await request(app).get(`/api/admin/audit?from=${phDate(-40)}&action=old`).set(auth(admin.token));
    expect(wide.body.data.map((a) => a.action)).toEqual(['old.thing']);
    const byActor = await request(app).get(`/api/admin/audit?actor=${encodeURIComponent(admin.email)}`).set(auth(admin.token));
    expect(byActor.body.data.every((a) => a.actor_user_id === admin.user.id)).toBe(true);
    expect((await request(app).get('/api/admin/audit/actions').set(auth(admin.token))).body.data.length).toBeGreaterThan(0);

    const settings = await request(app).get('/api/admin/settings').set(auth(admin.token));
    expect(settings.body.data.map((s) => s.key)).toEqual(['analytics.small_count_threshold', 'privacy.notice_version', 'referrals.reminder_days']);
    expect((await request(app).put('/api/admin/settings/referrals.reminder_days').set(auth(admin.token)).send({ value: 0 })).status).toBe(422);
    expect((await request(app).put('/api/admin/settings/matching.weights').set(auth(admin.token)).send({ value: 1 })).status).toBe(404);
    const ok = await request(app).put('/api/admin/settings/referrals.reminder_days').set(auth(admin.token)).send({ value: 21 });
    expect(ok.status).toBe(200);
    expect((await h.query(`SELECT value FROM system_settings WHERE key = 'referrals.reminder_days'`)).rows[0].value).toBe(21);
    const log = (await h.query(`SELECT details FROM audit_logs WHERE action = 'settings.update'`)).rows[0].details;
    expect(log).toEqual({ from: 14, to: 21 });
  });
});

describe('account erasure (RA 10173)', () => {
  async function residentWithHistory() {
    const { body } = await h.registerResident({ firstName: 'Maria', lastName: 'Santos' });
    const login = await h.login(body.email);
    const rid = login.body.user.id;
    await h.query(`UPDATE resident_profiles SET birth_date = '1995-05-05', street_address = 'Purok 3', headline = 'Cook' WHERE user_id = $1`, [rid]);
    const skill = await one('SELECT id FROM skills ORDER BY id LIMIT 1');
    await h.query('INSERT INTO resident_skills (resident_id, skill_id) VALUES ($1, $2)', [rid, skill]);

    const employer = await h.createUserWithRole('employer');
    const peso = await h.createUserWithRole('peso_officer');
    const cat = await one('SELECT id FROM job_categories ORDER BY id LIMIT 1');
    const biz = await one(`INSERT INTO businesses (owner_user_id, name, business_type, address, barangay_id, verification_status)
      VALUES ($1, 'Biz', 'other', 'St', (SELECT id FROM barangays LIMIT 1), 'verified') RETURNING id`, [employer.user.id]);
    const vac = async () => one(`INSERT INTO job_vacancies (business_id, posted_by, title, description, category_id, employment_type, openings,
        application_deadline, status, published_at) VALUES ($1, $2, 'Job', 'D', $3, 'full_time', 1, $4, 'approved', now()) RETURNING id`,
    [biz, employer.user.id, cat, phDate(10)]);
    const [v1, v2] = [await vac(), await vac()];
    const open = await one(`INSERT INTO job_applications (vacancy_id, resident_id, cover_note) VALUES ($1, $2, 'Please hire me') RETURNING id`, [v1, rid]);
    const hired = await one(`INSERT INTO job_applications (vacancy_id, resident_id, status) VALUES ($1, $2, 'hired') RETURNING id`, [v2, rid]);
    await h.query(`INSERT INTO employment_outcomes (resident_id, outcome_type, job_application_id, reported_by, review_status, confirmed_at, notes)
      VALUES ($1, 'hired', $2, $3, 'confirmed', now(), 'Started Monday')`, [rid, hired, employer.user.id]);
    await h.query(`INSERT INTO referrals (resident_id, referred_by, referral_type, vacancy_id, reason, reference_no, slip_note)
      VALUES ($1, $2, 'job', $3, 'Has cooking experience', 'ERASE00001', 'Bring ID')`, [rid, peso.user.id, v1]);
    await h.query(`INSERT INTO notifications (user_id, type, title, body) VALUES ($1, 'test', 'Hi', 'Body')`, [rid]);

    fs.mkdirSync(config.uploads.dir, { recursive: true });
    const stored = `${require('node:crypto').randomUUID()}.pdf`;
    fs.writeFileSync(path.join(config.uploads.dir, stored), '%PDF-1.4 test');
    await h.query(`INSERT INTO files (owner_user_id, purpose, original_name, stored_name, mime_type, size_bytes, sha256)
      VALUES ($1, 'certificate', 'cert.pdf', $2, 'application/pdf', 13, repeat('a', 64))`, [rid, stored]);
    return { body, login, rid, open, hired, stored, employer, peso };
  }

  async function expectErased({ rid, open, hired, stored }) {
    const u = (await h.query('SELECT email, display_name, deleted_at, status FROM users WHERE id = $1', [rid])).rows[0];
    expect(u.email).toBe(`erased-${rid}@erased.invalid`);
    expect(u.display_name).toBe('Erased account');
    expect(u.status).toBe('deactivated');
    expect(u.deleted_at).not.toBeNull();
    const p = (await h.query('SELECT * FROM resident_profiles WHERE user_id = $1', [rid])).rows[0];
    expect(p).toMatchObject({ first_name: 'Erased', last_name: 'account', birth_date: null, street_address: null, headline: null });
    expect(p.barangay_id).not.toBeNull(); // kept for statistics
    expect((await h.query('SELECT count(*)::int n FROM resident_skills WHERE resident_id = $1', [rid])).rows[0].n).toBe(0);
    const apps = Object.fromEntries((await h.query('SELECT id, status, cover_note FROM job_applications WHERE resident_id = $1', [rid])).rows.map((r) => [r.id, r]));
    expect(apps[open]).toMatchObject({ status: 'withdrawn', cover_note: null });
    expect(apps[hired].status).toBe('hired'); // the fact of the hire stays
    const ref = (await h.query('SELECT status, reason, slip_note FROM referrals WHERE resident_id = $1', [rid])).rows[0];
    expect(ref).toMatchObject({ status: 'cancelled', reason: 'Removed (account erased)', slip_note: null });
    expect((await h.query('SELECT notes, review_status FROM employment_outcomes WHERE resident_id = $1', [rid])).rows[0])
      .toEqual({ notes: null, review_status: 'confirmed' });
    expect((await h.query('SELECT count(*)::int n FROM files WHERE owner_user_id = $1', [rid])).rows[0].n).toBe(0);
    expect(fs.existsSync(path.join(config.uploads.dir, stored))).toBe(false);
    expect((await h.query('SELECT count(*)::int n FROM notifications WHERE user_id = $1', [rid])).rows[0].n).toBe(0);
  }

  test('a resident deletes their own account: password and DELETE required; personal data removed, facts kept, file removed from disk', async () => {
    const r = await residentWithHistory();
    const token = r.login.body.accessToken;
    expect((await request(app).post('/api/auth/delete-account').set(auth(token)).send({ password: 'wrong', confirm: 'DELETE' })).status).toBe(400);
    expect((await request(app).post('/api/auth/delete-account').set(auth(token)).send({ password: 'Password123', confirm: 'yes' })).status).toBe(400);
    const res = await request(app).post('/api/auth/delete-account').set(auth(token)).send({ password: 'Password123', confirm: 'DELETE' });
    expect(res.status).toBe(200);
    expect(res.body).toEqual({ erased: true, filesDeleted: 1 });
    await expectErased(r);
    expect((await request(app).get('/api/auth/me').set(auth(token))).status).toBe(401);
    expect((await h.login(r.body.email)).status).toBe(401);
    // The e-mail can be used again for a new account.
    expect((await h.registerResident({ email: r.body.email })).res.status).toBe(201);
    const log = (await h.query(`SELECT actor_user_id, details FROM audit_logs WHERE action = 'user.erased_self'`)).rows[0];
    expect(log.actor_user_id).toBeNull();
    expect(log.details).toMatchObject({ role: 'resident', files_deleted: 1, jobApplicationsWithdrawn: 1, referralsCancelled: 1 });
    expect(JSON.stringify(log.details)).not.toMatch(/Maria|Santos|@/);

    // Reports and the outcome list no longer show the name.
    const peso = r.peso;
    const out = await request(app).get('/api/reports/outcomes').set(auth(peso.token));
    expect(JSON.stringify(out.body.rows)).not.toMatch(/Maria|Santos/);
  });

  test('staff cannot erase their own account; admin erases a resident with a reason', async () => {
    const peso = await h.createUserWithRole('peso_officer');
    expect((await request(app).post('/api/auth/delete-account').set(auth(peso.token)).send({ password: 'Password123', confirm: 'DELETE' })).status).toBe(403);
    const r = await residentWithHistory();
    const admin = await h.createUserWithRole('super_admin');
    expect((await request(app).post(`/api/admin/users/${r.rid}/erase`).set(auth(admin.token)).send({ reason: 'Request by letter' })).status).toBe(400);
    const res = await request(app).post(`/api/admin/users/${r.rid}/erase`).set(auth(admin.token)).send({ reason: 'Request by letter', confirm: 'ERASE' });
    expect(res.status).toBe(200);
    expect(res.body).toMatchObject({ erased: true, filesDeleted: 1, jobApplicationsWithdrawn: 1 });
    await expectErased(r);
    expect((await request(app).get(`/api/admin/users/${r.rid}`).set(auth(admin.token))).status).toBe(404);
    expect((await request(app).post(`/api/admin/users/${admin.user.id}/erase`).set(auth(admin.token)).send({ reason: 'x', confirm: 'ERASE' })).status).toBe(403);
    const log = (await h.query(`SELECT actor_user_id, details FROM audit_logs WHERE action = 'user.erased'`)).rows[0];
    expect(log).toMatchObject({ actor_user_id: admin.user.id, details: expect.objectContaining({ reason: 'Request by letter' }) });
  });

  test('erasing an employer closes the open vacancies of their business', async () => {
    const r = await residentWithHistory();
    const res = await request(app).post('/api/auth/delete-account').set(auth(r.employer.token)).send({ password: 'Password123', confirm: 'DELETE' });
    expect(res.status).toBe(200);
    const open = (await h.query(`SELECT count(*)::int n FROM job_vacancies v JOIN businesses b ON b.id = v.business_id
      WHERE b.owner_user_id = $1 AND v.status = 'approved'`, [r.employer.user.id])).rows[0].n;
    expect(open).toBe(0);
    // Their applicant's hire record is untouched.
    expect((await h.query(`SELECT status FROM job_applications WHERE id = $1`, [r.hired])).rows[0].status).toBe('hired');
  });
});
