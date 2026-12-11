'use strict';
const fs = require('node:fs');
const path = require('node:path');
const h = require('./helpers');
const config = require('../src/config');
const { app, request } = h;

beforeEach(h.resetData);
afterAll(async () => {
  await h.pool.end();
  fs.rmSync(config.uploads.dir, { recursive: true, force: true });
});

const auth = (token) => ({ Authorization: `Bearer ${token}` });
const PDF = Buffer.from('%PDF-1.4\n% test barangay certificate\n');
const onDisk = async (fileId) => {
  const { rows } = await h.query('SELECT stored_name FROM files WHERE id = $1', [fileId]);
  return rows[0] ? fs.existsSync(path.join(config.uploads.dir, rows[0].stored_name)) : false;
};

/** Barangay staff assigned to b1, PESO, a staff-managed resident in b1 and a published livelihood programme. */
async function setup() {
  const { rows } = await h.query('SELECT id FROM barangays ORDER BY id LIMIT 2');
  const [b1, b2] = rows.map((r) => r.id);
  const staff = await h.createUserWithRole('barangay_staff');
  await h.query('INSERT INTO barangay_staff_assignments (user_id, barangay_id) VALUES ($1, $2)', [staff.user.id, b1]);
  const peso = await h.createUserWithRole('peso_officer');
  const reg = await request(app).post('/api/residents').set(auth(staff.token)).send({
    firstName: 'Juan', lastName: 'Dela Cruz', barangayId: b1, employmentStatus: 'fisherfolk', consentMethod: 'paper_form', consentConfirmed: true,
  });
  expect(reg.status).toBe(201);
  const prov = await request(app).post('/api/livelihood/providers').set(auth(peso.token)).send({ name: 'Test Livelihood Office', providerType: 'lgu_office' });
  await request(app).post(`/api/livelihood/providers/${prov.body.id}/status`).set(auth(peso.token)).send({ status: 'verified' });
  const categoryId = (await h.query(`SELECT id FROM program_categories WHERE domain = 'livelihood' ORDER BY id LIMIT 1`)).rows[0].id;
  const prog = await request(app).post('/api/livelihood/programs').set(auth(peso.token)).send({
    providerId: prov.body.id, title: 'Test Starter Kit', description: 'Test', categoryId, assistanceType: 'starter_kit',
    eligibility: 'Test', requiredDocuments: ['Barangay certificate', 'Valid ID'], targetBeneficiaries: [], publish: true,
  });
  expect(prog.status).toBe(201);
  return { b1, b2, staff, peso, rid: reg.body.id, programId: prog.body.id, base: `/api/residents/${reg.body.id}/livelihood-applications` };
}

const addDoc = (s, token, appId, label = 'Barangay certificate') =>
  request(app).post(`${s.base}/${appId}/documents`).set(auth(token)).field('label', label).attach('file', PDF, 'brgy.pdf');

