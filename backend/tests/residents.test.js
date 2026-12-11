'use strict';
const h = require('./helpers');
const { app, request } = h;

beforeEach(h.resetData);
afterAll(() => h.pool.end());

async function signedInResident(overrides) {
  const { body } = await h.registerResident(overrides);
  const res = await h.login(body.email);
  return { token: res.body.accessToken, id: res.body.user.id, email: body.email };
}

const auth = (token) => ({ Authorization: `Bearer ${token}` });

async function refIds() {
  const q = async (sql) => (await h.query(sql)).rows.map((r) => r.id);
  return {
    barangays: await q('SELECT id FROM barangays ORDER BY id LIMIT 3'),
    levels: await q('SELECT id FROM education_levels ORDER BY rank'),
    skills: await q('SELECT id FROM skills ORDER BY id LIMIT 5'),
    categories: await q('SELECT id FROM job_categories ORDER BY id LIMIT 3'),
  };
}

function fullProfile(ref, overrides = {}) {
  return {
    firstName: 'Maria', middleName: null, lastName: 'Santos', suffix: null,
    birthDate: '1998-04-15', sex: 'female', phone: '09171234567',
    barangayId: ref.barangays[0], streetAddress: 'Purok 3',
    employmentStatus: 'unemployed', educationLevelId: ref.levels[4],
    headline: 'Computer literate, experienced in data entry',
    preferredLocation: 'within_city', expectedSalaryMin: 12000, workArrangement: 'onsite',
    preferredEmploymentTypes: ['full_time'], openToWork: true, shareProfileWithEmployers: true,
    ...overrides,
  };
}

