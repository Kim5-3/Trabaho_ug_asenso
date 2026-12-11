'use strict';
const fs = require('node:fs');
const path = require('node:path');
const h = require('./helpers');
const config = require('../src/config');
const { app, request } = h;

const auth = (token) => ({ Authorization: `Bearer ${token}` });
const PDF = Buffer.from('%PDF-1.4\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF\n');
const PNG = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(32)]);
const FAKE_PDF_EXE = Buffer.concat([Buffer.from('MZ'), Buffer.alloc(64)]); // executable disguised as .pdf

beforeEach(h.resetData);
afterAll(async () => {
  await h.pool.end();
  fs.rmSync(config.uploads.dir, { recursive: true, force: true });
});

async function barangayId() {
  return (await h.query('SELECT id FROM barangays ORDER BY id LIMIT 1')).rows[0].id;
}

async function businessBody(overrides = {}) {
  return {
    name: 'Test Bakery', businessType: 'sole_proprietorship', registrationNumber: 'DTI-TEST-001',
    address: 'Test Street', barangayId: await barangayId(), contactPhone: '09171234567',
    latitude: 9.12, longitude: 125.53, position: 'Owner',
    ...overrides,
  };
}

async function employerWithBusiness(overrides) {
  const employer = await h.createUserWithRole('employer');
  const res = await request(app).post('/api/businesses').set(auth(employer.token)).send(await businessBody(overrides));
  return { employer, business: res.body, res };
}

const upload = (token, businessId, buffer, filename, documentType = 'dti_registration') =>
  request(app).post(`/api/businesses/${businessId}/documents`).set(auth(token))
    .field('documentType', documentType).attach('file', buffer, filename);

describe('business registration', () => {
  test('employer registers a business: pending, owner membership, unverified location, verifiers alerted', async () => {
    const peso = await h.createUserWithRole('peso_officer');
    const { employer, business, res } = await employerWithBusiness();
    expect(res.status).toBe(201);
    expect(business.verification_status).toBe('pending');
    expect(business.location_verified).toBe(false);
    expect(business.latitude).toBeCloseTo(9.12);
    expect(business.members[0]).toMatchObject({ id: employer.user.id, is_owner: true, position: 'Owner' });

    const mine = await request(app).get('/api/businesses/mine').set(auth(employer.token));
    expect(mine.body.data).toHaveLength(1);
    const n = await h.query(`SELECT 1 FROM notifications WHERE user_id = $1 AND type = 'admin_alert'`, [peso.user.id]);
    expect(n.rowCount).toBe(1);
  });

  test('validates fields: barangay required in Cabadbaran, coordinates both-or-neither and inside PH', async () => {
    const employer = await h.createUserWithRole('employer');
    const res = await request(app).post('/api/businesses').set(auth(employer.token))
      .send(await businessBody({ barangayId: null, latitude: 40.7, longitude: null, website: 'ftp://x', businessType: 'mafia' }));
    expect(res.status).toBe(400);
    const paths = res.body.error.details.map((d) => d.path);
    expect(paths).toEqual(expect.arrayContaining(['latitude', 'website', 'businessType']));
    // Outside Cabadbaran the barangay is optional.
    const ok = await request(app).post('/api/businesses').set(auth(employer.token))
      .send(await businessBody({ barangayId: null, municipality: 'Butuan City', latitude: null, longitude: null }));
    expect(ok.status).toBe(201);
  });

  test('residents cannot register businesses; other employers cannot see or edit it', async () => {
    const { business } = await employerWithBusiness();
    const { body } = await h.registerResident();
    const resident = await h.login(body.email);
    expect((await request(app).post('/api/businesses').set(auth(resident.body.accessToken)).send(await businessBody())).status).toBe(403);

    const other = await h.createUserWithRole('employer');
    expect((await request(app).get(`/api/businesses/${business.id}`).set(auth(other.token))).status).toBe(404);
    expect((await request(app).put(`/api/businesses/${business.id}`).set(auth(other.token)).send(await businessBody())).status).toBe(404);
  });
});

