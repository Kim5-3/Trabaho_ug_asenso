'use strict';
const fs = require('node:fs');
const h = require('./helpers');
const config = require('../src/config');
const { expirePrograms } = require('../src/services/trainingProgram.service');
const { app, request } = h;

const auth = (token) => ({ Authorization: `Bearer ${token}` });
const PDF = Buffer.from('%PDF-1.4\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF\n');

beforeEach(h.resetData);
afterAll(async () => {
  await h.pool.end();
  fs.rmSync(config.uploads.dir, { recursive: true, force: true });
});

const phDate = (days = 0) => {
  const d = new Date(Date.now() + 8 * 3600e3 + days * 86400e3);
  return d.toISOString().slice(0, 10);
};
const firstId = async (sql) => (await h.query(sql)).rows[0].id;
const skillIds = async (n) => (await h.query('SELECT id FROM skills ORDER BY id LIMIT $1', [n])).rows.map((r) => r.id);

async function providerBody(overrides = {}) {
  return {
    name: 'Test Skills Center', providerType: 'tvi_private', accreditationClaim: 'Claims TESDA registration',
    address: 'Test Street', barangayId: await h.anyBarangayId(), contactPhone: '09171234567', latitude: 9.12, longitude: 125.53,
    ...overrides,
  };
}

async function programBody(providerId, overrides = {}) {
  return {
    providerId, title: 'Test Course', description: 'A test course.',
    categoryId: await firstId(`SELECT id FROM program_categories WHERE domain = 'training' ORDER BY id LIMIT 1`),
    slots: 2, fee: 0, applicationDeadline: phDate(10), startDate: phDate(12), endDate: phDate(20),
    skills: await skillIds(2),
    ...overrides,
  };
}

async function registerProvider() {
  const owner = await h.createUserWithRole('training_provider');
  const res = await request(app).post('/api/training-providers').set(auth(owner.token)).send(await providerBody());
  return { owner, provider: res.body, res };
}

/** A provider verified by PESO (with a document), and the PESO officer. */
async function verifiedProvider() {
  const peso = await h.createUserWithRole('peso_officer');
  const { owner, provider } = await registerProvider();
  await request(app).post(`/api/training-providers/${provider.id}/documents`).set(auth(owner.token))
    .field('documentType', 'tesda_registration').attach('file', PDF, 'tesda.pdf');
  const v = await request(app).post(`/api/training-providers/${provider.id}/decision`).set(auth(peso.token)).send({ decision: 'verified' });
  expect(v.status).toBe(200);
  return { owner, provider, peso };
}

async function publishedProgram(overrides) {
  const ctx = await verifiedProvider();
  const created = await request(app).post('/api/training-programs').set(auth(ctx.owner.token))
    .send(await programBody(ctx.provider.id, { submit: true, ...overrides }));
  expect(created.status).toBe(201);
  const r = await request(app).post(`/api/training-programs/${created.body.id}/review`).set(auth(ctx.peso.token)).send({ decision: 'approved' });
  expect(r.status).toBe(200);
  return { ...ctx, program: r.body };
}

async function resident() {
  const { body } = await h.registerResident();
  const res = await h.login(body.email);
  return { token: res.body.accessToken, user: res.body.user };
}

