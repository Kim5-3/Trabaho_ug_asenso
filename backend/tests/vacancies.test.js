'use strict';
const h = require('./helpers');
const { phDate } = require('../src/utils/dates');
const { expireVacancies } = require('../src/services/vacancy.service');
const { app, request } = h;

const auth = (token) => ({ Authorization: `Bearer ${token}` });
beforeEach(h.resetData);
afterAll(() => h.pool.end());

async function ref() {
  const one = async (sql) => (await h.query(sql)).rows[0].id;
  return {
    category: await one('SELECT id FROM job_categories ORDER BY id LIMIT 1'),
    level: await one(`SELECT id FROM education_levels WHERE code = 'senior_high'`),
    skillA: await one('SELECT id FROM skills ORDER BY id LIMIT 1'),
    skillB: await one('SELECT id FROM skills ORDER BY id OFFSET 1 LIMIT 1'),
    barangay: await one('SELECT id FROM barangays ORDER BY id LIMIT 1'),
  };
}

/** Employer with a business set directly to the given verification status (verification flow is covered elsewhere). */
async function employer(status = 'verified', { pinVerified = true } = {}) {
  const e = await h.createUserWithRole('employer');
  const r = await ref();
  const { rows } = await h.query(
    `INSERT INTO businesses (owner_user_id, name, business_type, address, barangay_id, verification_status, location, location_verified, data_origin)
     VALUES ($1, 'Test Bakery', 'other', 'Test St', $2, $3, ST_SetSRID(ST_MakePoint(125.53, 9.12), 4326)::geography, $4, 'test') RETURNING id`,
    [e.user.id, r.barangay, status, pinVerified]
  );
  await h.query('INSERT INTO employer_members (business_id, user_id, is_owner) VALUES ($1, $2, true)', [rows[0].id, e.user.id]);
  return { ...e, businessId: rows[0].id };
}

async function vacancyBody(businessId, overrides = {}) {
  const r = await ref();
  return {
    businessId, title: 'Baker Assistant', description: 'Assist in baking bread and pastries.', categoryId: r.category,
    minEducationLevelId: r.level, minExperienceMonths: 6, salaryMin: 12000, salaryMax: 15000,
    employmentType: 'full_time', barangayId: r.barangay, openings: 2, applicationDeadline: phDate(30),
    skills: [{ skillId: r.skillA, isMandatory: true, minProficiency: 2 }, { skillId: r.skillB }],
    ...overrides,
  };
}

async function publishedVacancy(overrides) {
  const e = await employer();
  const peso = await h.createUserWithRole('peso_officer');
  const created = await request(app).post('/api/vacancies').set(auth(e.token)).send(await vacancyBody(e.businessId, { submit: true, ...overrides }));
  await request(app).post(`/api/vacancies/${created.body.id}/review`).set(auth(peso.token)).send({ decision: 'approved' });
  return { employer: e, peso, vacancyId: created.body.id };
}

async function resident(overrides) {
  const { body } = await h.registerResident(overrides);
  const res = await h.login(body.email);
  return { token: res.body.accessToken, id: res.body.user.id };
}