describe('verification documents', () => {
  test('accepts real PDF/PNG content, rejects disguised files, stores outside web root with random names', async () => {
    const { employer, business } = await employerWithBusiness();
    let res = await upload(employer.token, business.id, PDF, 'permit.pdf');
    expect(res.status).toBe(201);
    res = await upload(employer.token, business.id, PNG, 'photo.png', 'mayors_permit');
    expect(res.status).toBe(201);
    expect(res.body.documents.map((d) => d.mime_type)).toEqual(['application/pdf', 'image/png']);

    const bad = await upload(employer.token, business.id, FAKE_PDF_EXE, 'virus.pdf');
    expect(bad.status).toBe(400);
    expect(bad.body.error.message).toMatch(/Only PDF, JPG and PNG/);

    const { rows } = await h.query('SELECT stored_name FROM files');
    for (const r of rows) {
      expect(r.stored_name).toMatch(/^[0-9a-f-]{36}\.(pdf|png)$/);
      expect(fs.existsSync(path.join(config.uploads.dir, r.stored_name))).toBe(true);
    }
  });

  test('rejects oversized files and unknown document types', async () => {
    const { employer, business } = await employerWithBusiness();
    const big = Buffer.concat([PDF, Buffer.alloc(config.uploads.maxBytes)]);
    expect((await upload(employer.token, business.id, big, 'big.pdf')).status).toBe(400);
    expect((await upload(employer.token, business.id, PDF, 'a.pdf', 'birth_certificate')).status).toBe(400);
  });

  test('download is limited to members and verifiers; others get 404', async () => {
    const { employer, business } = await employerWithBusiness();
    const res = await upload(employer.token, business.id, PDF, 'permit.pdf');
    const fileId = res.body.documents[0].file_id;
    const peso = await h.createUserWithRole('peso_officer');
    const stranger = await h.createUserWithRole('employer');

    const own = await request(app).get(`/api/files/${fileId}/download`).set(auth(employer.token));
    expect(own.status).toBe(200);
    expect(own.headers['content-disposition']).toMatch(/^attachment; filename="?permit.pdf"?$/);
    expect(own.headers['x-content-type-options']).toBe('nosniff');
    expect((await request(app).get(`/api/files/${fileId}/download`).set(auth(peso.token))).status).toBe(200);
    expect((await request(app).get(`/api/files/${fileId}/download`).set(auth(stranger.token))).status).toBe(404);
  });

  test('pending documents can be removed; reviewed ones cannot', async () => {
    const { employer, business } = await employerWithBusiness();
    let res = await upload(employer.token, business.id, PDF, 'a.pdf');
    const docId = res.body.documents[0].id;
    res = await request(app).delete(`/api/businesses/${business.id}/documents/${docId}`).set(auth(employer.token));
    expect(res.status).toBe(200);
    expect(res.body.documents).toHaveLength(0);
    expect((await h.query('SELECT count(*) AS n FROM files')).rows[0].n).toBe(0);

    res = await upload(employer.token, business.id, PDF, 'b.pdf');
    const peso = await h.createUserWithRole('peso_officer');
    await request(app).post(`/api/businesses/${business.id}/decision`).set(auth(peso.token)).send({ decision: 'verified' });
    const del = await request(app).delete(`/api/businesses/${business.id}/documents/${res.body.documents[0].id}`).set(auth(employer.token));
    expect(del.status).toBe(403);
  });
});

