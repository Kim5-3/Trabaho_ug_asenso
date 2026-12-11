'use strict';
const h = require('./helpers');
const { phDate } = require('../src/utils/dates');
const { app, request } = h;

const auth = (token) => ({ Authorization: `Bearer ${token}` });
beforeEach(h.resetData);
afterAll(() => h.pool.end());

const one = async (sql, params) => (await h.query(sql, params)).rows[0].id;

async function refs() {
  return {
    cat: await one('SELECT id FROM job_categories ORDER BY id LIMIT 1'),
    otherCat: await one('SELECT id FROM job_categories ORDER BY id OFFSET 1 LIMIT 1'),
    skillA: await one('SELECT id FROM skills ORDER BY id LIMIT 1'),
    skillB: await one('SELECT id FROM skills ORDER BY id OFFSET 1 LIMIT 1'),
    b1: await one('SELECT id FROM barangays ORDER BY id LIMIT 1'),
    b2: await one('SELECT id FROM barangays ORDER BY id OFFSET 1 LIMIT 1'),
    shs: await one(`SELECT id FROM education_levels WHERE code = 'senior_high'`),
    college: await one(`SELECT id FROM education_levels WHERE code = 'college_graduate'`),
  };
}

/** Verified business + approved vacancy inserted directly (posting/approval flows are covered in vacancies.test.js). */
async function openVacancy(r, { title = 'Baker', skills = [[r.skillA, true, 2]], minEdu = null, eduMandatory = false, barangay = r.b1, status = 'approved' } = {}) {
  const emp = await h.createUserWithRole('employer');
  const biz = await one(
    `INSERT INTO businesses (owner_user_id, name, business_type, address, barangay_id, verification_status, data_origin)
     VALUES ($1, 'Test Biz', 'other', 'Test St', $2, 'verified', 'test') RETURNING id`, [emp.user.id, r.b1]);
  const v = await one(
    `INSERT INTO job_vacancies (business_id, posted_by, title, description, category_id, min_education_level_id, education_mandatory,
                                employment_type, barangay_id, application_deadline, status, data_origin)
     VALUES ($1, $2, $3, 'Test vacancy', $4, $5, $6, 'full_time', $7, $8, $9, 'test') RETURNING id`,
    [biz, emp.user.id, title, r.cat, minEdu, eduMandatory, barangay, phDate(30), status]);
  for (const [skill, mandatory, prof] of skills) {
    await h.query('INSERT INTO job_vacancy_skills (vacancy_id, skill_id, is_mandatory, min_proficiency) VALUES ($1, $2, $3, $4)', [v, skill, mandatory, prof]);
  }
  return { id: v, employer: emp };
}

async function resident(r, { skills = [], edu = null, barangay = r.b1 } = {}) {
  const { body } = await h.registerResident({ barangayId: barangay });
  const res = await h.login(body.email);
  const id = res.body.user.id;
  if (edu) await h.query('UPDATE resident_profiles SET education_level_id = $2 WHERE user_id = $1', [id, edu]);
  for (const [skill, prof] of skills) {
    await h.query('INSERT INTO resident_skills (resident_id, skill_id, proficiency) VALUES ($1, $2, $3)', [id, skill, prof]);
  }
  return { id, token: res.body.accessToken };
}

