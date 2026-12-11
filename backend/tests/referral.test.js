'use strict';
const h = require('./helpers');
const { app, request } = h;
const { phDate } = require('../src/utils/dates');

const auth = (token) => ({ Authorization: `Bearer ${token}` });
beforeEach(h.resetData);
afterAll(() => h.pool.end());

const one = async (sql, params) => (await h.query(sql, params)).rows[0].id;

async function resident(barangayId) {
  const { body } = await h.registerResident(barangayId ? { barangayId } : {});
  const login = await h.login(body.email);
  return { token: login.body.accessToken, id: login.body.user.id, email: body.email };
}

/** Open vacancy of a verified business whose owner is an employer member. */
async function openVacancy() {
  const employer = await h.createUserWithRole('employer');
  const brgy = await h.anyBarangayId();
  const cat = await one('SELECT id FROM job_categories ORDER BY id LIMIT 1');
  const biz = await one(
    `INSERT INTO businesses (owner_user_id, name, business_type, address, barangay_id, verification_status, data_origin)
     VALUES ($1, 'Test Biz', 'other', 'Test St', $2, 'verified', 'test') RETURNING id`, [employer.user.id, brgy]);
  await h.query('INSERT INTO employer_members (business_id, user_id, is_owner) VALUES ($1, $2, true)', [biz, employer.user.id]);
  const vac = await one(
    `INSERT INTO job_vacancies (business_id, posted_by, title, description, category_id, employment_type, barangay_id, openings,
        application_deadline, status, published_at, data_origin)
     VALUES ($1, $2, 'Test Cashier', 'Test', $3, 'full_time', $4, 1, $5, 'approved', now(), 'test') RETURNING id`,
    [biz, employer.user.id, cat, brgy, phDate(10)]);
  return { employer, vac, biz };
}

async function openTraining() {
  const provUser = await h.createUserWithRole('training_provider');
  const prov = await one(`INSERT INTO training_providers (owner_user_id, name, provider_type, address, verification_status, data_origin)
    VALUES ($1, 'Test Provider', 'other', 'Test St', 'verified', 'test') RETURNING id`, [provUser.user.id]);
  await h.query('INSERT INTO provider_members (provider_id, user_id, is_owner) VALUES ($1, $2, true)', [prov, provUser.user.id]);
  const cat = await one(`SELECT id FROM program_categories WHERE domain = 'training' ORDER BY id LIMIT 1`);
  const p = await one(`INSERT INTO training_programs (provider_id, created_by, title, description, category_id, slots, application_deadline, status, data_origin)
    VALUES ($1, $2, 'Test Course', 'Test', $3, 20, $4, 'approved', 'test') RETURNING id`, [prov, provUser.user.id, cat, phDate(20)]);
  return { provUser, program: p };
}

async function openLivelihood(officerId) {
  const prov = await one(`INSERT INTO livelihood_providers (name, provider_type, verification_status, data_origin)
    VALUES ('Test Agency', 'other', 'verified', 'test') RETURNING id`);
  const cat = await one(`SELECT id FROM program_categories WHERE domain = 'livelihood' ORDER BY id LIMIT 1`);
  return one(`INSERT INTO livelihood_programs (provider_id, created_by, title, description, category_id, assistance_type, eligibility, status, data_origin)
    VALUES ($1, $2, 'Test Starter Kit', 'Test', $3, 'starter_kit', 'Anyone', 'approved', 'test') RETURNING id`, [prov, officerId, cat]);
}