describe('training providers', () => {
  test('register → pending; accreditation hidden until verified; verification needs a document', async () => {
    const peso = await h.createUserWithRole('peso_officer');
    const { owner, provider, res } = await registerProvider();
    expect(res.status).toBe(201);
    expect(provider.verification_status).toBe('pending');
    expect(provider.location_verified).toBe(false);
    const alert = await h.query(`SELECT 1 FROM notifications WHERE user_id = $1 AND type = 'admin_alert'`, [peso.user.id]);
    expect(alert.rowCount).toBe(1);

    const noDoc = await request(app).post(`/api/training-providers/${provider.id}/decision`).set(auth(peso.token)).send({ decision: 'verified' });
    expect(noDoc.status).toBe(422);

    // An unverified provider cannot publish.
    const early = await request(app).post('/api/training-programs').set(auth(owner.token)).send(await programBody(provider.id));
    expect(early.status).toBe(403);

    const list = await request(app).get('/api/training-providers?status=pending').set(auth(peso.token));
    expect(list.body.data.map((p) => p.id)).toContain(provider.id);
  });

  test('other accounts cannot see or edit a provider; residents cannot register one', async () => {
    const { provider } = await registerProvider();
    const other = await h.createUserWithRole('training_provider');
    expect((await request(app).get(`/api/training-providers/${provider.id}`).set(auth(other.token))).status).toBe(404);
    expect((await request(app).put(`/api/training-providers/${provider.id}`).set(auth(other.token)).send(await providerBody())).status).toBe(404);
    const r = await resident();
    expect((await request(app).post('/api/training-providers').set(auth(r.token)).send(await providerBody())).status).toBe(403);
  });

  test('changing identity details of a verified provider sends it back to pending', async () => {
    const { owner, provider } = await verifiedProvider();
    const same = await request(app).put(`/api/training-providers/${provider.id}`).set(auth(owner.token))
      .send(await providerBody({ description: 'Only the description changed' }));
    expect(same.body.verification_status).toBe('verified');
    const renamed = await request(app).put(`/api/training-providers/${provider.id}`).set(auth(owner.token))
      .send(await providerBody({ name: 'Renamed Center' }));
    expect(renamed.body.verification_status).toBe('pending');
  });
});

describe('training programmes', () => {
  test('draft → submit → approve → public with verified accreditation; search by skill', async () => {
    const { program, provider } = await publishedProgram();
    expect(program.status).toBe('approved');
    const [skill] = await skillIds(1);

    const pub = await h.asViewer(`/api/training-programs?skillId=${skill}`);
    expect(pub.status).toBe(200);
    expect(pub.body.data.map((p) => p.id)).toEqual([program.id]);
    expect(pub.body.data[0].provider_accreditation).toBe('Claims TESDA registration');
    expect(pub.body.data[0]).not.toHaveProperty('review_notes');
    // Location inherited from the unverified provider pin stays hidden publicly.
    expect(pub.body.data[0].latitude).toBeNull();

    const detail = await h.asViewer(`/api/training-programs/${program.id}`);
    expect(detail.body.provider_id).toBe(provider.id);
    expect(detail.body.skills).toHaveLength(2);
  });

  test('validation: deadline, dates, skills required, category must be a training category', async () => {
    const { owner, provider } = await verifiedProvider();
    const bad = await request(app).post('/api/training-programs').set(auth(owner.token))
      .send(await programBody(provider.id, { applicationDeadline: phDate(-1), skills: [], endDate: phDate(11) }));
    expect(bad.status).toBe(400);
    const paths = bad.body.error.details.map((d) => d.path);
    expect(paths).toEqual(expect.arrayContaining(['applicationDeadline', 'skills']));

    const livelihoodCat = (await h.query(`SELECT id FROM program_categories WHERE domain <> 'training' ORDER BY id LIMIT 1`)).rows[0];
    if (livelihoodCat) {
      const wrongCat = await request(app).post('/api/training-programs').set(auth(owner.token))
        .send(await programBody(provider.id, { categoryId: livelihoodCat.id }));
      expect(wrongCat.status).toBe(422);
    }
  });

  test('editing an approved programme sends it back for review; drafts can be deleted; expiry', async () => {
    const { owner, program } = await publishedProgram();
    const body = await programBody(program.provider_id);
    delete body.providerId;
    const edited = await request(app).put(`/api/training-programs/${program.id}`).set(auth(owner.token)).send({ ...body, title: 'Changed' });
    expect(edited.body.status).toBe('pending_approval');
    expect((await h.asViewer(`/api/training-programs/${program.id}`)).status).toBe(404);
    expect((await request(app).delete(`/api/training-programs/${program.id}`).set(auth(owner.token))).status).toBe(422);

    await h.query(`UPDATE training_programs SET status = 'approved', application_deadline = $2 WHERE id = $1`, [program.id, phDate(-1)]);
    expect(await expirePrograms()).toBe(1);
  });

  test('another provider cannot manage the programme', async () => {
    const { program } = await publishedProgram();
    const other = await h.createUserWithRole('training_provider');
    expect((await request(app).post(`/api/training-programs/${program.id}/close`).set(auth(other.token))).status).toBe(404);
    expect((await request(app).get(`/api/training-programs/${program.id}/enrollments`).set(auth(other.token))).status).toBe(404);
  });
});