describe('resident recommendations', () => {
  test('ranks open vacancies with explanations and stores the run', async () => {
    const r = await refs();
    const good = await openVacancy(r, { title: 'Good fit', skills: [[r.skillA, true, 2]] });
    const weak = await openVacancy(r, { title: 'Weak fit', skills: [[r.skillB, true, 3]], minEdu: r.college, eduMandatory: true, barangay: r.b2 });
    await openVacancy(r, { title: 'Pending one', status: 'pending_approval' });
    const me = await resident(r, { skills: [[r.skillA, 3]], edu: r.shs });

    const res = await request(app).get('/api/matching/me/jobs').set(auth(me.token));
    expect(res.status).toBe(200);
    expect(res.body.weights).toEqual({ skills: 0.4, education: 0.2, experience: 0.15, location: 0.15, preference: 0.1 });
    expect(res.body.openVacancies).toBe(2); // pending vacancy excluded
    const titles = res.body.results.map((x) => x.vacancy.title);
    expect(titles[0]).toBe('Good fit');
    const top = res.body.results[0];
    expect(top.meetsMandatory).toBe(true);
    expect(top.explanation.matchedSkills[0].skillId).toBe(r.skillA);
    expect(top.components.skills).toBe(1);
    const weakRow = res.body.results.find((x) => x.vacancy.id === weak.id);
    if (weakRow) {
      expect(weakRow.meetsMandatory).toBe(false);
      expect(weakRow.explanation.unmetMandatory.length).toBeGreaterThan(0);
    }
    expect(res.body.results.every((x) => x.score >= res.body.minScore)).toBe(true);

    const stored = await h.query('SELECT count(*)::int n FROM matching_results WHERE recommendation_id = $1', [res.body.recommendationId]);
    expect(stored.rows[0].n).toBe(res.body.totalMatches);
    const first = await h.query('SELECT vacancy_id, rank FROM matching_results WHERE recommendation_id = $1 AND rank = 1', [res.body.recommendationId]);
    expect(first.rows[0].vacancy_id).toBe(good.id);
  });

  test('identical consecutive runs are stored once; a profile change makes a new run', async () => {
    const r = await refs();
    await openVacancy(r);
    const me = await resident(r, { skills: [[r.skillA, 1]] });
    const a = await request(app).get('/api/matching/me/jobs').set(auth(me.token));
    const b = await request(app).get('/api/matching/me/jobs').set(auth(me.token));
    expect(b.body.recommendationId).toBe(a.body.recommendationId);
    await h.query('UPDATE resident_skills SET proficiency = 3 WHERE resident_id = $1', [me.id]);
    const c = await request(app).get('/api/matching/me/jobs').set(auth(me.token));
    expect(c.body.recommendationId).not.toBe(a.body.recommendationId);
    expect(c.body.results[0].score).toBeGreaterThan(a.body.results[0].score);
  });

  test('vacancies already applied to are excluded; empty profile gets improvement hints', async () => {
    const r = await refs();
    const v = await openVacancy(r);
    const me = await resident(r);
    let res = await request(app).get('/api/matching/me/jobs').set(auth(me.token));
    expect(res.body.hints.join(' ')).toMatch(/Add your skills/);
    await request(app).post(`/api/vacancies/${v.id}/apply`).set(auth(me.token)).send({});
    res = await request(app).get('/api/matching/me/jobs').set(auth(me.token));
    expect(res.body.openVacancies).toBe(0);
    expect(res.body.results).toEqual([]);
  });

  test('single-vacancy explanation; 404 for non-public vacancies', async () => {
    const r = await refs();
    const v = await openVacancy(r);
    const hidden = await openVacancy(r, { status: 'draft' });
    const me = await resident(r, { skills: [[r.skillA, 1]] });
    const res = await request(app).get(`/api/matching/me/jobs/${v.id}`).set(auth(me.token));
    expect(res.status).toBe(200);
    expect(res.body.explanation.partialSkills).toHaveLength(1);
    expect(res.body.meetsMandatory).toBe(false);
    expect((await request(app).get(`/api/matching/me/jobs/${hidden.id}`).set(auth(me.token))).status).toBe(404);
  });

  test('only residents can get recommendations', async () => {
    const emp = await h.createUserWithRole('employer');
    expect((await request(app).get('/api/matching/me/jobs').set(auth(emp.token))).status).toBe(403);
    expect((await request(app).get('/api/matching/me/jobs')).status).toBe(401);
  });
});

