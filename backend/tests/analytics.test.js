'use strict';
const h = require('./helpers');
const { app, request } = h;
const { phDate } = require('../src/utils/dates');

const auth = (token) => ({ Authorization: `Bearer ${token}` });
beforeEach(h.resetData);
afterAll(() => h.pool.end());

const one = async (sql, params) => (await h.query(sql, params)).rows[0].id;
async function resident(barangayId) {
  const { body } = await h.registerResident({ barangayId });
  return (await h.query('SELECT id FROM users WHERE email = $1', [body.email])).rows[0].id;
}

/** 6 live residents in b1, 2 in b2, 1 demo resident in b1; one open live vacancy (+1 demo); 5 applications, 1 hire. */
async function fixture() {
  const [b1, b2] = (await h.query('SELECT id FROM barangays ORDER BY id LIMIT 2')).rows.map((r) => r.id);
  const r1 = [];
  for (let i = 0; i < 6; i += 1) r1.push(await resident(b1));
  const r2 = [await resident(b2), await resident(b2)];
  const demo = await resident(b1);
  await h.query(`UPDATE users SET data_origin = 'demo' WHERE id = $1`, [demo]);

  const employer = await h.createUserWithRole('employer');
  const cat = await one('SELECT id FROM job_categories ORDER BY id LIMIT 1');
  const biz = await one(`INSERT INTO businesses (owner_user_id, name, business_type, address, barangay_id, verification_status, data_origin)
    VALUES ($1, 'Test Biz', 'other', 'Test St', $2, 'verified', 'live') RETURNING id`, [employer.user.id, b1]);
  const vac = async (origin) => one(`INSERT INTO job_vacancies (business_id, posted_by, title, description, category_id, employment_type, openings,
      application_deadline, status, published_at, data_origin)
    VALUES ($1, $2, 'Test Job', 'Test', $3, 'full_time', 3, $4, 'approved', now(), $5) RETURNING id`, [biz, employer.user.id, cat, phDate(10), origin]);
  const v = await vac('live');
  await vac('demo');

  const apps = [];
  for (const rid of r1.slice(0, 5)) {
    apps.push(await one('INSERT INTO job_applications (vacancy_id, resident_id) VALUES ($1, $2) RETURNING id', [v, rid]));
  }
  await h.query('INSERT INTO job_applications (vacancy_id, resident_id) VALUES ($1, $2)', [v, demo]); // excluded: demo resident
  await h.query(`UPDATE job_applications SET submitted_at = now() - interval '60 days' WHERE id = $1`, [apps[4]]);
  await h.query(`UPDATE job_applications SET status = 'hired' WHERE id = $1`, [apps[0]]);
  await h.query(`INSERT INTO application_status_history (application_type, application_id, from_status, to_status) VALUES ('job', $1, 'interview', 'hired')`, [apps[0]]);
  await h.query(`INSERT INTO employment_outcomes (resident_id, outcome_type, job_application_id, reported_by, review_status, confirmed_at)
    VALUES ($1, 'hired', $2, $3, 'confirmed', now())`, [r1[0], apps[0], employer.user.id]);
  return { b1, b2, r1, r2 };
}

describe('analytics overview', () => {
  test('PESO city-wide: live records only, exact totals, period filter, small breakdown cells hidden', async () => {
    await fixture();
    const peso = await h.createUserWithRole('peso_officer');
    const res = await request(app).get('/api/analytics/overview').set(auth(peso.token));
    expect(res.status).toBe(200);
    expect(res.body.scope).toBe('citywide');
    expect(res.body.residents).toMatchObject({ registered: 8, jobseekers: 8, newInPeriod: 8, excludedNonLive: 1 });
    expect(res.body.residents.byEmploymentStatus.find((x) => x.key === 'unemployed').count).toBe(8);
    expect(res.body.jobs).toMatchObject({ openVacancies: 1, openings: 3, verifiedEmployers: 1, vacanciesPublished: 1, applications: 4, hiresReported: 1 });
    expect(res.body.outcomes.confirmedByType.find((x) => x.key === 'hired').count).toBeNull(); // 1 < 5 in a breakdown
    expect(res.body.outcomes.confirmedTotal).toBe(1);
    expect(res.body.referrals).toMatchObject({ created: 0, successRate: null });

    const wide = await request(app).get(`/api/analytics/overview?from=${phDate(-90)}&to=${phDate(0)}`).set(auth(peso.token));
    expect(wide.body.jobs.applications).toBe(5);
    expect((await request(app).get(`/api/analytics/overview?from=${phDate(0)}&to=${phDate(-1)}`).set(auth(peso.token))).status).toBe(400);
    expect((await request(app).get(`/api/analytics/overview?from=2020-01-01&to=${phDate(0)}`).set(auth(peso.token))).status).toBe(400);

    const narrow = await request(app).get(`/api/analytics/overview?barangayId=${(await h.query('SELECT id FROM barangays ORDER BY id LIMIT 1 OFFSET 1')).rows[0].id}`)
      .set(auth(peso.token));
    expect(narrow.body.scope).toBe('barangays');
    expect(narrow.body.residents.registered).toBeNull(); // 2 residents: suppressed when narrowed
    expect(narrow.body.jobs.hiresReported).toBe(0);
  });

  test('barangay staff see only assigned barangays, with small counts hidden; residents are refused', async () => {
    const { b1, b2, r1 } = await fixture();
    const staff = await h.createUserWithRole('barangay_staff');
    const none = await request(app).get('/api/analytics/overview').set(auth(staff.token));
    expect(none.body.note).toMatch(/no assigned barangays/);
    await h.query('INSERT INTO barangay_staff_assignments (user_id, barangay_id) VALUES ($1, $2)', [staff.user.id, b1]);
    const mine = await request(app).get('/api/analytics/overview').set(auth(staff.token));
    expect(mine.body.residents.registered).toBe(6);
    expect(mine.body.jobs.applications).toBeNull(); // 4 is below the threshold of 5
    expect(mine.body.jobs.openVacancies).toBe(1); // listings are not about residents: never hidden
    expect((await request(app).get(`/api/analytics/overview?barangayId=${b2}`).set(auth(staff.token))).status).toBe(403);
    const { body } = await h.registerResident();
    const login = await h.login(body.email);
    expect((await request(app).get('/api/analytics/overview').set(auth(login.body.accessToken))).status).toBe(403);
    expect(r1).toHaveLength(6);
  });
});

describe('analytics trends', () => {
  test('monthly series ending this month; live data only', async () => {
    await fixture();
    const peso = await h.createUserWithRole('peso_officer');
    const t = await request(app).get('/api/analytics/trends?months=6').set(auth(peso.token));
    expect(t.status).toBe(200);
    expect(t.body.months).toHaveLength(6);
    expect(t.body.months[5]).toBe(phDate(0).slice(0, 7));
    const sum = (k) => t.body.series[k].reduce((a, n) => a + (n ?? 0), 0);
    expect(sum('applications')).toBe(5);
    expect(sum('registrations')).toBe(8);
    expect(sum('hires')).toBe(1);
    expect(sum('confirmed_outcomes')).toBe(1);
    expect(sum('vacancies_published')).toBe(1);
    expect((await request(app).get('/api/analytics/trends?months=99').set(auth(peso.token))).status).toBe(400);
  });
});