describe('posting vacancies', () => {
  test('unverified businesses cannot post', async () => {
    const e = await employer('pending');
    const res = await request(app).post('/api/vacancies').set(auth(e.token)).send(await vacancyBody(e.businessId));
    expect(res.status).toBe(403);
    expect(res.body.error.message).toMatch(/must be verified/);
  });

  test('draft is created with skills and inherits the verified business pin; not public', async () => {
    const e = await employer();
    const res = await request(app).post('/api/vacancies').set(auth(e.token)).send(await vacancyBody(e.businessId));
    expect(res.status).toBe(201);
    expect(res.body.status).toBe('draft');
    expect(res.body.skills).toHaveLength(2);
    expect(res.body.skills[0].is_mandatory).toBe(true);
    expect(res.body.location_verified).toBe(true);
    expect(res.body.is_public).toBe(false);
    expect((await h.asViewer(`/api/vacancies/${res.body.id}`)).status).toBe(404);
  });

  test('validates deadline, salary range and duplicate skills', async () => {
    const e = await employer();
    const r = await ref();
    const res = await request(app).post('/api/vacancies').set(auth(e.token)).send(await vacancyBody(e.businessId, {
      applicationDeadline: phDate(-1), salaryMin: 20000, salaryMax: 10000,
      skills: [{ skillId: r.skillA }, { skillId: r.skillA }],
    }));
    expect(res.status).toBe(400);
    const paths = res.body.error.details.map((d) => d.path);
    expect(paths).toEqual(expect.arrayContaining(['applicationDeadline', 'salaryMax', 'skills']));
    const far = await request(app).post('/api/vacancies').set(auth(e.token)).send(await vacancyBody(e.businessId, { applicationDeadline: phDate(400) }));
    expect(far.status).toBe(400);
  });

  test('employers cannot post for or edit another business', async () => {
    const a = await employer();
    const b = await employer();
    expect((await request(app).post('/api/vacancies').set(auth(b.token)).send(await vacancyBody(a.businessId))).status).toBe(404);
    const created = await request(app).post('/api/vacancies').set(auth(a.token)).send(await vacancyBody(a.businessId));
    const { businessId: _x, ...upd } = await vacancyBody(a.businessId);
    expect((await request(app).put(`/api/vacancies/${created.body.id}`).set(auth(b.token)).send(upd)).status).toBe(404);
  });
});

describe('approval workflow', () => {
  test('submit → PESO approves → public, searchable, published_at set, employer notified', async () => {
    const e = await employer();
    const peso = await h.createUserWithRole('peso_officer');
    const created = await request(app).post('/api/vacancies').set(auth(e.token)).send(await vacancyBody(e.businessId));
    const id = created.body.id;
    expect((await request(app).post(`/api/vacancies/${id}/submit`).set(auth(e.token))).body.status).toBe('pending_approval');

    const queue = await request(app).get('/api/vacancies/review/queue').set(auth(peso.token));
    expect(queue.body.total).toBe(1);
    const approved = await request(app).post(`/api/vacancies/${id}/review`).set(auth(peso.token)).send({ decision: 'approved' });
    expect(approved.body.status).toBe('approved');
    expect(approved.body.published_at).toBeTruthy();

    const pub = await h.asViewer(`/api/vacancies/${id}`);
    expect(pub.status).toBe(200);
    expect(pub.body).not.toHaveProperty('review_notes');
    expect((await h.asViewer('/api/vacancies?q=baker')).body.total).toBe(1);
    expect((await request(app).get('/api/vacancies/open-count')).body).toEqual({ open: 1 }); // the visitor teaser counts it
    expect((await request(app).get('/api/public/summary')).body).toMatchObject({ vacancies: 1 });
    const n = await h.query(`SELECT title FROM notifications WHERE user_id = $1 AND type = 'vacancy_review'`, [e.user.id]);
    expect(n.rows[0].title).toBe('Vacancy approved');
  });

  test('rejection needs notes; rejected can be fixed and resubmitted', async () => {
    const e = await employer();
    const peso = await h.createUserWithRole('peso_officer');
    const id = (await request(app).post('/api/vacancies').set(auth(e.token)).send(await vacancyBody(e.businessId, { submit: true }))).body.id;
    expect((await request(app).post(`/api/vacancies/${id}/review`).set(auth(peso.token)).send({ decision: 'rejected' })).status).toBe(400);
    const rej = await request(app).post(`/api/vacancies/${id}/review`).set(auth(peso.token)).send({ decision: 'rejected', notes: 'Add salary details' });
    expect(rej.body.status).toBe('rejected');
    expect((await request(app).post(`/api/vacancies/${id}/submit`).set(auth(e.token))).body.status).toBe('pending_approval');
  });

  test('editing an approved vacancy hides it until re-approved', async () => {
    const { employer: e, vacancyId } = await publishedVacancy();
    const { businessId: _b, submit: _s, ...upd } = await vacancyBody(e.businessId, { title: 'Senior Baker' });
    const res = await request(app).put(`/api/vacancies/${vacancyId}`).set(auth(e.token)).send(upd);
    expect(res.body.status).toBe('pending_approval');
    expect((await h.asViewer(`/api/vacancies/${vacancyId}`)).status).toBe(404);
  });

  test('a custom pin is unverified until the reviewer verifies it; public sees coordinates only when verified', async () => {
    const e = await employer();
    const peso = await h.createUserWithRole('peso_officer');
    const id = (await request(app).post('/api/vacancies').set(auth(e.token))
      .send(await vacancyBody(e.businessId, { submit: true, latitude: 9.2, longitude: 125.6 }))).body.id;
    await request(app).post(`/api/vacancies/${id}/review`).set(auth(peso.token)).send({ decision: 'approved' });
    let pub = await h.asViewer(`/api/vacancies/${id}`);
    expect(pub.body.latitude).toBeNull();

    const { businessId: _b, submit: _s, ...upd } = await vacancyBody(e.businessId, { latitude: 9.2, longitude: 125.6 });
    await request(app).put(`/api/vacancies/${id}`).set(auth(e.token)).send(upd);
    await request(app).post(`/api/vacancies/${id}/review`).set(auth(peso.token)).send({ decision: 'approved', locationVerified: true });
    pub = await h.asViewer(`/api/vacancies/${id}`);
    expect(pub.body.latitude).toBeCloseTo(9.2);
  });

  test('only reviewers can review; only pending can be reviewed', async () => {
    const { employer: e, peso, vacancyId } = await publishedVacancy();
    expect((await request(app).post(`/api/vacancies/${vacancyId}/review`).set(auth(e.token)).send({ decision: 'approved' })).status).toBe(403);
    expect((await request(app).post(`/api/vacancies/${vacancyId}/review`).set(auth(peso.token)).send({ decision: 'approved' })).status).toBe(422);
  });
});

