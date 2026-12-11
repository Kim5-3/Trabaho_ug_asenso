'use strict';
const fs = require('node:fs');
const h = require('./helpers');
const config = require('../src/config');
const { app, request } = h;

const auth = (token) => ({ Authorization: `Bearer ${token}` });
const PDF = Buffer.from('%PDF-1.4\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF\n');
const tokenFrom = (link) => new URL(link.replace('/#/', '/')).searchParams.get('token');
const phDate = (days = 0) => new Date(Date.now() + 8 * 3600e3 + days * 86400e3).toISOString().slice(0, 10);

beforeEach(h.resetData);
afterAll(async () => {
  await h.pool.end();
  fs.rmSync(config.uploads.dir, { recursive: true, force: true });
});

let seq = 0;
const staffEmail = () => `staff${Date.now()}${seq++}@example.test`;

async function businessBody() {
  return { name: 'Test Bakery', businessType: 'sole_proprietorship', registrationNumber: 'DTI-TEST-001', address: 'Test Street',
    barangayId: await h.anyBarangayId(), contactPhone: '09171234567', position: 'Owner' };
}

async function ownerWithBusiness() {
  const owner = await h.createUserWithRole('employer');
  const b = await request(app).post('/api/businesses').set(auth(owner.token)).send(await businessBody());
  return { owner, businessId: b.body.id, body: await businessBody() };
}

/** Invites a staff member and completes their account setup; returns their token and id. */
async function inviteAndActivate(base, orgId, ownerToken, extra = {}) {
  const email = staffEmail();
  const inv = await request(app).post(`/api/${base}/${orgId}/staff`).set(auth(ownerToken))
    .send({ displayName: 'Test Staff', email, position: 'HR assistant', ...extra });
  expect(inv.status).toBe(201);
  const set = await request(app).post('/api/auth/reset-password').send({ token: tokenFrom(inv.body.setupLink), password: 'Password123' });
  expect(set.status).toBe(200);
  const login = await h.login(email);
  return { id: inv.body.id, email, token: login.body.accessToken };
}

