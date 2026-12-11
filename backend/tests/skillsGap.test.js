'use strict';
const h = require('./helpers');
const { phDate } = require('../src/utils/dates');
const { app, request } = h;

const auth = (token) => ({ Authorization: `Bearer ${token}` });
beforeEach(h.resetData);
afterAll(() => h.pool.end());

const one = async (sql, params) => (await h.query(sql, params)).rows[0].id;
const ids = async (sql, n) => (await h.query(`${sql} LIMIT ${n}`)).rows.map((r) => r.id);

let employer, business;
async function setup() {
  const [catA, catB] = await ids('SELECT id FROM job_categories ORDER BY id', 2);
  const [s1, s2, s3] = await ids('SELECT id FROM skills ORDER BY id', 3);
  const [b1, b2] = await ids('SELECT id FROM barangays ORDER BY id', 2);
  employer = await h.createUserWithRole('employer');
  business = await one(`INSERT INTO businesses (owner_user_id, name, business_type, address, barangay_id, verification_status, data_origin)
    VALUES ($1, 'Test Biz', 'other', 'Test St', $2, 'verified', 'test') RETURNING id`, [employer.user.id, b1]);
  return { catA, catB, s1, s2, s3, b1, b2 };
}

/** skills: [[skillId, mandatory, level]] */
async function vacancy({ cat, skills, openings = 1, status = 'approved', title = 'Job' }) {
  const v = await one(`INSERT INTO job_vacancies (business_id, posted_by, title, description, category_id, employment_type,
      openings, application_deadline, status, data_origin) VALUES ($1, $2, $3, 'Test', $4, 'full_time', $5, $6, $7, 'test') RETURNING id`,
    [business, employer.user.id, title, cat, openings, phDate(30), status]);
  for (const [sid, mand, lvl] of skills) {
    await h.query('INSERT INTO job_vacancy_skills (vacancy_id, skill_id, is_mandatory, min_proficiency) VALUES ($1, $2, $3, $4)', [v, sid, mand, lvl]);
  }
  return v;
}

async function resident({ barangay, skills = [], cats = [] }) {
  const { body } = await h.registerResident({ barangayId: barangay });
  const res = await h.login(body.email);
  const id = res.body.user.id;
  for (const [sid, lvl] of skills) await h.query('INSERT INTO resident_skills (resident_id, skill_id, proficiency) VALUES ($1, $2, $3)', [id, sid, lvl]);
  for (const c of cats) await h.query('INSERT INTO resident_preferred_categories (resident_id, category_id) VALUES ($1, $2)', [id, c]);
  return { id, token: res.body.accessToken };
}

async function trainingProgramme(skillId, { status = 'approved', providerStatus = 'verified', title = 'Test course' } = {}) {
  const provUser = await h.createUserWithRole('training_provider');
  const prov = await one(`INSERT INTO training_providers (owner_user_id, name, provider_type, address, verification_status, data_origin)
    VALUES ($1, 'Test Provider', 'other', 'Test St', $2, 'test') RETURNING id`, [provUser.user.id, providerStatus]);
  const cat = await one(`SELECT id FROM program_categories WHERE domain = 'training' ORDER BY id LIMIT 1`);
  const p = await one(`INSERT INTO training_programs (provider_id, created_by, title, description, category_id, slots, application_deadline, status, data_origin)
    VALUES ($1, $2, $3, 'Test', $4, 20, $5, $6, 'test') RETURNING id`, [prov, provUser.user.id, title, cat, phDate(20), status]);
  await h.query('INSERT INTO training_program_skills (program_id, skill_id) VALUES ($1, $2)', [p, skillId]);
  return p;
}

