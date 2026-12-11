'use strict';
const h = require('./helpers');
const { app, request } = h;

beforeEach(h.resetData);
afterAll(() => h.pool.end());

const auth = (token) => ({ Authorization: `Bearer ${token}` });

async function setup() {
  const { rows } = await h.query('SELECT id FROM barangays ORDER BY id LIMIT 2');
  const [b1, b2] = rows.map((r) => r.id);
  const staff = await h.createUserWithRole('barangay_staff');
  await h.query('INSERT INTO barangay_staff_assignments (user_id, barangay_id) VALUES ($1, $2)', [staff.user.id, b1]);
  const peso = await h.createUserWithRole('peso_officer');
  return { b1, b2, staff, peso };
}

const person = (barangayId, extra = {}) => ({
  firstName: 'Juan', lastName: 'Dela Cruz', birthDate: '1985-02-10', sex: 'male', barangayId,
  employmentStatus: 'fisherfolk', consentMethod: 'paper_form', consentConfirmed: true, ...extra,
});

const register = (token, body) => request(app).post('/api/residents').set(auth(token)).send(body);

describe('staff-assisted registration', () => {
  test('barangay staff register a resident without e-mail; consent method, version and encoder are recorded', async () => {
    const s = await setup();
    const res = await register(s.staff.token, person(s.b1));
    expect(res.status).toBe(201);
    expect(res.body.setupLink).toBeUndefined();

    const { rows: [u] } = await h.query(
      `SELECT u.email, u.password_hash, u.privacy_consent_at, u.privacy_consent_version, u.privacy_consent_method,
              rp.assisted_by_user_id, rp.employment_status
         FROM users u JOIN resident_profiles rp ON rp.user_id = u.id WHERE u.id = $1`, [res.body.id]);
    expect(u.email).toMatch(/@no-email\.invalid$/);
    expect(u.password_hash).toBe('!assisted');
    expect(u.privacy_consent_at).not.toBeNull();
    expect(u.privacy_consent_version).toBeTruthy();
    expect(u.privacy_consent_method).toBe('paper_form');
    expect(u.assisted_by_user_id).toBe(s.staff.user.id);
    expect(u.employment_status).toBe('fisherfolk');

    const audit = await h.query(`SELECT details FROM audit_logs WHERE action = 'resident.assisted_register' AND entity_id = $1`, [res.body.id]);
    expect(audit.rows[0].details).toMatchObject({ consent_method: 'paper_form', with_email: false });

    // The staff view hides the placeholder address and marks the profile as staff-managed.
    const view = await request(app).get(`/api/residents/${res.body.id}`).set(auth(s.staff.token));
    expect(view.body.profile.email).toBeNull();
    expect(view.body.profile.staff_managed).toBe(true);
    expect(view.body.profile.assisted_by_name).toBe('Test barangay_staff');
    expect(view.body.profile.privacy_consent_method).toBe('paper_form');
  });

  test('consent must be confirmed and given in person or on paper', async () => {
    const s = await setup();
    expect((await register(s.staff.token, person(s.b1, { consentConfirmed: false }))).status).toBe(400);
    expect((await register(s.staff.token, person(s.b1, { consentMethod: 'online' }))).status).toBe(400);
    const { consentMethod: _m, ...noMethod } = person(s.b1);
    expect((await register(s.staff.token, noMethod)).status).toBe(400);
    expect((await h.query(`SELECT 1 FROM resident_profiles`)).rowCount).toBe(0);
  });

  test('barangay staff cannot register outside their barangays; residents and employers cannot register others', async () => {
    const s = await setup();
    expect((await register(s.staff.token, person(s.b2))).status).toBe(403);
    expect((await register(s.peso.token, person(s.b2))).status).toBe(201); // PESO: city-wide

    const { body } = await h.registerResident();
    const res = await h.login(body.email);
    expect((await register(res.body.accessToken, person(s.b1))).status).toBe(403);
    const employer = await h.createUserWithRole('employer');
    expect((await register(employer.token, person(s.b1))).status).toBe(403);
  });

  test('possible duplicates in the same barangay are flagged until staff confirm', async () => {
    const s = await setup();
    expect((await register(s.staff.token, person(s.b1))).status).toBe(201);
    const dup = await register(s.staff.token, person(s.b1, { firstName: 'JUAN' }));
    expect(dup.status).toBe(409);
    expect(dup.body.error.code).toBe('POSSIBLE_DUPLICATE');
    expect(dup.body.error.details.matches).toHaveLength(1);
    // A different birth date is a different person.
    expect((await register(s.staff.token, person(s.b1, { birthDate: '1990-01-01' }))).status).toBe(201);
    expect((await register(s.staff.token, person(s.b1, { allowDuplicate: true }))).status).toBe(201);
  });

  test('nobody can sign in to a staff-managed account', async () => {
    const s = await setup();
    const res = await register(s.staff.token, person(s.b1, { email: 'juan.assisted@example.test' }));
    expect(res.status).toBe(201);
    expect(res.body.setupLink).toContain('/#/reset-password?token=');
    expect(['sent', 'failed', 'skipped_not_configured']).toContain(res.body.emailStatus);
    for (const pw of ['!assisted', 'assisted', 'Password123']) {
      expect((await h.login('juan.assisted@example.test', pw)).status).toBe(401);
    }
  });
});

