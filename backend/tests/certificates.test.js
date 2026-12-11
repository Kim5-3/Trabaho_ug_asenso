'use strict';
const fs = require('node:fs');
const h = require('./helpers');
const config = require('../src/config');
const { app, request } = h;

beforeEach(h.resetData);
afterAll(async () => {
  await h.pool.end();
  fs.rmSync(config.uploads.dir, { recursive: true, force: true });
});

const auth = (token) => ({ Authorization: `Bearer ${token}` });
const PDF = Buffer.from('%PDF-1.4\n% test certificate\n');

async function resident(lastName) {
  const { body } = await h.registerResident({ lastName });
  const res = await h.login(body.email);
  return { token: res.body.accessToken, id: res.body.user.id };
}

async function certify(r, name, { copy = false } = {}) {
  const res = await request(app).post('/api/residents/me/profile/certifications').set(auth(r.token)).send({ name, issuingBody: 'TESDA' });
  const certId = res.body.certifications.find((c) => c.name === name).id;
  if (copy) {
    const up = await request(app).post(`/api/residents/me/profile/certifications/${certId}/file`).set(auth(r.token)).attach('file', PDF, 'copy.pdf');
    expect(up.status).toBe(201);
  }
  return certId;
}

const list = (token, query = {}) => request(app).get('/api/certificates/residents').query(query).set(auth(token));

describe('PESO certificate lists', () => {
  test('resident certificates: pending queue (copies first), counts, filters, decided list', async () => {
    const peso = await h.createUserWithRole('peso_officer');
    const noCopy = await resident('Alpha');
    const withCopy = await resident('Bravo');
    const done = await resident('Charlie');
    await certify(noCopy, 'Welding NC I');
    const copyCert = await certify(withCopy, 'Bread and Pastry NC II', { copy: true });
    const doneCert = await certify(done, 'Driving NC II', { copy: true });
    await request(app).post(`/api/residents/${done.id}/certifications/${doneCert}/decision`).set(auth(peso.token)).send({ decision: 'verified' });

    const pending = await list(peso.token);
    expect(pending.status).toBe(200);
    expect(pending.body.counts).toEqual({ pending: 2, verified: 1 });
    expect(pending.body.scope).toBe('citywide');
    expect(pending.body.data.map((c) => c.name)).toEqual(['Bread and Pastry NC II', 'Welding NC I']);
    expect(pending.body.data[0]).toMatchObject({ id: copyCert, resident_id: withCopy.id, last_name: 'Bravo', file_name: 'copy.pdf',
      file_type: 'application/pdf', issuing_body: 'TESDA', staff_managed: false });
    expect(pending.body.data[1].file_id).toBeNull();

    expect((await list(peso.token, { withCopy: 'true' })).body.data.map((c) => c.id)).toEqual([copyCert]);
    expect((await list(peso.token, { q: 'weld' })).body.data.map((c) => c.last_name)).toEqual(['Alpha']);
    expect((await list(peso.token, { q: 'charlie', status: 'verified' })).body.data.map((c) => c.id)).toEqual([doneCert]);
    const verified = await list(peso.token, { status: 'verified' });
    expect(verified.body.data[0]).toMatchObject({ id: doneCert, verification_status: 'verified', verified_by_name: expect.any(String) });
    expect((await list(peso.token, { status: 'bogus' })).status).toBe(400);
  });

  test('only certificate checkers can list; erased residents are left out', async () => {
    const r = await resident('Delta');
    await certify(r, 'Carpentry NC II', { copy: true });
    for (const role of ['barangay_staff', 'employer', 'training_provider', 'resident']) {
      const u = await h.createUserWithRole(role);
      expect((await list(u.token)).status).toBe(403);
      expect((await request(app).get('/api/certificates/training').set(auth(u.token))).status).toBe(403);
    }
    const admin = await h.createUserWithRole('super_admin');
    expect((await list(admin.token)).body.data).toHaveLength(1);
    await request(app).post('/api/auth/delete-account').set(auth(r.token)).send({ password: 'Password123', confirm: 'DELETE' });
    expect((await list(admin.token)).body).toMatchObject({ data: [], total: 0, counts: {} });
  });

  test('training completion certificates list programme, provider and file; search', async () => {
    const peso = await h.createUserWithRole('peso_officer');
    const owner = await h.createUserWithRole('training_provider');
    const r = await resident('Echo');
    const one = async (sql, params) => (await h.query(sql, params)).rows[0].id;
    const prov = await one(`INSERT INTO training_providers (owner_user_id, name, provider_type, address, verification_status, data_origin)
      VALUES ($1, 'Test Skills Center', 'other', 'Test St', 'verified', 'test') RETURNING id`, [owner.user.id]);
    const prog = await one(`INSERT INTO training_programs (provider_id, created_by, title, description, category_id, slots, application_deadline, status, data_origin)
      VALUES ($1, $2, 'Test Bread Course', 'Test', (SELECT id FROM program_categories WHERE domain = 'training' LIMIT 1), 5, current_date, 'closed', 'test')
      RETURNING id`, [prov, owner.user.id]);
    const file = await one(`INSERT INTO files (owner_user_id, purpose, original_name, stored_name, mime_type, size_bytes, sha256)
      VALUES ($1, 'certificate', 'completion.pdf', 'test-stored-name', 'application/pdf', 10, 'x') RETURNING id`, [r.id]);
    await h.query(`INSERT INTO training_enrollments (program_id, resident_id, status, completed_at, certificate_file_id)
      VALUES ($1, $2, 'completed', now(), $3)`, [prog, r.id, file]);
    // A completed enrollment without a certificate is not listed.
    const other = await resident('Foxtrot');
    await h.query(`INSERT INTO training_enrollments (program_id, resident_id, status, completed_at) VALUES ($1, $2, 'completed', now())`, [prog, other.id]);

    const res = await request(app).get('/api/certificates/training').set(auth(peso.token));
    expect(res.status).toBe(200);
    expect(res.body.data).toHaveLength(1);
    expect(res.body.data[0]).toMatchObject({ resident_id: r.id, last_name: 'Echo', program_title: 'Test Bread Course',
      provider_name: 'Test Skills Center', file_id: file, file_name: 'completion.pdf' });
    expect((await request(app).get('/api/certificates/training').query({ q: 'skills center' }).set(auth(peso.token))).body.total).toBe(1);
    expect((await request(app).get('/api/certificates/training').query({ q: 'nothing like this' }).set(auth(peso.token))).body.total).toBe(0);
  });
});
