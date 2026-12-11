'use strict';
const fs = require('node:fs');
const path = require('node:path');
const h = require('./helpers');
const config = require('../src/config');
const { app, request } = h;

beforeEach(h.resetData);
afterAll(() => h.pool.end());

const auth = (token) => ({ Authorization: `Bearer ${token}` });
const PDF = Buffer.from('%PDF-1.4\n% test certificate\n');
const PNG = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0]);
const onDisk = async (fileId) => {
  const { rows } = await h.query('SELECT stored_name FROM files WHERE id = $1', [fileId]);
  return rows[0] ? fs.existsSync(path.join(config.uploads.dir, rows[0].stored_name)) : false;
};
const storedName = async (fileId) => (await h.query('SELECT stored_name FROM files WHERE id = $1', [fileId])).rows[0]?.stored_name;

async function resident(barangayId) {
  const { body } = await h.registerResident(barangayId ? { barangayId } : {});
  const res = await h.login(body.email);
  return { token: res.body.accessToken, id: res.body.user.id };
}

async function withCertificate(r) {
  const res = await request(app).post('/api/residents/me/profile/certifications').set(auth(r.token))
    .send({ name: 'Bread and Pastry NC II', issuingBody: 'TESDA' });
  expect(res.status).toBe(201);
  return res.body.certifications[0].id;
}

const uploadCert = (r, certId, buf = PDF, name = 'nc2.pdf') =>
  request(app).post(`/api/residents/me/profile/certifications/${certId}/file`).set(auth(r.token)).attach('file', buf, name);