describe('public visibility rules', () => {
  test('expired, closed, deleted and suspended-business vacancies are hidden', async () => {
    const { employer: e, vacancyId } = await publishedVacancy();
    expect((await h.asViewer('/api/vacancies')).body.total).toBe(1);

    await h.query(`UPDATE businesses SET verification_status = 'suspended' WHERE id = $1`, [e.businessId]);
    expect((await h.asViewer('/api/vacancies')).body.total).toBe(0);
    await h.query(`UPDATE businesses SET verification_status = 'verified' WHERE id = $1`, [e.businessId]);

    await h.query(`UPDATE job_vacancies SET application_deadline = $2 WHERE id = $1`, [vacancyId, phDate(-1)]);
    expect((await h.asViewer('/api/vacancies')).body.total).toBe(0); // hidden even before the job runs
    expect(await expireVacancies()).toBe(1);
    expect((await h.query('SELECT status FROM job_vacancies WHERE id = $1', [vacancyId])).rows[0].status).toBe('expired');
  });

  test('employer can close an open vacancy; closed cannot be edited', async () => {
    const { employer: e, vacancyId } = await publishedVacancy();
    expect((await request(app).post(`/api/vacancies/${vacancyId}/close`).set(auth(e.token))).body.status).toBe('closed');
    expect((await h.asViewer(`/api/vacancies/${vacancyId}`)).status).toBe(404);
    const { businessId: _b, submit: _s, ...upd } = await vacancyBody(e.businessId);
    expect((await request(app).put(`/api/vacancies/${vacancyId}`).set(auth(e.token)).send(upd)).status).toBe(403);
  });

  test('drafts can be deleted; approved cannot', async () => {
    const e = await employer();
    const id = (await request(app).post('/api/vacancies').set(auth(e.token)).send(await vacancyBody(e.businessId))).body.id;
    expect((await request(app).delete(`/api/vacancies/${id}`).set(auth(e.token))).status).toBe(204);
    expect((await request(app).get('/api/vacancies/mine').set(auth(e.token))).body.total).toBe(0);
    const pub = await publishedVacancy();
    expect((await request(app).delete(`/api/vacancies/${pub.vacancyId}`).set(auth(pub.employer.token))).status).toBe(422);
  });

  test('search filters, sort and pagination', async () => {
    const r = await ref();
    const { employer: e, peso } = await publishedVacancy({ title: 'Cook', salaryMin: 10000, salaryMax: 11000, employmentType: 'part_time' });
    for (const [title, max] of [['Cashier', 14000], ['Driver', 20000]]) {
      const id = (await request(app).post('/api/vacancies').set(auth(e.token))
        .send(await vacancyBody(e.businessId, { title, salaryMin: 9000, salaryMax: max, submit: true }))).body.id;
      await request(app).post(`/api/vacancies/${id}/review`).set(auth(peso.token)).send({ decision: 'approved' });
    }
    const get = async (qs) => (await h.asViewer(`/api/vacancies?${qs}`)).body;
    expect((await get('')).total).toBe(3);
    expect((await get('employmentType=part_time')).data.map((v) => v.title)).toEqual(['Cook']);
    expect((await get('minSalary=13000')).total).toBe(2);
    expect((await get('sort=salary')).data[0].title).toBe('Driver');
    expect((await get(`categoryId=${r.category}&pageSize=2&page=2`)).data).toHaveLength(1);
    expect((await get("q=' OR 1=1 --")).total).toBe(0);
  });
});

