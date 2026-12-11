'use strict';
const h = require('./helpers');
const { expirePrograms } = require('../src/services/livelihood.service');
const { app, request } = h;

const auth = (token) => ({ Authorization: `Bearer ${token}` });

beforeEach(h.resetData);
afterAll(() => h.pool.end());

const phDate = (days = 0) => new Date(Date.now() + 8 * 3600e3 + days * 86400e3).toISOString().slice(0, 10);
const livelihoodCategory = async () =>
  (await h.query(`SELECT id FROM program_categories WHERE domain = 'livelihood' ORDER BY id LIMIT 1`)).rows[0].id;

async function resident(status = 'unemployed') {
  const { body } = await h.registerResident();
  const res = await h.login(body.email);
  await h.query('UPDATE resident_profiles SET employment_status = $2 WHERE user_id = $1', [res.body.user.id, status]);
  return { token: res.body.accessToken, user: res.body.user };
}

async function programBody(providerId, overrides = {}) {
  return {
    providerId, title: 'Test Starter Kit Programme', description: 'Test description', categoryId: await livelihoodCategory(),
    assistanceType: 'starter_kit', eligibility: 'Test eligibility', requiredDocuments: ['Barangay certificate'],
    targetBeneficiaries: ['fisherfolk'], applicationDeadline: phDate(10), slots: 1,
    ...overrides,
  };
}

/** PESO officer with a confirmed provider and a published programme. */
async function published(overrides) {
  const peso = await h.createUserWithRole('peso_officer');
  const prov = await request(app).post('/api/livelihood/providers').set(auth(peso.token))
    .send({ name: 'Test Livelihood Office', providerType: 'lgu_office', barangayId: await h.anyBarangayId(), latitude: 9.12, longitude: 125.53 });
  expect(prov.status).toBe(201);
  await request(app).post(`/api/livelihood/providers/${prov.body.id}/status`).set(auth(peso.token)).send({ status: 'verified' });
  const prog = await request(app).post('/api/livelihood/programs').set(auth(peso.token)).send(await programBody(prov.body.id, { publish: true, ...overrides }));
  expect(prog.status).toBe(201);
  return { peso, provider: prov.body, program: prog.body };
}

describe('livelihood providers and programmes', () => {
  test('only livelihood officers manage providers; programmes need a confirmed provider to publish', async () => {
    const r = await resident();
    expect((await request(app).get('/api/livelihood/providers').set(auth(r.token))).status).toBe(403);
    const employer = await h.createUserWithRole('employer');
    expect((await request(app).post('/api/livelihood/providers').set(auth(employer.token)).send({ name: 'x', providerType: 'ngo' })).status).toBe(403);

    const peso = await h.createUserWithRole('peso_officer');
    const prov = await request(app).post('/api/livelihood/providers').set(auth(peso.token)).send({ name: 'Test NGO', providerType: 'ngo' });
    expect(prov.body.verification_status).toBe('pending');
    const early = await request(app).post('/api/livelihood/programs').set(auth(peso.token)).send(await programBody(prov.body.id, { publish: true }));
    expect(early.status).toBe(403);
    const draft = await request(app).post('/api/livelihood/programs').set(auth(peso.token)).send(await programBody(prov.body.id));
    expect(draft.body.status).toBe('draft');
    expect((await h.asViewer(`/api/livelihood/programs/${draft.body.id}`)).status).toBe(404);
  });

  test('published programme is public; filter by beneficiary; suspension hides it; pins hidden until verified', async () => {
    const { peso, provider, program } = await published();
    const open = await request(app).post('/api/livelihood/programs').set(auth(peso.token))
      .send(await programBody(provider.id, { publish: true, title: 'Open To All', targetBeneficiaries: [], applicationDeadline: null, slots: null }));
    expect(open.status).toBe(201);

    const fisher = await h.asViewer('/api/livelihood/programs?beneficiary=fisherfolk');
    expect(fisher.body.data.map((p) => p.id).sort()).toEqual([program.id, open.body.id].sort());
    const student = await h.asViewer('/api/livelihood/programs?beneficiary=student');
    expect(student.body.data.map((p) => p.id)).toEqual([open.body.id]);
    expect(student.body.data[0].latitude).toBeNull();

    const r = await resident('fisherfolk');
    const detail = await request(app).get(`/api/livelihood/programs/${program.id}`).set(auth(r.token));
    expect(detail.body).toMatchObject({ targets_me: true, my_application: null });

    await request(app).post(`/api/livelihood/providers/${provider.id}/status`).set(auth(peso.token)).send({ status: 'suspended' });
    expect((await h.asViewer('/api/livelihood/programs')).body.total).toBe(0);
  });

  test('validation, category domain, close and expiry', async () => {
    const { peso, provider, program } = await published();
    const bad = await request(app).post('/api/livelihood/programs').set(auth(peso.token))
      .send(await programBody(provider.id, { assistanceType: 'cash_prize', targetBeneficiaries: ['aliens'], applicationDeadline: phDate(-2), eligibility: '' }));
    expect(bad.status).toBe(400);
    expect(bad.body.error.details.map((d) => d.path)).toEqual(expect.arrayContaining(['assistanceType', 'applicationDeadline', 'eligibility']));
    const trainingCat = (await h.query(`SELECT id FROM program_categories WHERE domain = 'training' LIMIT 1`)).rows[0].id;
    expect((await request(app).post('/api/livelihood/programs').set(auth(peso.token)).send(await programBody(provider.id, { categoryId: trainingCat }))).status).toBe(422);

    await h.query(`UPDATE livelihood_programs SET application_deadline = $2 WHERE id = $1`, [program.id, phDate(-1)]);
    expect(await expirePrograms()).toBe(1);
    const second = await request(app).post('/api/livelihood/programs').set(auth(peso.token)).send(await programBody(provider.id, { publish: true }));
    expect((await request(app).post(`/api/livelihood/programs/${second.body.id}/close`).set(auth(peso.token))).body.status).toBe('closed');
    expect((await request(app).delete(`/api/livelihood/programs/${second.body.id}`).set(auth(peso.token))).status).toBe(422);
  });
});