describe('certificate files', () => {
  test('resident attaches, replaces and removes a certificate file; old files leave the disk', async () => {
    const r = await resident();
    const certId = await withCertificate(r);

    const up = await uploadCert(r, certId);
    expect(up.status).toBe(201);
    const first = up.body.certifications[0];
    expect(first).toMatchObject({ file_name: 'nc2.pdf', file_type: 'application/pdf', verification_status: 'pending' });
    expect(await onDisk(first.file_id)).toBe(true);
    const firstStored = await storedName(first.file_id);

    const again = await uploadCert(r, certId, PNG, 'photo.png');
    const second = again.body.certifications[0];
    expect(second.file_type).toBe('image/png');
    expect(fs.existsSync(path.join(config.uploads.dir, firstStored))).toBe(false);
    expect((await h.query('SELECT 1 FROM files WHERE id = $1', [first.file_id])).rowCount).toBe(0);

    const secondStored = await storedName(second.file_id);
    const rm = await request(app).delete(`/api/residents/me/profile/certifications/${certId}/file`).set(auth(r.token));
    expect(rm.status).toBe(200);
    expect(rm.body.certifications[0].file_id).toBeNull();
    expect(fs.existsSync(path.join(config.uploads.dir, secondStored))).toBe(false);
  });

  test('deleting a certification deletes its file; wrong types and other residents are refused', async () => {
    const r = await resident();
    const certId = await withCertificate(r);
    expect((await uploadCert(r, certId, Buffer.from('MZ not really a pdf'), 'x.pdf')).status).toBe(400);
    const up = await uploadCert(r, certId);
    const stored = await storedName(up.body.certifications[0].file_id);

    const other = await resident();
    expect((await uploadCert(other, certId)).status).toBe(404);

    expect((await request(app).delete(`/api/residents/me/profile/certifications/${certId}`).set(auth(r.token))).status).toBe(200);
    expect(fs.existsSync(path.join(config.uploads.dir, stored))).toBe(false);
    expect((await h.query(`SELECT 1 FROM files WHERE purpose = 'certificate'`)).rowCount).toBe(0);
  });

  test('download: owner and staff in scope (audited); out-of-scope staff, employers and other residents get 404', async () => {
    const { rows } = await h.query('SELECT id FROM barangays ORDER BY id LIMIT 2');
    const [b1, b2] = rows.map((x) => x.id);
    const r = await resident(b1);
    const certId = await withCertificate(r);
    const fileId = (await uploadCert(r, certId)).body.certifications[0].file_id;
    const dl = (token) => request(app).get(`/api/files/${fileId}/download`).set(auth(token));

    expect((await dl(r.token)).status).toBe(200);
    const peso = await h.createUserWithRole('peso_officer');
    const res = await dl(peso.token);
    expect(res.status).toBe(200);
    expect(res.headers['content-disposition']).toContain('attachment');

    const near = await h.createUserWithRole('barangay_staff');
    await h.query('INSERT INTO barangay_staff_assignments (user_id, barangay_id) VALUES ($1, $2)', [near.user.id, b1]);
    expect((await dl(near.token)).status).toBe(200);
    const far = await h.createUserWithRole('barangay_staff');
    await h.query('INSERT INTO barangay_staff_assignments (user_id, barangay_id) VALUES ($1, $2)', [far.user.id, b2]);
    expect((await dl(far.token)).status).toBe(404);
    expect((await dl((await h.createUserWithRole('employer')).token)).status).toBe(404);
    expect((await dl((await resident()).token)).status).toBe(404);

    const audits = await h.query(`SELECT actor_user_id FROM audit_logs WHERE action = 'file.download' AND entity_id = $1`, [fileId]);
    expect(audits.rows.map((a) => a.actor_user_id).sort()).toEqual([peso.user.id, near.user.id].sort());
  });

  test('PESO verifies or rejects (with a reason); the resident is notified; editing resets to pending', async () => {
    const r = await resident();
    const certId = await withCertificate(r);
    const peso = await h.createUserWithRole('peso_officer');
    const decide = (token, body) => request(app).post(`/api/residents/${r.id}/certifications/${certId}/decision`).set(auth(token)).send(body);

    expect((await decide(peso.token, { decision: 'rejected' })).status).toBe(400); // reason required
    const brgy = await h.createUserWithRole('barangay_staff');
    expect((await decide(brgy.token, { decision: 'verified' })).status).toBe(403);

    const ok = await decide(peso.token, { decision: 'verified' });
    expect(ok.status).toBe(200);
    expect(ok.body.certifications[0].verification_status).toBe('verified');
    const n = await h.query(`SELECT title FROM notifications WHERE user_id = $1 AND type = 'certificate_review'`, [r.id]);
    expect(n.rows[0].title).toBe('Certificate verified');
    expect((await h.query(`SELECT 1 FROM audit_logs WHERE action = 'certificate.verified' AND entity_id = $1`, [r.id])).rowCount).toBe(1);

    // A new file means it must be checked again.
    expect((await uploadCert(r, certId)).body.certifications[0].verification_status).toBe('pending');

    const no = await decide(peso.token, { decision: 'rejected', note: 'Name on the certificate does not match' });
    expect(no.body.certifications[0].verification_status).toBe('rejected');
    const body = (await h.query(`SELECT body FROM notifications WHERE user_id = $1 AND title = 'Certificate not verified'`, [r.id])).rows[0].body;
    expect(body).toContain('Name on the certificate does not match');
  });

  test('staff attach a certificate file to a staff-managed resident', async () => {
    const b1 = await h.anyBarangayId();
    const staff = await h.createUserWithRole('barangay_staff');
    await h.query('INSERT INTO barangay_staff_assignments (user_id, barangay_id) VALUES ($1, $2)', [staff.user.id, b1]);
    const reg = await request(app).post('/api/residents').set(auth(staff.token)).send({ firstName: 'Ana', lastName: 'Reyes', barangayId: b1,
      employmentStatus: 'unemployed', consentMethod: 'in_person', consentConfirmed: true });
    const base = `/api/residents/${reg.body.id}/profile/certifications`;
    const cert = await request(app).post(base).set(auth(staff.token)).send({ name: 'Driving licence' });
    const certId = cert.body.certifications[0].id;
    const up = await request(app).post(`${base}/${certId}/file`).set(auth(staff.token)).attach('file', PDF, 'licence.pdf');
    expect(up.status).toBe(201);
    const { rows: [f] } = await h.query('SELECT owner_user_id FROM files WHERE id = $1', [up.body.certifications[0].file_id]);
    expect(f.owner_user_id).toBe(reg.body.id); // the resident's file, so erasure removes it
    const audit = await h.query(`SELECT 1 FROM audit_logs WHERE action = 'resident.assisted_update' AND details->>'section' = 'certificate_file'`);
    expect(audit.rowCount).toBe(1);
  });
});

// ---------------------------------------------------------------- livelihood documents