describe('job referral lifecycle', () => {
  test('refer → slip → public check → resident applies (linked) → hired closes the referral → outcome confirmed', async () => {
    const peso = await h.createUserWithRole('peso_officer');
    const res = await resident();
    const { employer, vac } = await openVacancy();

    const created = await request(app).post('/api/referrals').set(auth(peso.token))
      .send({ residentId: res.id, referralType: 'job', targetId: vac, reason: 'Has cashier experience', slipNote: 'Please interview' });
    expect(created.status).toBe(201);
    expect(created.body).toMatchObject({ status: 'open', target_title: 'Test Cashier', target_org: 'Test Biz' });
    expect(created.body.reference_no).toMatch(/^[A-HJ-NP-Z2-9]{10}$/);
    const id = created.body.id;
    expect((await h.query(`SELECT 1 FROM notifications WHERE user_id = $1 AND type = 'referral_new'`, [res.id])).rowCount).toBe(1);

    // Duplicate active referral.
    const dup = await request(app).post('/api/referrals').set(auth(peso.token)).send({ residentId: res.id, referralType: 'job', targetId: vac, reason: 'Again' });
    expect(dup.status).toBe(409);

    // Resident sees and acknowledges it; slip has name and barangay but no contact details.
    const mine = await request(app).get('/api/referrals/mine').set(auth(res.token));
    expect(mine.body.data.map((r) => r.id)).toEqual([id]);
    const ack = await request(app).post(`/api/referrals/mine/${id}/acknowledge`).set(auth(res.token));
    expect(ack.body.status).toBe('acknowledged');
    const slip = await request(app).get(`/api/referrals/${id}/slip`).set(auth(res.token));
    expect(slip.body).toMatchObject({ resident_name: 'Test Resident', valid: true, slip_note: 'Please interview', referred_by_role: 'peso_officer' });
    expect(JSON.stringify(slip.body)).not.toMatch(/@example\.test|birth|street/);

    // Signed-in check with a dashed code: initials only. Signed out: refused.
    const ref = created.body.reference_no;
    expect((await request(app).get('/api/referrals/verify/' + ref)).status).toBe(401);
    const check = await h.asViewer(`/api/referrals/verify/${ref.slice(0, 5)}-${ref.slice(5).toLowerCase()}`);
    expect(check.status).toBe(200);
    expect(check.body).toMatchObject({ valid: true, holder_initials: 'T. R.', target_title: 'Test Cashier' });
    expect(JSON.stringify(check.body)).not.toMatch(/Resident|example/);
    expect((await h.asViewer('/api/referrals/verify/ABCDEFGHJK')).status).toBe(404);

    // Resident applies → linked, in progress; employer sees the referred flag.
    const appRes = await request(app).post(`/api/vacancies/${vac}/apply`).set(auth(res.token)).send({});
    expect(appRes.status).toBe(201);
    const after = await request(app).get(`/api/referrals/${id}`).set(auth(peso.token));
    expect(after.body).toMatchObject({ status: 'in_progress', application_id: appRes.body.id, application_status: 'submitted', resident_email: res.email });
    const applicants = await request(app).get(`/api/vacancies/${vac}/applications`).set(auth(employer.token));
    expect(applicants.body.data[0].referred).toBe(true);

    // Employer hires → referral closed successfully, outcome pending and linked.
    for (const status of ['under_review', 'shortlisted', 'interview', 'hired']) {
      const r = await request(app).patch(`/api/applications/${appRes.body.id}/status`).set(auth(employer.token)).send({ status });
      expect(r.status).toBe(200);
    }
    const closed = await request(app).get(`/api/referrals/${id}`).set(auth(peso.token));
    expect(closed.body.status).toBe('closed_success');
    expect(closed.body.outcome_notes).toMatch(/Hired/);
    const outcomes = await request(app).get('/api/outcomes?reviewStatus=pending').set(auth(peso.token));
    expect(outcomes.body.data).toHaveLength(1);
    expect(outcomes.body.data[0]).toMatchObject({ outcome_type: 'hired', referral_reference: ref, employer: 'Test Biz', self_reported: false });
    expect(outcomes.body.counts).toEqual({ pending: 1 });
    const confirm = await request(app).post(`/api/outcomes/${outcomes.body.data[0].id}/review`).set(auth(peso.token)).send({ decision: 'confirmed' });
    expect(confirm.body.review_status).toBe('confirmed');
    expect((await request(app).post(`/api/outcomes/${outcomes.body.data[0].id}/review`).set(auth(peso.token)).send({ decision: 'confirmed' })).status).toBe(422);

    const audit = await h.query(`SELECT action FROM audit_logs WHERE entity_id = $1 ORDER BY id`, [id]);
    expect(audit.rows.map((r) => r.action)).toEqual(expect.arrayContaining(['referral.create', 'referral.view']));
    expect((await h.asViewer('/api/referrals/verify/' + ref)).body.valid).toBe(false);
  });

  test('targets must be open; service referral needs a target or a note; resident and other residents are kept out', async () => {
    const peso = await h.createUserWithRole('peso_officer');
    const res = await resident();
    const other = await resident();
    const { vac } = await openVacancy();
    await h.query(`UPDATE job_vacancies SET status = 'closed' WHERE id = $1`, [vac]);
    expect((await request(app).post('/api/referrals').set(auth(peso.token)).send({ residentId: res.id, referralType: 'job', targetId: vac, reason: 'x' })).status).toBe(422);
    expect((await request(app).post('/api/referrals').set(auth(peso.token)).send({ residentId: res.id, referralType: 'service', reason: 'x' })).status).toBe(400);
    const svc = await request(app).post('/api/referrals').set(auth(peso.token))
      .send({ residentId: res.id, referralType: 'service', reason: 'Needs PhilHealth help', slipNote: 'Go to the city social welfare office' });
    expect(svc.status).toBe(201);
    expect((await request(app).get(`/api/referrals/${svc.body.id}/slip`).set(auth(other.token))).status).toBe(404);
    expect((await request(app).get(`/api/referrals/mine/${svc.body.id}`).set(auth(other.token))).status).toBe(404);
    expect((await request(app).get('/api/referrals').set(auth(res.token))).status).toBe(403);
    expect((await request(app).post('/api/referrals').set(auth(res.token)).send({ residentId: res.id, referralType: 'service', reason: 'x', slipNote: 'y' })).status).toBe(403);

    // Closing needs a note; a closed referral is final.
    expect((await request(app).post(`/api/referrals/${svc.body.id}/status`).set(auth(peso.token)).send({ status: 'closed_success' })).status).toBe(400);
    const done = await request(app).post(`/api/referrals/${svc.body.id}/status`).set(auth(peso.token)).send({ status: 'closed_success', note: 'Assisted' });
    expect(done.body).toMatchObject({ status: 'closed_success', outcome_notes: 'Assisted' });
    expect((await request(app).post(`/api/referrals/${svc.body.id}/status`).set(auth(peso.token)).send({ status: 'cancelled', note: 'x' })).status).toBe(422);
  });
});