describe('livelihood applications for staff-managed residents', () => {
  test('staff apply for the resident, upload documents and open them; PESO sees the applicant as staff-managed', async () => {
    const s = await setup();
    const ap = await request(app).post(s.base).set(auth(s.staff.token)).send({ programId: s.programId, businessIdea: 'Sell dried fish' });
    expect(ap.status).toBe(201);
    expect(ap.body).toMatchObject({ resident_id: s.rid, status: 'submitted', business_idea: 'Sell dried fish', title: 'Test Starter Kit' });
    expect(ap.body.assessment_notes).toBeUndefined();
    expect(ap.body.history[0].note).toBe('Submitted by staff for the resident');
    const appId = ap.body.id;
    expect((await request(app).post(s.base).set(auth(s.staff.token)).send({ programId: s.programId })).status).toBe(409);

    const n = await h.query(`SELECT body FROM notifications WHERE user_id = $1 AND type = 'new_livelihood_application'`, [s.peso.user.id]);
    expect(n.rows[0].body).toMatch(/on behalf of a resident without online access/);
    const audit = await h.query(`SELECT actor_user_id FROM audit_logs WHERE action = 'livelihood.apply_assisted' AND entity_id = $1`, [appId]);
    expect(audit.rows[0].actor_user_id).toBe(s.staff.user.id);

    const up = await addDoc(s, s.staff.token, appId);
    expect(up.status).toBe(201);
    const doc = up.body.documents[0];
    expect(doc).toMatchObject({ document_label: 'Barangay certificate', original_name: 'brgy.pdf' });
    const { rows: [f] } = await h.query('SELECT owner_user_id, purpose FROM files WHERE id = $1', [doc.file_id]);
    expect(f).toEqual({ owner_user_id: s.rid, purpose: 'requirement' });
    expect((await request(app).get(`/api/files/${doc.file_id}/download`).set(auth(s.staff.token))).status).toBe(200);
    expect((await request(app).get(`/api/files/${doc.file_id}/download`).set(auth(s.peso.token))).status).toBe(200);
    const dl = await h.query(`SELECT count(*)::int n FROM audit_logs WHERE action = 'file.download' AND entity_id = $1`, [doc.file_id]);
    expect(dl.rows[0].n).toBe(2);

    const list = await request(app).get(s.base).set(auth(s.staff.token));
    expect(list.body.data.map((a) => a.id)).toEqual([appId]);
    const officer = await request(app).get(`/api/livelihood/programs/${s.programId}/applications`).set(auth(s.peso.token));
    expect(officer.body.data[0]).toMatchObject({ staff_managed: true, email: null, document_count: 1 });

    const rm = await request(app).delete(`${s.base}/${appId}/documents/${doc.id}`).set(auth(s.staff.token));
    expect(rm.status).toBe(200);
    expect(rm.body.documents).toHaveLength(0);
    expect(await onDisk(doc.file_id)).toBe(false);
  });

  test('out of scope, other roles and self-managed residents are refused', async () => {
    const s = await setup();
    const other = await h.createUserWithRole('barangay_staff');
    await h.query('INSERT INTO barangay_staff_assignments (user_id, barangay_id) VALUES ($1, $2)', [other.user.id, s.b2]);
    expect((await request(app).post(s.base).set(auth(other.token)).send({ programId: s.programId })).status).toBe(404);
    const employer = await h.createUserWithRole('employer');
    expect((await request(app).get(s.base).set(auth(employer.token))).status).toBe(403);

    // PESO (city-wide) may act for the resident too; the out-of-scope staff member cannot open the document.
    const ap = await request(app).post(s.base).set(auth(s.peso.token)).send({ programId: s.programId });
    expect(ap.status).toBe(201);
    const up = await addDoc(s, s.peso.token, ap.body.id);
    expect((await request(app).get(`/api/files/${up.body.documents[0].file_id}/download`).set(auth(other.token))).status).toBe(404);
    expect((await request(app).get(`${s.base}/${ap.body.id}`).set(auth(other.token))).status).toBe(404);

    // A resident who manages their own profile: staff cannot apply for them.
    const { body } = await h.registerResident({ barangayId: s.b1 });
    const self = (await h.login(body.email)).body.user.id;
    const res = await request(app).post(`/api/residents/${self}/livelihood-applications`).set(auth(s.staff.token)).send({ programId: s.programId });
    expect(res.status).toBe(403);
    expect((await request(app).post(s.base).set(auth(s.staff.token)).send({})).status).toBe(400);
  });

  test('staff withdraw; documents are locked once decided; online access hands everything to the resident', async () => {
    const s = await setup();
    const ap = await request(app).post(s.base).set(auth(s.staff.token)).send({ programId: s.programId });
    const appId = ap.body.id;
    await request(app).patch(`/api/livelihood/applications/${appId}/status`).set(auth(s.peso.token)).send({ status: 'under_review' });
    await request(app).patch(`/api/livelihood/applications/${appId}/status`).set(auth(s.peso.token))
      .send({ status: 'rejected', note: 'Test reason', assessmentNotes: 'Officer-only note' });
    const view = await request(app).get(`${s.base}/${appId}`).set(auth(s.staff.token));
    expect(view.body.status).toBe('rejected');
    expect(view.body.assessment_notes).toBeUndefined();
    expect((await addDoc(s, s.staff.token, appId)).status).toBe(409);

    // A second programme, withdrawn by staff.
    const prog2 = await request(app).post('/api/livelihood/programs').set(auth(s.peso.token)).send({
      providerId: (await h.query('SELECT provider_id FROM livelihood_programs WHERE id = $1', [s.programId])).rows[0].provider_id,
      title: 'Test Second Kit', description: 'Test', assistanceType: 'starter_kit', eligibility: 'Test', targetBeneficiaries: [], requiredDocuments: [],
      categoryId: (await h.query(`SELECT id FROM program_categories WHERE domain = 'livelihood' ORDER BY id LIMIT 1`)).rows[0].id, publish: true,
    });
    const ap2 = await request(app).post(s.base).set(auth(s.staff.token)).send({ programId: prog2.body.id });
    const wd = await request(app).post(`${s.base}/${ap2.body.id}/withdraw`).set(auth(s.staff.token));
    expect(wd.status).toBe(200);
    expect(wd.body.status).toBe('withdrawn');
    expect(wd.body.history.at(-1).note).toBe('Withdrawn by staff for the resident');

    // After online access, the resident owns it and staff can no longer act.
    const oa = await request(app).post(`/api/residents/${s.rid}/online-access`).set(auth(s.staff.token)).send({ email: `juan${Date.now()}@example.test` });
    expect(oa.status).toBe(200);
    // Staff keep the record until the resident has chosen their own password.
    expect((await request(app).get(s.base).set(auth(s.staff.token))).status).toBe(200);
    const token = new URL(oa.body.setupLink.replace('/#/', '/')).searchParams.get('token');
    expect((await request(app).post('/api/auth/reset-password').send({ token, password: 'Password123' })).status).toBe(200);
    expect((await request(app).get(s.base).set(auth(s.staff.token))).status).toBe(403);
  });
});