async function livelihoodApplication() {
  const peso = await h.createUserWithRole('peso_officer');
  const prov = await request(app).post('/api/livelihood/providers').set(auth(peso.token))
    .send({ name: 'Test Livelihood Office', providerType: 'lgu_office' });
  await request(app).post(`/api/livelihood/providers/${prov.body.id}/status`).set(auth(peso.token)).send({ status: 'verified' });
  const categoryId = (await h.query(`SELECT id FROM program_categories WHERE domain = 'livelihood' ORDER BY id LIMIT 1`)).rows[0].id;
  const prog = await request(app).post('/api/livelihood/programs').set(auth(peso.token)).send({
    providerId: prov.body.id, title: 'Test Starter Kit', description: 'Test', categoryId, assistanceType: 'starter_kit',
    eligibility: 'Test', requiredDocuments: ['Barangay certificate', 'Valid ID'], targetBeneficiaries: [], publish: true,
  });
  expect(prog.status).toBe(201);
  const r = await resident();
  const appRes = await request(app).post(`/api/livelihood/programs/${prog.body.id}/apply`).set(auth(r.token)).send({});
  expect(appRes.status).toBe(201);
  return { peso, r, programId: prog.body.id, appId: appRes.body.id };
}

const addDoc = (token, appId, label = 'Barangay certificate', buf = PDF) =>
  request(app).post(`/api/livelihood/applications/${appId}/documents`).set(auth(token)).field('label', label).attach('file', buf, 'doc.pdf');

describe('livelihood application documents', () => {
  test('resident attaches documents; the officer sees and downloads them; others cannot', async () => {
    const { peso, r, programId, appId } = await livelihoodApplication();
    const res = await addDoc(r.token, appId);
    expect(res.status).toBe(201);
    expect(res.body.documents).toHaveLength(1);
    expect(res.body.documents[0]).toMatchObject({ document_label: 'Barangay certificate', original_name: 'doc.pdf' });
    expect(res.body.required_documents).toEqual(['Barangay certificate', 'Valid ID']);
    expect((await addDoc(r.token, appId, '')).status).toBe(400);

    const officerView = await request(app).get(`/api/livelihood/applications/${appId}`).set(auth(peso.token));
    expect(officerView.body.documents).toHaveLength(1);
    const list = await request(app).get(`/api/livelihood/programs/${programId}/applications`).set(auth(peso.token));
    expect(list.body.data[0].document_count).toBe(1);

    const fileId = res.body.documents[0].file_id;
    expect((await request(app).get(`/api/files/${fileId}/download`).set(auth(peso.token))).status).toBe(200);
    const other = await resident();
    expect((await request(app).get(`/api/files/${fileId}/download`).set(auth(other.token))).status).toBe(404);
    expect((await addDoc(other.token, appId)).status).toBe(404);
    const brgy = await h.createUserWithRole('barangay_staff');
    expect((await request(app).get(`/api/files/${fileId}/download`).set(auth(brgy.token))).status).toBe(404);
  });

  test('documents lock once the application is decided; removal deletes the file; at most 10', async () => {
    const { peso, r, appId } = await livelihoodApplication();
    const doc = (await addDoc(r.token, appId)).body.documents[0];
    const stored = await storedName(doc.file_id);
    const rm = await request(app).delete(`/api/livelihood/applications/${appId}/documents/${doc.id}`).set(auth(r.token));
    expect(rm.status).toBe(200);
    expect(rm.body.documents).toHaveLength(0);
    expect(fs.existsSync(path.join(config.uploads.dir, stored))).toBe(false);

    for (let i = 0; i < 10; i += 1) expect((await addDoc(r.token, appId, `Doc ${i}`)).status).toBe(201);
    expect((await addDoc(r.token, appId, 'Eleventh')).status).toBe(422);

    const patch = (status) => request(app).patch(`/api/livelihood/applications/${appId}/status`).set(auth(peso.token)).send({ status });
    expect((await patch('under_review')).status).toBe(200);
    expect((await patch('approved')).status).toBe(200);
    const late = await addDoc(r.token, appId, 'Late');
    expect(late.status).toBe(409);
    expect(late.body.error.message).toMatch(/no longer be changed/);
  });

  test('erasing the resident removes their livelihood documents from disk', async () => {
    const { r, appId } = await livelihoodApplication();
    const doc = (await addDoc(r.token, appId)).body.documents[0];
    const stored = await storedName(doc.file_id);
    const del = await request(app).post('/api/auth/delete-account').set(auth(r.token)).send({ password: 'Password123', confirm: 'DELETE' });
    expect(del.status).toBe(200);
    expect(fs.existsSync(path.join(config.uploads.dir, stored))).toBe(false);
    expect((await h.query('SELECT 1 FROM livelihood_application_documents WHERE application_id = $1', [appId])).rowCount).toBe(0);
  });
});