describe('matching residents for a vacancy (staff)', () => {
  test('PESO sees open-to-work residents ranked, minimal fields, audit-logged', async () => {
    const r = await refs();
    const v = await openVacancy(r);
    const strong = await resident(r, { skills: [[r.skillA, 3]], edu: r.shs });
    const closed = await resident(r, { skills: [[r.skillA, 3]] });
    await h.query('UPDATE resident_profiles SET open_to_work = false WHERE user_id = $1', [closed.id]);
    const peso = await h.createUserWithRole('peso_officer');

    const res = await request(app).get(`/api/matching/vacancies/${v.id}/candidates`).set(auth(peso.token));
    expect(res.status).toBe(200);
    const ids = res.body.data.map((x) => x.resident_id);
    expect(ids).toContain(strong.id);
    expect(ids).not.toContain(closed.id);
    const row = res.body.data[0];
    for (const hidden of ['birth_date', 'sex', 'street_address', 'email', 'phone']) expect(row).not.toHaveProperty(hidden);
    const logged = await h.query(`SELECT details FROM audit_logs WHERE action = 'matching.candidates_view' AND entity_id = $1`, [v.id]);
    expect(logged.rows).toHaveLength(1);
  });

  test('barangay staff see only residents of assigned barangays; unassigned see none', async () => {
    const r = await refs();
    const v = await openVacancy(r);
    const inB1 = await resident(r, { skills: [[r.skillA, 3]], barangay: r.b1 });
    const inB2 = await resident(r, { skills: [[r.skillA, 3]], barangay: r.b2 });
    const staff = await h.createUserWithRole('barangay_staff');
    let res = await request(app).get(`/api/matching/vacancies/${v.id}/candidates`).set(auth(staff.token));
    expect(res.status).toBe(200);
    expect(res.body.data).toEqual([]);
    await h.query('INSERT INTO barangay_staff_assignments (user_id, barangay_id) VALUES ($1, $2)', [staff.user.id, r.b2]);
    res = await request(app).get(`/api/matching/vacancies/${v.id}/candidates`).set(auth(staff.token));
    const ids = res.body.data.map((x) => x.resident_id);
    expect(ids).toContain(inB2.id);
    expect(ids).not.toContain(inB1.id);
  });

  test('employers and residents cannot list candidates; non-open vacancy is 404', async () => {
    const r = await refs();
    const v = await openVacancy(r);
    const draft = await openVacancy(r, { status: 'draft' });
    const me = await resident(r);
    expect((await request(app).get(`/api/matching/vacancies/${v.id}/candidates`).set(auth(v.employer.token))).status).toBe(403);
    expect((await request(app).get(`/api/matching/vacancies/${v.id}/candidates`).set(auth(me.token))).status).toBe(403);
    const peso = await h.createUserWithRole('peso_officer');
    expect((await request(app).get(`/api/matching/vacancies/${draft.id}/candidates`).set(auth(peso.token))).status).toBe(404);
  });
});

describe('matching settings', () => {
  const newWeights = { skills: 0.5, education: 0.15, experience: 0.15, location: 0.1, preference: 0.1 };

  test('super admin updates weights (audited) and they take effect', async () => {
    const admin = await h.createUserWithRole('super_admin');
    const res = await request(app).put('/api/matching/settings').set(auth(admin.token)).send({ weights: newWeights, minScore: 0.2 });
    expect(res.status).toBe(200);
    expect(res.body.weights).toEqual(newWeights);
    expect(res.body.minScore).toBe(0.2);
    const logged = await h.query(`SELECT details FROM audit_logs WHERE action = 'matching.settings_update'`);
    expect(logged.rows[0].details.before.weights.skills).toBe(0.4);
    expect(logged.rows[0].details.after.weights.skills).toBe(0.5);

    const r = await refs();
    await openVacancy(r);
    const me = await resident(r);
    const rec = await request(app).get('/api/matching/me/jobs').set(auth(me.token));
    expect(rec.body.weights).toEqual(newWeights);
  });

  test('rejects weights that do not sum to 1; PESO cannot configure', async () => {
    const admin = await h.createUserWithRole('super_admin');
    const bad = await request(app).put('/api/matching/settings').set(auth(admin.token)).send({ weights: { ...newWeights, skills: 0.9 }, minScore: 0.3 });
    expect(bad.status).toBe(400);
    const peso = await h.createUserWithRole('peso_officer');
    expect((await request(app).put('/api/matching/settings').set(auth(peso.token)).send({ weights: newWeights, minScore: 0.3 })).status).toBe(403);
    expect((await request(app).get('/api/matching/settings').set(auth(peso.token))).body.weights.skills).toBe(0.4);
  });
});