describe('resident own profile', () => {
  test('new resident starts with a low completeness score and hints', async () => {
    const r = await signedInResident();
    const res = await request(app).get('/api/residents/me/profile').set(auth(r.token));
    expect(res.status).toBe(200);
    expect(res.body.profile.first_name).toBe('Test');
    expect(res.body.completeness.percent).toBe(10); // only barangay is set at registration
    expect(res.body.completeness.missing.map((m) => m.key)).toContain('skills');
  });

  test('updates core profile fields, keeps dates as plain strings, syncs phone and display name', async () => {
    const r = await signedInResident();
    const ref = await refIds();
    const res = await request(app).put('/api/residents/me/profile').set(auth(r.token)).send(fullProfile(ref));
    expect(res.status).toBe(200);
    expect(res.body.profile.birth_date).toBe('1998-04-15');
    expect(res.body.profile.expected_salary_min).toBe(12000);
    expect(res.body.profile.phone).toBe('09171234567');
    const u = await h.query('SELECT display_name FROM users WHERE id = $1', [r.id]);
    expect(u.rows[0].display_name).toBe('Maria Santos');
  });

  test('rejects invalid profile data with field-level messages', async () => {
    const r = await signedInResident();
    const ref = await refIds();
    const res = await request(app).put('/api/residents/me/profile').set(auth(r.token))
      .send(fullProfile(ref, { birthDate: '2999-01-01', phone: '12345', employmentStatus: 'astronaut', extra: 'x' }));
    expect(res.status).toBe(400);
    const paths = res.body.error.details.map((d) => d.path);
    expect(paths).toEqual(expect.arrayContaining(['birthDate', 'phone', 'employmentStatus']));
  });

  test('rejects unknown barangay (foreign key) as 422', async () => {
    const r = await signedInResident();
    const ref = await refIds();
    const res = await request(app).put('/api/residents/me/profile').set(auth(r.token)).send(fullProfile(ref, { barangayId: 999999 }));
    expect(res.status).toBe(422);
  });

  test('replaces skills idempotently and rejects duplicates', async () => {
    const r = await signedInResident();
    const ref = await refIds();
    const put = (skills) => request(app).put('/api/residents/me/profile/skills').set(auth(r.token)).send({ skills });
    let res = await put(ref.skills.slice(0, 3).map((skillId) => ({ skillId, proficiency: 2 })));
    expect(res.status).toBe(200);
    expect(res.body.skills).toHaveLength(3);
    res = await put([{ skillId: ref.skills[0], proficiency: 4, yearsExperience: 2 }]);
    expect(res.body.skills).toHaveLength(1);
    expect(res.body.skills[0].proficiency).toBe(4);
    res = await put([{ skillId: ref.skills[0], proficiency: 1 }, { skillId: ref.skills[0], proficiency: 2 }]);
    expect(res.status).toBe(400);
  });

  test('adds, edits and deletes education, experience and certifications', async () => {
    const r = await signedInResident();
    const ref = await refIds();
    const base = '/api/residents/me/profile';

    let res = await request(app).post(`${base}/education`).set(auth(r.token))
      .send({ educationLevelId: ref.levels[3], schoolName: 'Cabadbaran City National High School', yearStarted: 2010, yearEnded: 2016 });
    expect(res.status).toBe(201);
    const eduId = res.body.education[0].id;

    res = await request(app).post(`${base}/experience`).set(auth(r.token))
      .send({ jobTitle: 'Sari-sari store helper', startDate: '2019-01-01', endDate: '2020-12-31' });
    expect(res.status).toBe(201);
    expect(res.body.experience[0].months).toBeGreaterThanOrEqual(23);
    expect(res.body.experienceMonthsTotal).toBeGreaterThanOrEqual(23);

    res = await request(app).post(`${base}/certifications`).set(auth(r.token)).send({ name: 'Computer Systems Servicing NC II' });
    expect(res.status).toBe(201);
    expect(res.body.certifications[0].verification_status).toBe('pending');
    const certId = res.body.certifications[0].id;

    res = await request(app).put(`${base}/education/${eduId}`).set(auth(r.token))
      .send({ educationLevelId: ref.levels[3], schoolName: 'Renamed School', isCompleted: false });
    expect(res.body.education[0].school_name).toBe('Renamed School');

    // A verified certificate goes back to pending when edited.
    await h.query(`UPDATE certifications SET verification_status = 'verified' WHERE id = $1`, [certId]);
    res = await request(app).put(`${base}/certifications/${certId}`).set(auth(r.token)).send({ name: 'CSS NC II' });
    expect(res.body.certifications[0].verification_status).toBe('pending');

    res = await request(app).delete(`${base}/education/${eduId}`).set(auth(r.token));
    expect(res.status).toBe(200);
    expect(res.body.education).toHaveLength(0);
  });

  test('validates experience dates', async () => {
    const r = await signedInResident();
    const res = await request(app).post('/api/residents/me/profile/experience').set(auth(r.token))
      .send({ jobTitle: 'Helper', startDate: '2020-05-01', endDate: '2020-01-01' });
    expect(res.status).toBe(400);
    const current = await request(app).post('/api/residents/me/profile/experience').set(auth(r.token))
      .send({ jobTitle: 'Helper', startDate: '2020-05-01', isCurrent: true, endDate: '2021-01-01' });
    expect(current.status).toBe(400);
  });

  test('cannot modify another resident\'s records', async () => {
    const a = await signedInResident();
    const b = await signedInResident();
    const ref = await refIds();
    const res = await request(app).post('/api/residents/me/profile/education').set(auth(a.token))
      .send({ educationLevelId: ref.levels[1], schoolName: 'School A' });
    const eduId = res.body.education[0].id;
    const attack = await request(app).delete(`/api/residents/me/profile/education/${eduId}`).set(auth(b.token));
    expect(attack.status).toBe(404);
    const still = await h.query('SELECT 1 FROM educational_background WHERE id = $1', [eduId]);
    expect(still.rowCount).toBe(1);
  });

  test('reaches 100% completeness when every section is filled', async () => {
    const r = await signedInResident();
    const ref = await refIds();
    const base = '/api/residents/me/profile';
    await request(app).put(base).set(auth(r.token)).send(fullProfile(ref));
    await request(app).put(`${base}/skills`).set(auth(r.token)).send({ skills: ref.skills.slice(0, 3).map((skillId) => ({ skillId, proficiency: 2 })) });
    await request(app).post(`${base}/education`).set(auth(r.token)).send({ educationLevelId: ref.levels[3], schoolName: 'School' });
    await request(app).post(`${base}/experience`).set(auth(r.token)).send({ jobTitle: 'Helper', startDate: '2020-01-01', isCurrent: true });
    const res = await request(app).put(`${base}/preferred-categories`).set(auth(r.token)).send({ categoryIds: ref.categories.slice(0, 2) });
    expect(res.body.completeness).toEqual({ percent: 100, missing: [] });
  });

  test('non-resident accounts cannot use the resident profile API', async () => {
    const employer = await h.createUserWithRole('employer');
    const res = await request(app).get('/api/residents/me/profile').set(auth(employer.token));
    expect(res.status).toBe(403);
  });
});

