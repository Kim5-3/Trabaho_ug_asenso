'use strict';
const h = require('./helpers');
const { app, request } = h;
const { phDate } = require('../src/utils/dates');
const { toCsv } = require('../src/services/report.service');

const auth = (token) => ({ Authorization: `Bearer ${token}` });
beforeEach(h.resetData);
afterAll(() => h.pool.end());

const one = async (sql, params) => (await h.query(sql, params)).rows[0].id;
async function resident(barangayId, firstName = 'Test', lastName = 'Resident') {
  const { body } = await h.registerResident({ barangayId, firstName, lastName });
  return (await h.query('SELECT id FROM users WHERE email = $1', [body.email])).rows[0].id;
}

/** Live employer with one vacancy (3 openings) in b1; a live resident in b1 hired with a referral; a demo resident in b2 also hired. */
async function fixture() {
  const [b1, b2] = (await h.query('SELECT id FROM barangays ORDER BY id LIMIT 2')).rows.map((r) => r.id);
  const live = await resident(b1, 'Ana', '=HYPERLINK("x")');
  const demo = await resident(b2, 'Demo', 'Person');
  await h.query(`UPDATE users SET data_origin = 'demo' WHERE id = $1`, [demo]);
  const other = await resident(b2, 'Ben', 'Cruz');

  const employer = await h.createUserWithRole('employer');
  const peso = await h.createUserWithRole('peso_officer');
  const cat = await one('SELECT id FROM job_categories ORDER BY id LIMIT 1');
  const biz = await one(`INSERT INTO businesses (owner_user_id, name, business_type, address, barangay_id, verification_status, data_origin)
    VALUES ($1, 'Acme, Inc.', 'other', 'Test St', $2, 'verified', 'live') RETURNING id`, [employer.user.id, b1]);
  const v = await one(`INSERT INTO job_vacancies (business_id, posted_by, title, description, category_id, employment_type, openings,
      application_deadline, status, published_at, data_origin)
    VALUES ($1, $2, 'Cashier', 'Test', $3, 'full_time', 3, $4, 'approved', now(), 'live') RETURNING id`, [biz, employer.user.id, cat, phDate(10)]);

  const ref = await one(`INSERT INTO referrals (resident_id, referred_by, referral_type, vacancy_id, status, reason, reference_no, closed_at)
    VALUES ($1, $2, 'job', $3, 'closed_success', 'Test', 'TESTREF001', now()) RETURNING id`, [live, peso.user.id, v]);
  await h.query(`INSERT INTO referrals (resident_id, referred_by, referral_type, vacancy_id, status, reason, reference_no)
    VALUES ($1, $2, 'job', $3, 'open', 'Test', 'TESTREF002')`, [demo, peso.user.id, v]);
  await h.query(`INSERT INTO referrals (resident_id, referred_by, referral_type, vacancy_id, status, reason, reference_no)
    VALUES ($1, $2, 'job', $3, 'open', 'Test', 'TESTREF003')`, [other, peso.user.id, v]);

  for (const rid of [live, demo]) {
    const a = await one(`INSERT INTO job_applications (vacancy_id, resident_id, status) VALUES ($1, $2, 'hired') RETURNING id`, [v, rid]);
    await h.query(`INSERT INTO application_status_history (application_type, application_id, from_status, to_status) VALUES ('job', $1, 'interview', 'hired')`, [a]);
    await h.query(`INSERT INTO employment_outcomes (resident_id, outcome_type, job_application_id, business_id, position_title, reported_by,
        review_status, confirmed_at, referral_id)
      VALUES ($1, 'hired', $2, $3, 'Cashier', $4, 'confirmed', now(), $5)`, [rid, a, biz, employer.user.id, rid === live ? ref : null]);
  }
  return { b1, b2, peso };
}