describe('resident skills gap', () => {
  test('ranks skills by vacancies unlocked, then demand; counts ready vacancies; strengths listed', async () => {
    const r = await setup();
    // v1: only blocker is s2 (mandatory) → s2 unlocks v1. v2: blocked by s2 and s3 → no single unlock. v3: ready.
    await vacancy({ cat: r.catA, skills: [[r.s1, true, 2], [r.s2, true, 2]], openings: 3 });
    await vacancy({ cat: r.catA, skills: [[r.s2, true, 3], [r.s3, true, 1]] });
    await vacancy({ cat: r.catA, skills: [[r.s1, true, 1]] });
    await vacancy({ cat: r.catB, skills: [[r.s3, false, 1]] }); // outside interests
    const me = await resident({ barangay: r.b1, skills: [[r.s1, 3], [r.s2, 1]], cats: [r.catA] });

    const res = await request(app).get('/api/skills-gap/me').set(auth(me.token));
    expect(res.status).toBe(200);
    expect(res.body.basis).toBe('interests');
    expect(res.body.targetCount).toBe(3);
    expect(res.body.readyCount).toBe(1);
    const [first, second] = res.body.skills;
    expect(first).toMatchObject({ skillId: r.s2, unlocks: 1, demandCount: 2, mandatoryCount: 2, currentLevel: 1, suggestedLevel: 3, openings: 4 });
    expect(second).toMatchObject({ skillId: r.s3, unlocks: 0, demandCount: 1, currentLevel: null });
    expect(res.body.strengths[0]).toMatchObject({ skillId: r.s1, demandCount: 2 });
    expect(res.body.trainingProgrammesOpen).toBe(false);
    expect(res.body.skills[0].training).toEqual([]);
  });

  test('suggests only approved, open programmes of verified providers', async () => {
    const r = await setup();
    await vacancy({ cat: r.catA, skills: [[r.s2, true, 2]] });
    await trainingProgramme(r.s2, { title: 'Good course' });
    await trainingProgramme(r.s2, { title: 'Draft course', status: 'draft' });
    await trainingProgramme(r.s2, { title: 'Unverified provider course', providerStatus: 'pending' });
    const me = await resident({ barangay: r.b1, cats: [r.catA] });
    const res = await request(app).get('/api/skills-gap/me').set(auth(me.token));
    expect(res.body.skills[0].training.map((t) => t.title)).toEqual(['Good course']);
    expect(res.body.trainingProgrammesOpen).toBe(true);
  });

  test('no interests → all open vacancies; single-vacancy mode; non-public vacancy 404', async () => {
    const r = await setup();
    const v = await vacancy({ cat: r.catB, skills: [[r.s3, true, 2]] });
    const draft = await vacancy({ cat: r.catB, skills: [[r.s3, true, 2]], status: 'draft' });
    const me = await resident({ barangay: r.b1 });
    let res = await request(app).get('/api/skills-gap/me').set(auth(me.token));
    expect(res.body.basis).toBe('all_open');
    expect(res.body.targetCount).toBe(1);
    expect(res.body.hints.length).toBeGreaterThan(0);
    res = await request(app).get(`/api/skills-gap/me?vacancyId=${v}`).set(auth(me.token));
    expect(res.body).toMatchObject({ basis: 'vacancy', targetCount: 1 });
    expect(res.body.vacancy.id).toBe(v);
    expect(res.body.skills[0]).toMatchObject({ skillId: r.s3, unlocks: 1 });
    expect((await request(app).get(`/api/skills-gap/me?vacancyId=${draft}`).set(auth(me.token))).status).toBe(404);
  });

  test('only residents', async () => {
    const peso = await h.createUserWithRole('peso_officer');
    expect((await request(app).get('/api/skills-gap/me').set(auth(peso.token))).status).toBe(403);
  });
});

describe('staff skills gap overview', () => {
  test('demand vs qualified supply with small-count suppression', async () => {
    const r = await setup();
    await vacancy({ cat: r.catA, skills: [[r.s1, true, 2]], openings: 10 });
    await vacancy({ cat: r.catA, skills: [[r.s1, false, 3], [r.s2, true, 1]], openings: 2 });
    await vacancy({ cat: r.catA, skills: [[r.s3, true, 1]], status: 'draft' }); // not demand
    for (let i = 0; i < 5; i++) await resident({ barangay: r.b1, skills: [[r.s2, 2]] }); // 5 qualified for s2
    await resident({ barangay: r.b1, skills: [[r.s1, 2]] });                              // 1 qualified for s1 → suppressed
    await resident({ barangay: r.b1, skills: [[r.s1, 1]] });                              // below min level 2
    const peso = await h.createUserWithRole('peso_officer');

    const res = await request(app).get('/api/skills-gap/overview').set(auth(peso.token));
    expect(res.status).toBe(200);
    expect(res.body).toMatchObject({ barangays: 'all', threshold: 5, openVacancies: 2, totalJobseekers: 7 });
    const s1 = res.body.rows.find((x) => x.skillId === r.s1);
    const s2 = res.body.rows.find((x) => x.skillId === r.s2);
    expect(s1).toMatchObject({ vacancies: 2, mandatoryVacancies: 1, openings: 12, minLevel: 2, qualifiedResidents: null, qualifiedSuppressed: true });
    expect(s2).toMatchObject({ vacancies: 1, openings: 2, qualifiedResidents: 5, qualifiedSuppressed: false });
    expect(res.body.rows.find((x) => x.skillId === r.s3)).toBeUndefined();
    expect(res.body.rows[0].skillId).toBe(r.s1); // largest shortage first
    expect(JSON.stringify(res.body)).not.toMatch(/first_name|email|resident_id/);
  });

  test('barangay staff are limited to assigned barangays', async () => {
    const r = await setup();
    await vacancy({ cat: r.catA, skills: [[r.s1, true, 1]] });
    for (let i = 0; i < 5; i++) await resident({ barangay: r.b2, skills: [[r.s1, 2]] });
    const staff = await h.createUserWithRole('barangay_staff');
    let res = await request(app).get('/api/skills-gap/overview').set(auth(staff.token));
    expect(res.body.rows).toEqual([]);
    expect(res.body.note).toMatch(/no assigned barangays/);

    await h.query('INSERT INTO barangay_staff_assignments (user_id, barangay_id) VALUES ($1, $2)', [staff.user.id, r.b1]);
    res = await request(app).get('/api/skills-gap/overview').set(auth(staff.token));
    expect(res.body.barangays).toEqual([r.b1]);
    expect(res.body.rows[0].qualifiedResidents).toBe(0); // the 5 residents live in b2
    expect((await request(app).get(`/api/skills-gap/overview?barangayId=${r.b2}`).set(auth(staff.token))).status).toBe(403);

    const peso = await h.createUserWithRole('peso_officer');
    res = await request(app).get(`/api/skills-gap/overview?barangayId=${r.b2}`).set(auth(peso.token));
    expect(res.body.rows[0].qualifiedResidents).toBe(5);
  });

  test('residents and employers cannot see the overview', async () => {
    const r = await setup();
    const me = await resident({ barangay: r.b1 });
    expect((await request(app).get('/api/skills-gap/overview').set(auth(me.token))).status).toBe(403);
    expect((await request(app).get('/api/skills-gap/overview').set(auth(employer.token))).status).toBe(403);
  });
});