describe('enrollments', () => {
  test('apply, duplicate 409, provider sees contact but not sensitive fields, withdraw', async () => {
    const { owner, program } = await publishedProgram();
    const r = await resident();
    const a = await request(app).post(`/api/training-programs/${program.id}/enroll`).set(auth(r.token)).send({ motivation: 'I want to learn' });
    expect(a.status).toBe(201);
    expect(a.body.status).toBe('applied');
    expect((await request(app).post(`/api/training-programs/${program.id}/enroll`).set(auth(r.token)).send({})).status).toBe(409);

    const detail = await request(app).get(`/api/training-programs/${program.id}`).set(auth(r.token));
    expect(detail.body.my_enrollment.status).toBe('applied');

    const list = await request(app).get(`/api/training-programs/${program.id}/enrollments`).set(auth(owner.token));
    expect(list.body.data).toHaveLength(1);
    expect(list.body.data[0].email).toBeTruthy();
    for (const k of ['birth_date', 'sex', 'street_address']) expect(list.body.data[0]).not.toHaveProperty(k);

    const w = await request(app).post(`/api/enrollments/${a.body.id}/withdraw`).set(auth(r.token));
    expect(w.body.status).toBe('withdrawn');
    expect(w.body.history.map((x) => x.to_status)).toEqual(['applied', 'withdrawn']);
  });

  test('workflow and slot limit; completion adds skills and an outcome', async () => {
    const { owner, program } = await publishedProgram({ slots: 1 });
    const r1 = await resident();
    const r2 = await resident();
    const [s1, s2] = await skillIds(2);
    // r1 already lists s1 at an advanced level; completion must not lower it.
    await request(app).put('/api/residents/me/profile/skills').set(auth(r1.token)).send({ skills: [{ skillId: s1, proficiency: 3 }] });
    const e1 = (await request(app).post(`/api/training-programs/${program.id}/enroll`).set(auth(r1.token)).send({})).body;
    const e2 = (await request(app).post(`/api/training-programs/${program.id}/enroll`).set(auth(r2.token)).send({})).body;

    const move = (id, status) => request(app).patch(`/api/enrollments/${id}/status`).set(auth(owner.token)).send({ status });
    expect((await move(e1.id, 'completed')).status).toBe(422); // cannot skip steps
    expect((await move(e1.id, 'accepted')).status).toBe(200);
    expect((await move(e2.id, 'accepted')).status).toBe(409); // slot taken
    expect((await request(app).post(`/api/enrollments/${e1.id}/withdraw`).set(auth(r1.token))).status).toBe(422);
    expect((await move(e1.id, 'enrolled')).status).toBe(200);
    const done = await move(e1.id, 'completed');
    expect(done.status).toBe(200);
    expect(done.body.completed_at).toBeTruthy();

    const skills = await h.query('SELECT skill_id, proficiency, source FROM resident_skills WHERE resident_id = $1 ORDER BY skill_id', [r1.user.id]);
    expect(skills.rows).toEqual([
      { skill_id: s1, proficiency: 3, source: 'self_declared' },
      { skill_id: s2, proficiency: 1, source: 'training_completed' },
    ]);
    const outcome = await h.query(`SELECT 1 FROM employment_outcomes WHERE resident_id = $1 AND outcome_type = 'training_completed'`, [r1.user.id]);
    expect(outcome.rowCount).toBe(1);
    const note = await h.query(`SELECT body FROM notifications WHERE user_id = $1 ORDER BY created_at DESC LIMIT 1`, [r1.user.id]);
    expect(note.rows[0].body).toMatch(/1 skill from this course was added/);

    // Another resident cannot read r1's enrollment.
    expect((await request(app).get(`/api/enrollments/${e1.id}`).set(auth(r2.token))).status).toBe(404);
    const mine = await request(app).get('/api/enrollments/mine').set(auth(r1.token));
    expect(mine.body.data[0]).toMatchObject({ id: e1.id, status: 'completed' });
  });

  test('waiting list: numbered by time added, accept from it, slot-opened alert, withdraw', async () => {
    const { owner, program } = await publishedProgram({ slots: 1 });
    const [r1, r2, r3, r4] = [await resident(), await resident(), await resident(), await resident()];
    const enroll = async (r) => (await request(app).post(`/api/training-programs/${program.id}/enroll`).set(auth(r.token)).send({})).body;
    const [e1, e2, e3, e4] = [await enroll(r1), await enroll(r2), await enroll(r3), await enroll(r4)];
    const move = (id, status) => request(app).patch(`/api/enrollments/${id}/status`).set(auth(owner.token)).send({ status });

    expect((await move(e1.id, 'accepted')).status).toBe(200);
    const w3 = await move(e3.id, 'waitlisted');
    expect(w3.status).toBe(200);
    expect(w3.body).toMatchObject({ status: 'waitlisted', waitlist_position: 1 });
    expect((await move(e2.id, 'under_review')).status).toBe(200);
    expect((await move(e2.id, 'waitlisted')).body.waitlist_position).toBe(2);
    expect((await move(e4.id, 'waitlisted')).body.waitlist_position).toBe(3);

    const note = await h.query(`SELECT body FROM notifications WHERE user_id = $1 ORDER BY created_at DESC LIMIT 1`, [r2.user.id]);
    expect(note.rows[0].body).toMatch(/On the waiting list.*You are number 2 on the waiting list/);
    const mine = await request(app).get('/api/enrollments/mine').set(auth(r2.token));
    expect(mine.body.data[0]).toMatchObject({ status: 'waitlisted', waitlist_position: 2 });
    expect((await request(app).get(`/api/enrollments/${e2.id}`).set(auth(r2.token))).body.waitlist_position).toBe(2);

    // The provider's list puts the waiting list in order; filtering by status works.
    const list = await request(app).get(`/api/training-programs/${program.id}/enrollments?status=waitlisted`).set(auth(owner.token));
    expect(list.body.data.map((x) => [x.id, x.waitlist_position])).toEqual([[e3.id, 1], [e2.id, 2], [e4.id, 3]]);
    const all = await request(app).get(`/api/training-programs/${program.id}/enrollments`).set(auth(owner.token));
    expect(all.body.data.find((x) => x.id === e1.id).waitlist_position).toBeNull();

    // Slots still apply to people on the waiting list.
    expect((await move(e3.id, 'accepted')).status).toBe(409);
    expect((await move(e3.id, 'enrolled')).status).toBe(422);

    // A withdrawal renumbers the rest.
    expect((await request(app).post(`/api/enrollments/${e3.id}/withdraw`).set(auth(r3.token))).body.status).toBe('withdrawn');
    expect((await request(app).get(`/api/enrollments/${e2.id}`).set(auth(r2.token))).body.waitlist_position).toBe(1);
    expect((await h.query('SELECT waitlisted_at FROM training_enrollments WHERE id = $1', [e3.id])).rows[0].waitlisted_at).toBeNull();

    // Dropping an accepted trainee opens a slot: the provider is told who is next.
    expect((await move(e1.id, 'dropped')).status).toBe(200);
    const alert = await h.query(`SELECT title, body FROM notifications WHERE user_id = $1 AND type = 'training_waitlist'`, [owner.user.id]);
    expect(alert.rowCount).toBe(1);
    expect(alert.rows[0].body).toMatch(/^2 people are on the waiting list\. Next in line: /);

    const acc = await move(e2.id, 'accepted');
    expect(acc.status).toBe(200);
    expect(acc.body.waitlist_position).toBeNull();
    expect((await request(app).get(`/api/enrollments/${e4.id}`).set(auth(r4.token))).body.waitlist_position).toBe(1);
    // Dropping someone who never held a slot sends no alert.
    expect((await move(e4.id, 'rejected')).status).toBe(200);
    expect((await h.query(`SELECT 1 FROM notifications WHERE user_id = $1 AND type = 'training_waitlist'`, [owner.user.id])).rowCount).toBe(1);
  });

  test('erasing a resident on the waiting list withdraws the enrollment', async () => {
    const { owner, program } = await publishedProgram({ slots: 1 });
    const r = await resident();
    const e = (await request(app).post(`/api/training-programs/${program.id}/enroll`).set(auth(r.token)).send({})).body;
    await request(app).patch(`/api/enrollments/${e.id}/status`).set(auth(owner.token)).send({ status: 'waitlisted' });
    const del = await request(app).post('/api/auth/delete-account').set(auth(r.token)).send({ password: 'Password123', confirm: 'DELETE' });
    expect(del.status).toBe(200);
    const { rows: [row] } = await h.query('SELECT status, waitlisted_at FROM training_enrollments WHERE id = $1', [e.id]);
    expect(row.status).toBe('withdrawn');
  });

  test('cannot enroll in a non-public programme', async () => {
    const { owner, provider } = await verifiedProvider();
    const draft = await request(app).post('/api/training-programs').set(auth(owner.token)).send(await programBody(provider.id));
    const r = await resident();
    expect((await request(app).post(`/api/training-programs/${draft.body.id}/enroll`).set(auth(r.token)).send({})).status).toBe(404);
  });
});