describe('reports', () => {
  test('only reports.export holders; catalog lists every report', async () => {
    const { body } = await h.registerResident();
    const res = await h.login(body.email);
    expect((await request(app).get('/api/reports').set(auth(res.body.accessToken))).status).toBe(403);
    const staff = await h.createUserWithRole('barangay_staff');
    expect((await request(app).get('/api/reports/outcomes').set(auth(staff.token))).status).toBe(403);
    expect((await request(app).get('/api/reports')).status).toBe(401);
    const peso = await h.createUserWithRole('peso_officer');
    const cat = await request(app).get('/api/reports').set(auth(peso.token));
    expect(cat.body.data.map((x) => x.type)).toEqual(['summary', 'outcomes', 'referrals', 'vacancies', 'skills_demand']);
    expect(cat.body.data.find((x) => x.type === 'outcomes').personalData).toBe(true);
    expect((await request(app).get('/api/reports/nope').set(auth(peso.token))).status).toBe(400);
    expect((await request(app).get(`/api/reports/summary?from=${phDate(0)}&to=${phDate(-1)}`).set(auth(peso.token))).status).toBe(400);
  });

  test('outcomes and referrals: live residents only, name + barangay but no contact details; audited', async () => {
    const { b2, peso } = await fixture();
    const out = await request(app).get('/api/reports/outcomes').set(auth(peso.token));
    expect(out.status).toBe(200);
    expect(out.body.rows).toHaveLength(1); // the demo resident's outcome is excluded
    const row = Object.fromEntries(out.body.columns.map((c, i) => [c, out.body.rows[0][i]]));
    expect(row).toMatchObject({ Outcome: 'Hired', 'Job / business': 'Cashier', Employer: 'Acme, Inc.', 'Referral slip': 'TESTREF001', 'Reported by': 'Employer' });
    expect(row.Resident).toContain('Ana');
    expect(out.body.generatedBy).toBe('Test peso_officer');
    expect(out.body.note).toMatch(/RA 10173/);
    expect(JSON.stringify(out.body)).not.toMatch(/@example\.test|birth|contact_number/);

    const refs = await request(app).get('/api/reports/referrals').set(auth(peso.token));
    expect(refs.body.rows.map((r) => r[1]).sort()).toEqual(['TESTREF001', 'TESTREF003']);
    const narrowed = await request(app).get(`/api/reports/referrals?barangayId=${b2}`).set(auth(peso.token));
    expect(narrowed.body.rows.map((r) => r[1])).toEqual(['TESTREF003']);
    expect(narrowed.body.barangay).toBeTruthy();

    const logs = await h.query(`SELECT entity_id, details FROM audit_logs WHERE action = 'report.generate' ORDER BY created_at`);
    expect(logs.rows.map((r) => r.entity_id)).toEqual(['outcomes', 'referrals', 'referrals']);
    expect(logs.rows[0].details).toMatchObject({ format: 'json', rows: 1 });
  });

  test('outside the period nothing is listed', async () => {
    const { peso } = await fixture();
    const old = await request(app).get('/api/reports/outcomes?from=2026-01-01&to=2026-01-31').set(auth(peso.token));
    expect(old.status).toBe(200);
    expect(old.body.rows).toHaveLength(0);
  });

  test('vacancies by employer counts live applications and hires only; summary matches analytics', async () => {
    const { peso } = await fixture();
    const vac = await request(app).get('/api/reports/vacancies').set(auth(peso.token));
    expect(vac.body.rows).toEqual([['Acme, Inc.', expect.any(String), 1, 3, 1, 1]]);
    const sum = await request(app).get('/api/reports/summary').set(auth(peso.token));
    const an = await request(app).get('/api/analytics/overview').set(auth(peso.token));
    const val = (m) => sum.body.rows.find((r) => r[1] === m)[2];
    expect(val('Open vacancies (now)')).toBe(an.body.jobs.openVacancies);
    const reg = an.body.residents.registered;
    expect(val('Registered residents (live records)')).toBe(reg === null ? 'fewer than 5 (hidden)' : reg);
    expect(sum.body.period).toEqual({ from: phDate(-29), to: phDate(0) });
    const skills = await request(app).get('/api/reports/skills_demand').set(auth(peso.token));
    expect(skills.status).toBe(200);
    expect(skills.body.period).toBeNull();
  });

  test('CSV download: headers, BOM, quoting and formula-injection guard', async () => {
    const { peso } = await fixture();
    const res = await request(app).get('/api/reports/outcomes?format=csv').set(auth(peso.token));
    expect(res.status).toBe(200);
    expect(res.headers['content-type']).toBe('text/csv; charset=utf-8');
    expect(res.headers['content-disposition']).toBe(`attachment; filename="outcomes_${phDate(-29)}_to_${phDate(0)}.csv"`);
    expect(res.text.charCodeAt(0)).toBe(0xfeff);
    expect(res.text).toContain('"Acme, Inc."');
    expect(res.text).toContain('"Ana =HYPERLINK(""x"")"'); // quotes doubled; starts with "Ana", so no guard needed
    const logs = await h.query(`SELECT details FROM audit_logs WHERE action = 'report.generate'`);
    expect(logs.rows[0].details.format).toBe('csv');

    const html = await request(app).get('/api/reports/outcomes?format=html').set(auth(peso.token));
    expect(html.headers['content-type']).toBe('text/html; charset=utf-8');
    expect(html.text).toContain('Ana =HYPERLINK(&quot;x&quot;)'); // escaped, never raw markup
    expect(html.text).toContain('<td>Acme, Inc.</td>');
    expect(html.text).not.toMatch(/<script/);
    expect((await h.query(`SELECT count(*)::int n FROM audit_logs WHERE action = 'report.generate' AND details->>'format' = 'html'`)).rows[0].n).toBe(1);

    const csv = toCsv({ title: 'T', period: null, generatedAt: 'now', note: 'n', columns: ['a', 'b'], rows: [['=1+1', '-2'], ['@x', 'plain']] });
    expect(csv).toContain("'=1+1,'-2");
    expect(csv).toContain("'@x,plain");
  });
});