describe('business staff accounts', () => {
  test('owner invites staff: new employer account with a setup link; staff manage listings but not the business', async () => {
    const { owner, businessId, body } = await ownerWithBusiness();
    const email = staffEmail();
    const inv = await request(app).post(`/api/businesses/${businessId}/staff`).set(auth(owner.token))
      .send({ displayName: 'Test Staff', email, position: 'HR assistant' });
    expect(inv.status).toBe(201);
    expect(inv.body.setupLink).toContain('/#/reset-password?token=');
    expect(inv.body.expiresInHours).toBe(72);

    const { rows: [u] } = await h.query(
      `SELECT r.code AS role, u.invited_by, u.password_hash FROM users u JOIN roles r ON r.id = u.role_id WHERE u.id = $1`, [inv.body.id]);
    expect(u).toEqual({ role: 'employer', invited_by: owner.user.id, password_hash: '!setup-pending' });
    const pending = (await request(app).get(`/api/businesses/${businessId}`).set(auth(owner.token))).body.members;
    expect(pending.map((m) => [m.email, m.is_owner, m.setup_pending])).toEqual([[owner.user.email, true, false], [email, false, true]]);
    expect((await h.query(`SELECT 1 FROM audit_logs WHERE action = 'org.staff_invite' AND entity_id = $1`, [businessId])).rowCount).toBe(1);

    await request(app).post('/api/auth/reset-password').send({ token: tokenFrom(inv.body.setupLink), password: 'Password123' });
    const staff = (await h.login(email)).body.accessToken;
    const mine = await request(app).get('/api/businesses/mine').set(auth(staff));
    expect(mine.body.data.map((b) => b.id)).toEqual([businessId]);

    // Owner-only actions.
    const edit = await request(app).put(`/api/businesses/${businessId}`).set(auth(staff)).send({ ...body, description: 'x' });
    expect(edit.status).toBe(403);
    expect(edit.body.error.message).toMatch(/Only the owner/);
    const doc = await request(app).post(`/api/businesses/${businessId}/documents`).set(auth(staff))
      .field('documentType', 'dti_registration').attach('file', PDF, 'dti.pdf');
    expect(doc.status).toBe(403);
    expect((await request(app).post(`/api/businesses/${businessId}/staff`).set(auth(staff)).send({ displayName: 'X', email: staffEmail() })).status).toBe(403);
    expect((await request(app).put(`/api/businesses/${businessId}`).set(auth(owner.token)).send({ ...body, description: 'x' })).status).toBe(200);
  });

  test('outsiders get 404; an e-mail that already has an account is refused; staff limit', async () => {
    const { owner, businessId } = await ownerWithBusiness();
    const other = await h.createUserWithRole('employer');
    expect((await request(app).post(`/api/businesses/${businessId}/staff`).set(auth(other.token))
      .send({ displayName: 'X', email: staffEmail() })).status).toBe(404);
    const taken = await request(app).post(`/api/businesses/${businessId}/staff`).set(auth(owner.token))
      .send({ displayName: 'X', email: other.user.email.toUpperCase() });
    expect(taken.status).toBe(409);
    expect((await request(app).post(`/api/businesses/${businessId}/staff`).set(auth(owner.token)).send({ displayName: 'X', email: 'nope' })).status).toBe(400);
    const resident = await h.createUserWithRole('resident');
    expect((await request(app).post(`/api/businesses/${businessId}/staff`).set(auth(resident.token))
      .send({ displayName: 'X', email: staffEmail() })).status).toBe(403);

    for (let i = 0; i < 19; i++) {
      await h.query(`INSERT INTO users (email, password_hash, role_id, display_name) VALUES ($1, 'x', (SELECT id FROM roles WHERE code = 'employer'), 'Filler')`, [`filler${i}-${staffEmail()}`]);
      await h.query(`INSERT INTO employer_members (business_id, user_id) SELECT $1, id FROM users WHERE email LIKE $2`, [businessId, `filler${i}-%`]);
    }
    const full = await request(app).post(`/api/businesses/${businessId}/staff`).set(auth(owner.token)).send({ displayName: 'X', email: staffEmail() });
    expect(full.status).toBe(409);
    expect(full.body.error.message).toMatch(/up to 20/);
  });

  test('a new link only while the invite is unused; removal deactivates the invited account and signs it out', async () => {
    const { owner, businessId } = await ownerWithBusiness();
    const email = staffEmail();
    const inv = await request(app).post(`/api/businesses/${businessId}/staff`).set(auth(owner.token)).send({ displayName: 'Test Staff', email });
    const again = await request(app).post(`/api/businesses/${businessId}/staff/${inv.body.id}/setup-link`).set(auth(owner.token));
    expect(again.status).toBe(200);
    // The first link no longer works.
    expect((await request(app).post('/api/auth/reset-password').send({ token: tokenFrom(inv.body.setupLink), password: 'Password123' })).status).toBe(400);
    expect((await request(app).post('/api/auth/reset-password').send({ token: tokenFrom(again.body.setupLink), password: 'Password123' })).status).toBe(200);
    expect((await request(app).post(`/api/businesses/${businessId}/staff/${inv.body.id}/setup-link`).set(auth(owner.token))).status).toBe(409);

    const staff = (await h.login(email)).body.accessToken;
    expect((await request(app).get(`/api/businesses/${businessId}`).set(auth(staff))).status).toBe(200);
    expect((await request(app).delete(`/api/businesses/${businessId}/staff/${owner.user.id}`).set(auth(owner.token))).status).toBe(422);
    const rm = await request(app).delete(`/api/businesses/${businessId}/staff/${inv.body.id}`).set(auth(owner.token));
    expect(rm.body).toEqual({ removed: true, accountDeactivated: true });
    expect((await request(app).get(`/api/businesses/${businessId}`).set(auth(staff))).status).toBe(401);
    expect((await h.login(email)).status).not.toBe(200);
    expect((await h.query(`SELECT 1 FROM audit_logs WHERE action = 'org.staff_remove' AND entity_id = $1`, [businessId])).rowCount).toBe(1);
  });

  test('ownership can be handed to a staff member who has set up their account', async () => {
    const { owner, businessId, body } = await ownerWithBusiness();
    const pending = await request(app).post(`/api/businesses/${businessId}/staff`).set(auth(owner.token)).send({ displayName: 'Pending', email: staffEmail() });
    expect((await request(app).post(`/api/businesses/${businessId}/staff/${pending.body.id}/make-owner`).set(auth(owner.token))).status).toBe(422);

    const staff = await inviteAndActivate('businesses', businessId, owner.token);
    const t = await request(app).post(`/api/businesses/${businessId}/staff/${staff.id}/make-owner`).set(auth(owner.token));
    expect(t.status).toBe(200);
    const { rows: [b] } = await h.query('SELECT owner_user_id FROM businesses WHERE id = $1', [businessId]);
    expect(b.owner_user_id).toBe(staff.id);
    expect((await request(app).put(`/api/businesses/${businessId}`).set(auth(owner.token)).send(body)).status).toBe(403);
    expect((await request(app).put(`/api/businesses/${businessId}`).set(auth(staff.token)).send(body)).status).toBe(200);
    const n = await h.query(`SELECT title FROM notifications WHERE user_id = $1 AND type = 'org_staff'`, [staff.id]);
    expect(n.rows[0].title).toBe('You are now the owner of Test Bakery');
    // The previous owner stays as staff and can be removed by the new owner; a self-registered account is not deactivated.
    const rm = await request(app).delete(`/api/businesses/${businessId}/staff/${owner.user.id}`).set(auth(staff.token));
    expect(rm.body).toEqual({ removed: true, accountDeactivated: false });
  });

  test('erasing the owner passes the business to staff and keeps its listings open', async () => {
    const { owner, businessId } = await ownerWithBusiness();
    const staff = await inviteAndActivate('businesses', businessId, owner.token);
    await h.query(`UPDATE businesses SET verification_status = 'verified' WHERE id = $1`, [businessId]);
    const { rows: [v] } = await h.query(
      `INSERT INTO job_vacancies (business_id, title, description, category_id, employment_type, openings, status, posted_by, application_deadline)
       VALUES ($1, 'Test Baker', 'Test', (SELECT id FROM job_categories LIMIT 1), 'full_time', 1, 'approved', $2, $3) RETURNING id`,
      [businessId, owner.user.id, phDate(10)]);
    const del = await request(app).post('/api/auth/delete-account').set(auth(owner.token)).send({ password: 'Password123', confirm: 'DELETE' });
    expect(del.status).toBe(200);
    const { rows: [b] } = await h.query('SELECT owner_user_id FROM businesses WHERE id = $1', [businessId]);
    expect(b.owner_user_id).toBe(staff.id);
    expect((await h.query('SELECT status FROM job_vacancies WHERE id = $1', [v.id])).rows[0].status).toBe('approved');
    const members = (await request(app).get(`/api/businesses/${businessId}`).set(auth(staff.token))).body.members;
    expect(members.map((m) => [m.id, m.is_owner])).toEqual([[staff.id, true]]);
  });
});