describe('staff-managed profiles', () => {
  async function managedResident() {
    const s = await setup();
    const res = await register(s.staff.token, person(s.b1));
    return { ...s, rid: res.body.id };
  }

  test('staff in scope edit skills, experience and basics; each change is audit-logged', async () => {
    const s = await managedResident();
    const { rows: skills } = await h.query('SELECT id FROM skills ORDER BY id LIMIT 2');
    const base = `/api/residents/${s.rid}/profile`;

    const sk = await request(app).put(`${base}/skills`).set(auth(s.staff.token))
      .send({ skills: [{ skillId: skills[0].id, proficiency: 3 }] });
    expect(sk.status).toBe(200);
    expect(sk.body.skills).toHaveLength(1);

    const ex = await request(app).post(`${base}/experience`).set(auth(s.staff.token))
      .send({ jobTitle: 'Fishing (own boat)', startDate: '2010-01-01', isCurrent: true });
    expect(ex.status).toBe(201);
    const expId = ex.body.experience[0].id;
    expect((await request(app).delete(`${base}/experience/${expId}`).set(auth(s.staff.token))).status).toBe(200);

    const basics = {
      firstName: 'Juan', middleName: null, lastName: 'Dela Cruz', suffix: null, birthDate: '1985-02-10', sex: 'male',
      phone: null, barangayId: s.b1, streetAddress: null, employmentStatus: 'unemployed', educationLevelId: null,
      headline: null, preferredLocation: 'within_city', expectedSalaryMin: null, workArrangement: 'onsite',
      preferredEmploymentTypes: [], openToWork: true, shareProfileWithEmployers: true,
    };
    const up = await request(app).put(base).set(auth(s.staff.token)).send(basics);
    expect(up.status).toBe(200);
    expect(up.body.profile.employment_status).toBe('unemployed');
    // Moving the resident to a barangay outside the staff member's scope is refused.
    expect((await request(app).put(base).set(auth(s.staff.token)).send({ ...basics, barangayId: s.b2 })).status).toBe(403);

    const { rows } = await h.query(
      `SELECT details->>'section' AS section FROM audit_logs WHERE action = 'resident.assisted_update' AND entity_id = $1 ORDER BY id`, [s.rid]);
    expect(rows.map((r) => r.section)).toEqual(['skills', 'experience', 'experience', 'basics']);
  });

  test('out-of-scope staff get 404; residents who manage their own profile cannot be edited by staff', async () => {
    const s = await managedResident();
    const other = await h.createUserWithRole('barangay_staff');
    await h.query('INSERT INTO barangay_staff_assignments (user_id, barangay_id) VALUES ($1, $2)', [other.user.id, s.b2]);
    const body = { skills: [] };
    expect((await request(app).put(`/api/residents/${s.rid}/profile/skills`).set(auth(other.token)).send(body)).status).toBe(404);
    expect((await request(app).put(`/api/residents/${s.rid}/profile/skills`).set(auth(s.peso.token)).send(body)).status).toBe(200);

    const { body: own } = await h.registerResident({ barangayId: s.b1 });
    const { rows: [u] } = await h.query('SELECT id FROM users WHERE email = $1', [own.email]);
    const res = await request(app).put(`/api/residents/${u.id}/profile/skills`).set(auth(s.staff.token)).send(body);
    expect(res.status).toBe(403);
    expect(res.body.error.message).toMatch(/manages their own profile/);
  });

  test('giving online access sets the e-mail and a one-time link; after the resident sets a password, staff edits stop', async () => {
    const s = await managedResident();
    const give = await request(app).post(`/api/residents/${s.rid}/online-access`).set(auth(s.staff.token))
      .send({ email: 'Juan.Online@Example.test' });
    expect(give.status).toBe(200);
    const token = new URL(give.body.setupLink.replace('/#/', '/')).searchParams.get('token');

    expect((await request(app).post('/api/auth/reset-password').send({ token, password: 'NewPassword1' })).status).toBe(200);
    const login = await h.login('juan.online@example.test', 'NewPassword1');
    expect(login.status).toBe(200);
    expect(login.body.user.role).toBe('resident');

    const edit = await request(app).put(`/api/residents/${s.rid}/profile/skills`).set(auth(s.staff.token)).send({ skills: [] });
    expect(edit.status).toBe(403);
    expect((await request(app).post(`/api/residents/${s.rid}/online-access`).set(auth(s.staff.token))
      .send({ email: 'x@example.test' })).status).toBe(403);
    const audit = await h.query(`SELECT 1 FROM audit_logs WHERE action = 'resident.online_access' AND entity_id = $1`, [s.rid]);
    expect(audit.rowCount).toBe(1);
  });

  test('online access refuses an e-mail used by another account', async () => {
    const s = await managedResident();
    const { body } = await h.registerResident();
    const res = await request(app).post(`/api/residents/${s.rid}/online-access`).set(auth(s.staff.token)).send({ email: body.email });
    expect(res.status).toBe(409);
  });
});