describe('applications', () => {
  test('resident applies once; employer notified; history recorded; resident sees own application', async () => {
    const { employer: e, vacancyId } = await publishedVacancy();
    const r = await resident();
    const res = await request(app).post(`/api/vacancies/${vacancyId}/apply`).set(auth(r.token)).send({ coverNote: 'I can start next week.' });
    expect(res.status).toBe(201);
    expect(res.body.status).toBe('submitted');
    expect(res.body.history.map((x) => x.to_status)).toEqual(['submitted']);
    expect((await request(app).post(`/api/vacancies/${vacancyId}/apply`).set(auth(r.token)).send({})).status).toBe(409);

    const n = await h.query(`SELECT 1 FROM notifications WHERE user_id = $1 AND type = 'new_application'`, [e.user.id]);
    expect(n.rowCount).toBe(1);
    const mine = await request(app).get('/api/applications/mine').set(auth(r.token));
    expect(mine.body.data[0].title).toBe('Baker Assistant');
    const detail = await request(app).get(`/api/vacancies/${vacancyId}`).set(auth(r.token));
    expect(detail.body.my_application.status).toBe('submitted');
  });

  test('cannot apply to hidden vacancies; non-residents cannot apply', async () => {
    const e = await employer();
    const draft = (await request(app).post('/api/vacancies').set(auth(e.token)).send(await vacancyBody(e.businessId))).body.id;
    const r = await resident();
    expect((await request(app).post(`/api/vacancies/${draft}/apply`).set(auth(r.token)).send({})).status).toBe(404);
    const { vacancyId } = await publishedVacancy();
    expect((await request(app).post(`/api/vacancies/${vacancyId}/apply`).set(auth(e.token)).send({})).status).toBe(403);
  });

  test('employer moves through the workflow; illegal jumps rejected; hire creates an outcome; resident notified', async () => {
    const { employer: e, vacancyId } = await publishedVacancy();
    const r = await resident();
    const appId = (await request(app).post(`/api/vacancies/${vacancyId}/apply`).set(auth(r.token)).send({})).body.id;
    const set = (status, note) => request(app).patch(`/api/applications/${appId}/status`).set(auth(e.token)).send({ status, note });

    expect((await set('hired')).status).toBe(422); // cannot skip steps
    for (const s of ['under_review', 'shortlisted', 'interview']) expect((await set(s)).status).toBe(200);
    const hired = await set('hired', 'Start on Monday');
    expect(hired.body.history.map((x) => x.to_status)).toEqual(['submitted', 'under_review', 'shortlisted', 'interview', 'hired']);
    expect((await set('not_selected')).status).toBe(422); // final

    const outcome = await h.query(`SELECT outcome_type, confirmed_at FROM employment_outcomes WHERE job_application_id = $1`, [appId]);
    expect(outcome.rows[0]).toEqual({ outcome_type: 'hired', confirmed_at: null });
    const notes = await h.query(`SELECT body FROM notifications WHERE user_id = $1 AND type = 'application_status' ORDER BY created_at DESC LIMIT 1`, [r.id]);
    expect(notes.rows[0].body).toMatch(/Hired.*Start on Monday/);
  });

  test('resident can withdraw before a decision but not after', async () => {
    const { employer: e, vacancyId } = await publishedVacancy();
    const r = await resident();
    const appId = (await request(app).post(`/api/vacancies/${vacancyId}/apply`).set(auth(r.token)).send({})).body.id;
    expect((await request(app).post(`/api/applications/${appId}/withdraw`).set(auth(r.token))).body.status).toBe('withdrawn');
    expect((await request(app).patch(`/api/applications/${appId}/status`).set(auth(e.token)).send({ status: 'under_review' })).status).toBe(422);
    expect((await request(app).post(`/api/applications/${appId}/withdraw`).set(auth(r.token))).status).toBe(422);
  });

  test('applicant privacy: shared profile excludes sensitive fields; unshared profile is refused; other employers see nothing', async () => {
    const { employer: e, vacancyId } = await publishedVacancy();
    const shared = await resident({ firstName: 'Shared' });
    await h.query(`UPDATE resident_profiles SET birth_date = '1999-01-01', street_address = 'Secret Purok', sex = 'female' WHERE user_id = $1`, [shared.id]);
    const hidden = await resident({ firstName: 'Hidden' });
    await h.query('UPDATE resident_profiles SET share_profile_with_employers = false WHERE user_id = $1', [hidden.id]);
    const a1 = (await request(app).post(`/api/vacancies/${vacancyId}/apply`).set(auth(shared.token)).send({})).body.id;
    const a2 = (await request(app).post(`/api/vacancies/${vacancyId}/apply`).set(auth(hidden.token)).send({})).body.id;

    const list = await request(app).get(`/api/vacancies/${vacancyId}/applications`).set(auth(e.token));
    const byName = Object.fromEntries(list.body.data.map((x) => [x.first_name, x]));
    expect(byName.Shared.email).toBeTruthy();
    expect(byName.Hidden.email).toBeNull();

    // A certificate with an uploaded copy: the employer sees the certificate, not the file or its name.
    const cert = await request(app).post('/api/residents/me/profile/certifications').set(auth(shared.token)).send({ name: 'Test NC II' });
    await request(app).post(`/api/residents/me/profile/certifications/${cert.body.certifications[0].id}/file`).set(auth(shared.token))
      .attach('file', Buffer.from('%PDF-1.4 test'), 'juan-dela-cruz-id.pdf');

    const prof = await request(app).get(`/api/applications/${a1}/applicant`).set(auth(e.token));
    expect(prof.status).toBe(200);
    expect(prof.body.certifications[0].name).toBe('Test NC II');
    expect(prof.body.certifications[0]).not.toHaveProperty('file_id');
    expect(prof.body.certifications[0]).not.toHaveProperty('file_name');
    expect(prof.body.profile).not.toHaveProperty('assisted_by_name');
    expect(prof.body.profile).not.toHaveProperty('staff_managed');
    expect(prof.body.profile).not.toHaveProperty('birth_date');
    expect(prof.body.profile).not.toHaveProperty('street_address');
    expect(prof.body.profile).not.toHaveProperty('sex');
    expect((await request(app).get(`/api/applications/${a2}/applicant`).set(auth(e.token))).status).toBe(403);

    const other = await employer();
    expect((await request(app).get(`/api/vacancies/${vacancyId}/applications`).set(auth(other.token))).status).toBe(404);
    expect((await request(app).get(`/api/applications/${a1}`).set(auth(other.token))).status).toBe(404);
    const audited = await h.query(`SELECT 1 FROM audit_logs WHERE action = 'application.applicant_view' AND entity_id = $1`, [a1]);
    expect(audited.rowCount).toBe(1);
  });
});