describe('barangay staff scope', () => {
  test('can refer only residents of assigned barangays; sees own and in-scope referrals; cannot change PESO referrals', async () => {
    const [b1, b2] = (await h.query('SELECT id FROM barangays ORDER BY id LIMIT 2')).rows.map((r) => r.id);
    const staff = await h.createUserWithRole('barangay_staff');
    await h.query('INSERT INTO barangay_staff_assignments (user_id, barangay_id) VALUES ($1, $2)', [staff.user.id, b1]);
    const peso = await h.createUserWithRole('peso_officer');
    const inScope = await resident(b1);
    const outScope = await resident(b2);
    const body = (residentId) => ({ residentId, referralType: 'service', reason: 'Help', slipNote: 'Go to PESO' });

    expect((await request(app).post('/api/referrals').set(auth(staff.token)).send(body(outScope.id))).status).toBe(404);
    const mineRef = await request(app).post('/api/referrals').set(auth(staff.token)).send(body(inScope.id));
    expect(mineRef.status).toBe(201);
    const pesoIn = await request(app).post('/api/referrals').set(auth(peso.token)).send(body(inScope.id));
    const pesoOut = await request(app).post('/api/referrals').set(auth(peso.token)).send(body(outScope.id));

    const list = await request(app).get('/api/referrals').set(auth(staff.token));
    expect(list.body.data.map((r) => r.id).sort()).toEqual([mineRef.body.id, pesoIn.body.id].sort());
    expect(list.body.counts).toEqual({ open: 2 });
    expect((await request(app).get(`/api/referrals/${pesoOut.body.id}`).set(auth(staff.token))).status).toBe(404);
    expect((await request(app).post(`/api/referrals/${pesoIn.body.id}/status`).set(auth(staff.token)).send({ status: 'cancelled', note: 'x' })).status).toBe(404);
    const own = await request(app).post(`/api/referrals/${mineRef.body.id}/status`).set(auth(staff.token)).send({ status: 'cancelled', note: 'Duplicate' });
    expect(own.body.status).toBe('cancelled');
    expect((await request(app).get('/api/referrals?mine=true&active=false').set(auth(staff.token))).body.data.map((r) => r.id)).toEqual([mineRef.body.id]);
    expect((await request(app).get('/api/outcomes').set(auth(staff.token))).status).toBe(403);
  });
});