describe('training completion certificates', () => {
  async function enrollee() {
    const ctx = await publishedProgram({ slots: 2 });
    const r = await resident();
    const e = (await request(app).post(`/api/training-programs/${ctx.program.id}/enroll`).set(auth(r.token)).send({})).body;
    const move = (status) => request(app).patch(`/api/enrollments/${e.id}/status`).set(auth(ctx.owner.token)).send({ status });
    return { ...ctx, r, e, move };
  }
  const upload = (token, id, buf = PDF, name = 'certificate.pdf') =>
    request(app).post(`/api/enrollments/${id}/certificate`).set(auth(token)).attach('file', buf, name);
  const storedName = async (fileId) => (await h.query('SELECT stored_name FROM files WHERE id = $1', [fileId])).rows[0]?.stored_name;

  test('only after completion; the resident is notified and downloads it; it belongs to the resident', async () => {
    const { owner, r, e, move, program } = await enrollee();
    await move('accepted');
    await move('enrolled');
    const early = await upload(owner.token, e.id);
    expect(early.status).toBe(409);
    await move('completed');

    const up = await upload(owner.token, e.id);
    expect(up.status).toBe(201);
    expect(up.body).toMatchObject({ certificate_name: 'certificate.pdf', certificate_type: 'application/pdf' });
    const fileId = up.body.certificate_file_id;
    const { rows: [f] } = await h.query('SELECT owner_user_id, purpose FROM files WHERE id = $1', [fileId]);
    expect(f).toEqual({ owner_user_id: r.user.id, purpose: 'certificate' });

    const n = await h.query(`SELECT title FROM notifications WHERE user_id = $1 AND type = 'enrollment_certificate'`, [r.user.id]);
    expect(n.rows[0].title).toBe('Training certificate available');
    const mine = await request(app).get('/api/enrollments/mine').set(auth(r.token));
    expect(mine.body.data[0].has_certificate).toBe(true);
    const view = await request(app).get(`/api/enrollments/${e.id}`).set(auth(r.token));
    expect(view.body.certificate_file_id).toBe(fileId);
    const list = await request(app).get(`/api/training-programs/${program.id}/enrollments`).set(auth(owner.token));
    expect(list.body.data[0].certificate_name).toBe('certificate.pdf');

    const dl = (token) => request(app).get(`/api/files/${fileId}/download`).set(auth(token));
    expect((await dl(r.token)).status).toBe(200);
    expect((await dl(owner.token)).status).toBe(200);
    expect((await dl((await h.createUserWithRole('peso_officer')).token)).status).toBe(200);
    expect((await dl((await h.createUserWithRole('training_provider')).token)).status).toBe(404);
    expect((await dl((await h.createUserWithRole('employer')).token)).status).toBe(404);
    expect((await dl((await resident()).token)).status).toBe(404);
  });

  test('replace and remove clean up the old file; other providers and residents cannot upload', async () => {
    const { owner, r, e, move } = await enrollee();
    for (const s of ['accepted', 'enrolled', 'completed']) await move(s);
    const first = (await upload(owner.token, e.id)).body.certificate_file_id;
    const firstStored = await storedName(first);
    expect((await upload(owner.token, e.id, Buffer.from('not a pdf'), 'x.pdf')).status).toBe(400);

    const other = await h.createUserWithRole('training_provider');
    expect((await upload(other.token, e.id)).status).toBe(404);
    // Refused before the upload is read (no file attached: an early 403 would reset a streaming upload in the test client).
    expect((await request(app).post(`/api/enrollments/${e.id}/certificate`).set(auth(r.token))).status).toBe(403);

    const second = (await upload(owner.token, e.id, Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.from('\x00\x10JFIF test scan '.repeat(20))]), 'scan.jpg')).body;
    expect(second.certificate_type).toBe('image/jpeg');
    expect(fs.existsSync(require('node:path').join(config.uploads.dir, firstStored))).toBe(false);
    const n = await h.query(`SELECT title FROM notifications WHERE user_id = $1 AND type = 'enrollment_certificate' ORDER BY created_at`, [r.user.id]);
    expect(n.rows.map((x) => x.title)).toEqual(['Training certificate available', 'Training certificate updated']);

    const secondStored = await storedName(second.certificate_file_id);
    const rm = await request(app).delete(`/api/enrollments/${e.id}/certificate`).set(auth(owner.token));
    expect(rm.status).toBe(200);
    expect(rm.body.certificate_file_id).toBeNull();
    expect(fs.existsSync(require('node:path').join(config.uploads.dir, secondStored))).toBe(false);
    expect((await request(app).delete(`/api/enrollments/${e.id}/certificate`).set(auth(owner.token))).status).toBe(404);
  });

  test('erasing the resident removes their certificate file', async () => {
    const { owner, r, e, move } = await enrollee();
    for (const s of ['accepted', 'enrolled', 'completed']) await move(s);
    const fileId = (await upload(owner.token, e.id)).body.certificate_file_id;
    const stored = await storedName(fileId);
    const del = await request(app).post('/api/auth/delete-account').set(auth(r.token)).send({ password: 'Password123', confirm: 'DELETE' });
    expect(del.status).toBe(200);
    expect(fs.existsSync(require('node:path').join(config.uploads.dir, stored))).toBe(false);
    const { rows: [row] } = await h.query('SELECT certificate_file_id FROM training_enrollments WHERE id = $1', [e.id]);
    expect(row.certificate_file_id).toBeNull();
  });
});