describe('staff access to resident records', () => {
  test('PESO officer lists residents city-wide and every record view is audited', async () => {
    const ref = await refIds();
    const r = await signedInResident({ barangayId: ref.barangays[1] });
    const peso = await h.createUserWithRole('peso_officer');

    const list = await request(app).get('/api/residents').set(auth(peso.token));
    expect(list.status).toBe(200);
    expect(list.body.scope).toBe('citywide');
    expect(list.body.total).toBe(1);
    expect(list.body.data[0]).not.toHaveProperty('street_address');

    const view = await request(app).get(`/api/residents/${r.id}`).set(auth(peso.token));
    expect(view.status).toBe(200);
    const log = await h.query(`SELECT 1 FROM audit_logs WHERE action = 'resident.view' AND entity_id = $1`, [r.id]);
    expect(log.rowCount).toBe(1);
  });

  test('barangay personnel only see residents of assigned barangays', async () => {
    const ref = await refIds();
    const inside = await signedInResident({ barangayId: ref.barangays[0], firstName: 'Inside' });
    const outside = await signedInResident({ barangayId: ref.barangays[1], firstName: 'Outside' });
    const staff = await h.createUserWithRole('barangay_staff');
    await h.query('INSERT INTO barangay_staff_assignments (user_id, barangay_id) VALUES ($1, $2)', [staff.user.id, ref.barangays[0]]);

    const list = await request(app).get('/api/residents').set(auth(staff.token));
    expect(list.body.scope).toBe('assigned_barangays');
    expect(list.body.data.map((d) => d.first_name)).toEqual(['Inside']);

    expect((await request(app).get(`/api/residents/${inside.id}`).set(auth(staff.token))).status).toBe(200);
    expect((await request(app).get(`/api/residents/${outside.id}`).set(auth(staff.token))).status).toBe(404);
  });

  test('barangay personnel without assignments see nobody', async () => {
    await signedInResident();
    const staff = await h.createUserWithRole('barangay_staff');
    const list = await request(app).get('/api/residents').set(auth(staff.token));
    expect(list.body.total).toBe(0);
  });

  test('residents and employers cannot list residents', async () => {
    const r = await signedInResident();
    const employer = await h.createUserWithRole('employer');
    expect((await request(app).get('/api/residents').set(auth(r.token))).status).toBe(403);
    expect((await request(app).get(`/api/residents/${r.id}`).set(auth(employer.token))).status).toBe(403);
  });

  test('search and filters work and are injection-safe', async () => {
    const ref = await refIds();
    await signedInResident({ firstName: 'Juan', lastName: 'Dela Cruz', barangayId: ref.barangays[0] });
    await signedInResident({ firstName: 'Ana', lastName: 'Reyes', barangayId: ref.barangays[1], employmentStatus: 'student' });
    const peso = await h.createUserWithRole('peso_officer');
    const get = (qs) => request(app).get(`/api/residents?${qs}`).set(auth(peso.token));
    expect((await get('q=dela')).body.data.map((d) => d.first_name)).toEqual(['Juan']);
    expect((await get('employmentStatus=student')).body.data.map((d) => d.first_name)).toEqual(['Ana']);
    expect((await get(`barangayId=${ref.barangays[1]}`)).body.total).toBe(1);
    expect((await get("q=' OR 1=1 --")).body.total).toBe(0);
    expect((await get('q=%25')).body.total).toBe(0); // literal %, not a wildcard
    expect((await get('pageSize=1&page=2')).body.data).toHaveLength(1);
  });
});