describe('training and livelihood referrals', () => {
  test('training completion and livelihood withdrawal close linked referrals', async () => {
    const peso = await h.createUserWithRole('peso_officer');
    const res = await resident();
    const { provUser, program } = await openTraining();
    const lp = await openLivelihood(peso.user.id);
    const tRef = await request(app).post('/api/referrals').set(auth(peso.token)).send({ residentId: res.id, referralType: 'training', targetId: program, reason: 'Skills gap' });
    const lRef = await request(app).post('/api/referrals').set(auth(peso.token)).send({ residentId: res.id, referralType: 'livelihood', targetId: lp, reason: 'Wants a sari-sari store' });
    expect([tRef.status, lRef.status]).toEqual([201, 201]);

    const enr = await request(app).post(`/api/training-programs/${program}/enroll`).set(auth(res.token)).send({});
    expect(enr.status).toBe(201);
    for (const status of ['accepted', 'enrolled', 'completed']) {
      expect((await request(app).patch(`/api/enrollments/${enr.body.id}/status`).set(auth(provUser.token)).send({ status })).status).toBe(200);
    }
    const t = await request(app).get(`/api/referrals/${tRef.body.id}`).set(auth(peso.token));
    expect(t.body.status).toBe('closed_success');
    const tOutcome = await h.query(`SELECT referral_id, review_status FROM employment_outcomes WHERE outcome_type = 'training_completed'`);
    expect(tOutcome.rows[0]).toEqual({ referral_id: tRef.body.id, review_status: 'pending' });

    const la = await request(app).post(`/api/livelihood/programs/${lp}/apply`).set(auth(res.token)).send({});
    expect(la.status).toBe(201);
    expect((await request(app).get(`/api/referrals/${lRef.body.id}`).set(auth(peso.token))).body.status).toBe('in_progress');
    await request(app).post(`/api/livelihood/applications/${la.body.id}/withdraw`).set(auth(res.token));
    const l = await request(app).get(`/api/referrals/${lRef.body.id}`).set(auth(peso.token));
    expect(l.body.status).toBe('closed_unsuccessful');
    // Already applied → cannot refer again to the same programme.
    expect((await request(app).post('/api/referrals').set(auth(peso.token)).send({ residentId: res.id, referralType: 'training', targetId: program, reason: 'x' })).status).toBe(409);
  });
});

describe('outcomes', () => {
  test('resident self-report → PESO notified → rejection needs a note → resident notified; PESO-recorded outcome closes a referral', async () => {
    const peso = await h.createUserWithRole('peso_officer');
    const res = await resident();
    expect((await request(app).post('/api/outcomes/mine').set(auth(res.token)).send({ outcomeType: 'hired' })).status).toBe(400);
    expect((await request(app).post('/api/outcomes/mine').set(auth(res.token)).send({ outcomeType: 'training_completed' })).status).toBe(400);
    const rep = await request(app).post('/api/outcomes/mine').set(auth(res.token))
      .send({ outcomeType: 'hired', positionTitle: 'Sales clerk', employerName: 'A local shop', startDate: phDate(-3) });
    expect(rep.status).toBe(201);
    expect(rep.body).toMatchObject({ review_status: 'pending', self_reported: true, employer: 'A local shop' });
    expect((await h.query(`SELECT 1 FROM notifications WHERE user_id = $1 AND type = 'outcome_reported'`, [peso.user.id])).rowCount).toBe(1);

    expect((await request(app).post(`/api/outcomes/${rep.body.id}/review`).set(auth(peso.token)).send({ decision: 'rejected' })).status).toBe(400);
    const rej = await request(app).post(`/api/outcomes/${rep.body.id}/review`).set(auth(peso.token)).send({ decision: 'rejected', note: 'Could not confirm with the employer' });
    expect(rej.body).toMatchObject({ review_status: 'rejected', review_note: 'Could not confirm with the employer' });
    expect((await h.query(`SELECT 1 FROM notifications WHERE user_id = $1 AND type = 'outcome_review'`, [res.id])).rowCount).toBe(1);
    expect((await request(app).get('/api/outcomes/mine').set(auth(res.token))).body.data[0].review_status).toBe('rejected');

    const ref = await request(app).post('/api/referrals').set(auth(peso.token)).send({ residentId: res.id, referralType: 'service', reason: 'x', slipNote: 'y' });
    const other = await resident();
    expect((await request(app).post('/api/outcomes').set(auth(peso.token))
      .send({ residentId: other.id, outcomeType: 'self_employed', referralId: ref.body.id })).status).toBe(422);
    const rec = await request(app).post('/api/outcomes').set(auth(peso.token))
      .send({ residentId: res.id, outcomeType: 'self_employed', notes: 'Started a food stall', referralId: ref.body.id });
    expect(rec.status).toBe(201);
    expect(rec.body).toMatchObject({ review_status: 'confirmed', referral_reference: ref.body.reference_no });
    expect((await request(app).get(`/api/referrals/${ref.body.id}`).set(auth(peso.token))).body.status).toBe('closed_success');
    expect((await request(app).get('/api/outcomes').set(auth(res.token))).status).toBe(403);
  });
});