describe('livelihood applications', () => {
  test('apply, duplicate 409, officers see applicants without sensitive fields, resident never sees assessment notes', async () => {
    const { peso, program } = await published();
    const r = await resident('fisherfolk');
    await h.query(`UPDATE resident_profiles SET birth_date = '1990-01-01', street_address = 'Secret St' WHERE user_id = $1`, [r.user.id]);
    const a = await request(app).post(`/api/livelihood/programs/${program.id}/apply`).set(auth(r.token)).send({ businessIdea: 'Dried fish' });
    expect(a.status).toBe(201);
    expect((await request(app).post(`/api/livelihood/programs/${program.id}/apply`).set(auth(r.token)).send({})).status).toBe(409);
    const alert = await h.query(`SELECT 1 FROM notifications WHERE user_id = $1 AND type = 'new_livelihood_application'`, [peso.user.id]);
    expect(alert.rowCount).toBe(1);

    const list = await request(app).get(`/api/livelihood/programs/${program.id}/applications`).set(auth(peso.token));
    expect(list.body.data[0]).toMatchObject({ business_idea: 'Dried fish', employment_status: 'fisherfolk' });
    expect(JSON.stringify(list.body)).not.toMatch(/1990-01-01|Secret St/);

    await request(app).patch(`/api/livelihood/applications/${a.body.id}/status`).set(auth(peso.token))
      .send({ status: 'under_review', assessmentNotes: 'Internal: verify boat ownership', note: 'Please bring your BFAR registration' });
    const own = await request(app).get(`/api/livelihood/applications/${a.body.id}`).set(auth(r.token));
    expect(own.body).not.toHaveProperty('assessment_notes');
    expect(own.body.history.at(-1).note).toBe('Please bring your BFAR registration');
    const officerView = await request(app).get(`/api/livelihood/applications/${a.body.id}`).set(auth(peso.token));
    expect(officerView.body.assessment_notes).toBe('Internal: verify boat ownership');

    const other = await resident();
    expect((await request(app).get(`/api/livelihood/applications/${a.body.id}`).set(auth(other.token))).status).toBe(404);
  });

  test('workflow: referral decision, slot limit, assistance records an outcome, rejection needs a reason', async () => {
    const { peso, program } = await published(); // 1 slot
    const r1 = await resident('fisherfolk');
    const r2 = await resident('fisherfolk');
    const a1 = (await request(app).post(`/api/livelihood/programs/${program.id}/apply`).set(auth(r1.token)).send({})).body;
    const a2 = (await request(app).post(`/api/livelihood/programs/${program.id}/apply`).set(auth(r2.token)).send({})).body;
    const move = (id, body) => request(app).patch(`/api/livelihood/applications/${id}/status`).set(auth(peso.token)).send(body);

    expect((await move(a1.id, { status: 'approved' })).status).toBe(422); // must be reviewed first
    expect((await move(a1.id, { status: 'under_review' })).status).toBe(200);
    expect((await move(a1.id, { status: 'referred' })).status).toBe(200);
    const approved = await move(a1.id, { status: 'approved' });
    expect(approved.body.decided_by_provider).toBe(true);

    await move(a2.id, { status: 'under_review' });
    expect((await move(a2.id, { status: 'approved' })).status).toBe(409);
    expect((await move(a2.id, { status: 'rejected' })).status).toBe(400);
    expect((await move(a2.id, { status: 'rejected', note: 'No slots left this cycle' })).status).toBe(200);

    expect((await move(a1.id, { status: 'assistance_received' })).status).toBe(400); // details required
    expect((await move(a1.id, { status: 'assistance_received', assistanceDetails: 'Test kit released' })).status).toBe(200);
    const outcome = await h.query(`SELECT 1 FROM employment_outcomes WHERE resident_id = $1 AND outcome_type = 'livelihood_started'`, [r1.user.id]);
    expect(outcome.rowCount).toBe(1);
    expect((await request(app).post(`/api/livelihood/applications/${a1.id}/withdraw`).set(auth(r1.token))).status).toBe(422);
    const mine = await request(app).get('/api/livelihood/applications/mine').set(auth(r1.token));
    expect(mine.body.data[0]).toMatchObject({ id: a1.id, status: 'assistance_received' });
  });

  test('resident can withdraw early; cannot apply to drafts', async () => {
    const { peso, provider, program } = await published();
    const r = await resident();
    const a = (await request(app).post(`/api/livelihood/programs/${program.id}/apply`).set(auth(r.token)).send({})).body;
    expect((await request(app).post(`/api/livelihood/applications/${a.id}/withdraw`).set(auth(r.token))).body.status).toBe('withdrawn');
    const draft = await request(app).post('/api/livelihood/programs').set(auth(peso.token)).send(await programBody(provider.id));
    expect((await request(app).post(`/api/livelihood/programs/${draft.body.id}/apply`).set(auth(r.token)).send({})).status).toBe(404);
  });
});