describe('PESO verification workflow', () => {
  test('queue lists pending first; only verifiers may access it', async () => {
    await employerWithBusiness({ name: 'Alpha Store' });
    const { employer } = await employerWithBusiness({ name: 'Beta Farm' });
    const peso = await h.createUserWithRole('peso_officer');
    const res = await request(app).get('/api/businesses?status=pending').set(auth(peso.token));
    expect(res.status).toBe(200);
    expect(res.body.total).toBe(2);
    expect((await request(app).get('/api/businesses?q=beta').set(auth(peso.token))).body.data[0].name).toBe('Beta Farm');
    expect((await request(app).get('/api/businesses').set(auth(employer.token))).status).toBe(403);
  });

  test('cannot verify without documents; verify with location sets flags, reviews docs, notifies employer, audits', async () => {
    const { employer, business } = await employerWithBusiness();
    const peso = await h.createUserWithRole('peso_officer');
    const decide = (body) => request(app).post(`/api/businesses/${business.id}/decision`).set(auth(peso.token)).send(body);

    expect((await decide({ decision: 'verified' })).status).toBe(422);
    await upload(employer.token, business.id, PDF, 'permit.pdf');
    const res = await decide({ decision: 'verified', locationVerified: true });
    expect(res.status).toBe(200);
    expect(res.body.verification_status).toBe('verified');
    expect(res.body.location_verified).toBe(true);
    expect(res.body.documents[0].review_status).toBe('verified');

    const n = await h.query(`SELECT title FROM notifications WHERE user_id = $1 AND type = 'business_verification'`, [employer.user.id]);
    expect(n.rows[0].title).toBe('Business verified');
    const a = await h.query(`SELECT 1 FROM audit_logs WHERE action = 'business.verified' AND entity_id = $1`, [business.id]);
    expect(a.rowCount).toBe(1);
  });

  test('rejection requires a reason; editing a rejected business resubmits it', async () => {
    const { employer, business } = await employerWithBusiness();
    const peso = await h.createUserWithRole('peso_officer');
    const decide = (body) => request(app).post(`/api/businesses/${business.id}/decision`).set(auth(peso.token)).send(body);
    expect((await decide({ decision: 'rejected' })).status).toBe(400);
    expect((await decide({ decision: 'rejected', notes: 'Permit is expired' })).body.verification_status).toBe('rejected');

    const res = await request(app).put(`/api/businesses/${business.id}`).set(auth(employer.token)).send(await businessBody({ description: 'Updated' }));
    expect(res.body.verification_status).toBe('pending');
  });

  test('verified business: minor edit keeps status; identity edit or moving the pin requires re-verification', async () => {
    const { employer, business } = await employerWithBusiness();
    const peso = await h.createUserWithRole('peso_officer');
    await upload(employer.token, business.id, PDF, 'permit.pdf');
    await request(app).post(`/api/businesses/${business.id}/decision`).set(auth(peso.token)).send({ decision: 'verified', locationVerified: true });
    const put = async (o) => request(app).put(`/api/businesses/${business.id}`).set(auth(employer.token)).send(await businessBody(o));

    let res = await put({ description: 'We bake bread', contactPhone: '09181234567' });
    expect(res.body.verification_status).toBe('verified');
    expect(res.body.location_verified).toBe(true);

    res = await put({ description: 'We bake bread', contactPhone: '09181234567', latitude: 9.13 });
    expect(res.body.verification_status).toBe('verified');
    expect(res.body.location_verified).toBe(false); // moved pin is unverified again

    res = await put({ name: 'Totally Different Corp' });
    expect(res.body.verification_status).toBe('pending');
  });

  test('suspended business cannot be edited or upload documents', async () => {
    const { employer, business } = await employerWithBusiness();
    const peso = await h.createUserWithRole('peso_officer');
    await request(app).post(`/api/businesses/${business.id}/decision`).set(auth(peso.token)).send({ decision: 'suspended', notes: 'Under investigation' });
    expect((await request(app).put(`/api/businesses/${business.id}`).set(auth(employer.token)).send(await businessBody())).status).toBe(403);
    expect((await upload(employer.token, business.id, PDF, 'a.pdf')).status).toBe(403);
  });

  test('location cannot be marked verified when none was given', async () => {
    const { business, employer } = await employerWithBusiness({ latitude: null, longitude: null });
    const peso = await h.createUserWithRole('peso_officer');
    await upload(employer.token, business.id, PDF, 'permit.pdf');
    const res = await request(app).post(`/api/businesses/${business.id}/decision`).set(auth(peso.token)).send({ decision: 'verified', locationVerified: true });
    expect(res.status).toBe(422);
  });

  test('employers cannot make decisions', async () => {
    const { employer, business } = await employerWithBusiness();
    const res = await request(app).post(`/api/businesses/${business.id}/decision`).set(auth(employer.token)).send({ decision: 'verified' });
    expect(res.status).toBe(403);
  });
});