describe('training provider staff accounts', () => {
  async function verifiedProviderWithStaff() {
    const owner = await h.createUserWithRole('training_provider');
    const peso = await h.createUserWithRole('peso_officer');
    const p = await request(app).post('/api/training-providers').set(auth(owner.token)).send({
      name: 'Test Skills Center', providerType: 'tvi_private', address: 'Test Street', barangayId: await h.anyBarangayId(), contactPhone: '09171234567' });
    const doc = await request(app).post(`/api/training-providers/${p.body.id}/documents`).set(auth(owner.token))
      .field('documentType', 'tesda_registration').attach('file', PDF, 'tesda.pdf');
    await request(app).post(`/api/training-providers/${p.body.id}/decision`).set(auth(peso.token)).send({ decision: 'verified' });
    const staff = await inviteAndActivate('training-providers', p.body.id, owner.token);
    return { owner, peso, staff, providerId: p.body.id, docFileId: doc.body.documents[0].file_id };
  }

  test('staff run programmes and enrollees and are notified; only the owner edits the institution', async () => {
    const { owner, peso, staff, providerId, docFileId } = await verifiedProviderWithStaff();
    const mine = await request(app).get('/api/training-providers/mine').set(auth(staff.token));
    expect(mine.body.data.map((p) => p.id)).toEqual([providerId]);
    const view = await request(app).get(`/api/training-providers/${providerId}`).set(auth(staff.token));
    expect(view.body.members.map((m) => m.is_owner)).toEqual([true, false]);
    expect((await request(app).get(`/api/files/${docFileId}/download`).set(auth(staff.token))).status).toBe(200);
    const edit = await request(app).put(`/api/training-providers/${providerId}`).set(auth(staff.token))
      .send({ name: 'Renamed', providerType: 'tvi_private', address: 'Test Street', barangayId: await h.anyBarangayId() });
    expect(edit.status).toBe(403);

    const prog = await request(app).post('/api/training-programs').set(auth(staff.token)).send({
      providerId, title: 'Test Course', description: 'A test course.', submit: true, slots: 2, fee: 0,
      categoryId: (await h.query(`SELECT id FROM program_categories WHERE domain = 'training' LIMIT 1`)).rows[0].id,
      applicationDeadline: phDate(10), startDate: phDate(12), endDate: phDate(20),
      skills: (await h.query('SELECT id FROM skills ORDER BY id LIMIT 1')).rows.map((r) => r.id),
    });
    expect(prog.status).toBe(201);
    await request(app).post(`/api/training-programs/${prog.body.id}/review`).set(auth(peso.token)).send({ decision: 'approved' });
    const approved = await h.query(`SELECT user_id FROM notifications WHERE type = 'training_review'`);
    expect(approved.rows.map((r) => r.user_id).sort()).toEqual([owner.user.id, staff.id].sort());

    const { body } = await h.registerResident();
    const res = (await h.login(body.email)).body.accessToken;
    const e = await request(app).post(`/api/training-programs/${prog.body.id}/enroll`).set(auth(res)).send({});
    const notified = await h.query(`SELECT user_id FROM notifications WHERE type = 'new_enrollment'`);
    expect(notified.rows.map((r) => r.user_id).sort()).toEqual([owner.user.id, staff.id].sort());
    const list = await request(app).get(`/api/training-programs/${prog.body.id}/enrollments`).set(auth(staff.token));
    expect(list.body.data).toHaveLength(1);
    for (const s of ['accepted', 'enrolled', 'completed']) {
      expect((await request(app).patch(`/api/enrollments/${e.body.id}/status`).set(auth(staff.token)).send({ status: s })).status).toBe(200);
    }
    const cert = await request(app).post(`/api/enrollments/${e.body.id}/certificate`).set(auth(staff.token)).attach('file', PDF, 'certificate.pdf');
    expect(cert.status).toBe(201);
    expect((await request(app).get(`/api/files/${cert.body.certificate_file_id}/download`).set(auth(owner.token))).status).toBe(200);

    // Once removed, the staff member loses access at once.
    await request(app).delete(`/api/training-providers/${providerId}/staff/${staff.id}`).set(auth(owner.token));
    expect((await request(app).get(`/api/training-providers/${providerId}`).set(auth(staff.token))).status).toBe(401);
  });

  test('a new institution has its owner as member; erasing an owner without staff still closes their programmes', async () => {
    const owner = await h.createUserWithRole('training_provider');
    const p = await request(app).post('/api/training-providers').set(auth(owner.token)).send({
      name: 'Solo Center', providerType: 'tvi_private', address: 'Test Street', barangayId: await h.anyBarangayId() });
    const { rows } = await h.query('SELECT user_id, is_owner FROM provider_members WHERE provider_id = $1', [p.body.id]);
    expect(rows).toEqual([{ user_id: owner.user.id, is_owner: true }]);
    await h.query(`INSERT INTO training_programs (provider_id, created_by, title, description, category_id, slots, status, application_deadline)
      VALUES ($1, $3, 'Solo Course', 'Test', (SELECT id FROM program_categories WHERE domain = 'training' LIMIT 1), 5, 'approved', $2)`,
    [p.body.id, phDate(5), owner.user.id]);
    await request(app).post('/api/auth/delete-account').set(auth(owner.token)).send({ password: 'Password123', confirm: 'DELETE' });
    expect((await h.query('SELECT status FROM training_programs WHERE provider_id = $1', [p.body.id])).rows[0].status).toBe('closed');
  });
});