describe('placeholder addresses stay internal', () => {
  test('scope endpoint lists the staff member\'s barangays; PESO is city-wide', async () => {
    const s = await setup();
    const mine = await request(app).get('/api/residents/scope').set(auth(s.staff.token));
    expect(mine.body).toEqual({ scope: 'assigned_barangays', barangayIds: [s.b1] });
    const peso = await request(app).get('/api/residents/scope').set(auth(s.peso.token));
    expect(peso.body).toEqual({ scope: 'citywide', barangayIds: null });
  });

  test('admin sees no placeholder e-mail and cannot issue a password link for a staff-managed resident', async () => {
    const s = await setup();
    const reg = await register(s.staff.token, person(s.b1));
    const admin = await h.createUserWithRole('super_admin');
    const list = await request(app).get('/api/admin/users?role=resident').set(auth(admin.token));
    const row = list.body.data.find((u) => u.id === reg.body.id);
    expect(row.email).toBeNull();
    expect(row.staff_managed).toBe(true);
    const detail = await request(app).get(`/api/admin/users/${reg.body.id}`).set(auth(admin.token));
    expect(detail.body.email).toBeNull();
    expect(detail.body.privacy_consent_method).toBe('paper_form');
    const link = await request(app).post(`/api/admin/users/${reg.body.id}/reset-link`).set(auth(admin.token));
    expect(link.status).toBe(422);
    expect(link.body.error.message).toMatch(/Give online access/);
    const tokens = await h.query(`SELECT 1 FROM auth_tokens WHERE user_id = $1 AND type = 'password_reset'`, [reg.body.id]);
    expect(tokens.rowCount).toBe(0);
  });

  test('forgot-password for a placeholder address creates no token', async () => {
    const s = await setup();
    const reg = await register(s.staff.token, person(s.b1));
    const { rows: [u] } = await h.query('SELECT email FROM users WHERE id = $1', [reg.body.id]);
    const res = await request(app).post('/api/auth/forgot-password').send({ email: u.email });
    expect(res.status).toBeLessThan(300);
    const tokens = await h.query(`SELECT 1 FROM auth_tokens WHERE user_id = $1 AND type = 'password_reset'`, [reg.body.id]);
    expect(tokens.rowCount).toBe(0);
  });
});
