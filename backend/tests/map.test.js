'use strict';
const h = require('./helpers');
const { app, request } = h;

const auth = (token) => ({ Authorization: `Bearer ${token}` });
beforeEach(h.resetData);
afterAll(() => h.pool.end());

const one = async (sql, params) => (await h.query(sql, params)).rows[0].id;
const point = (lat, lng) => `ST_SetSRID(ST_MakePoint(${lng}, ${lat}), 4326)::geography`;

/** Verified business with an UNVERIFIED pin, and two approved vacancies inheriting that pin, one with no pin. */
async function fixture() {
  const employer = await h.createUserWithRole('employer');
  const brgy = await h.anyBarangayId();
  const cat = await one('SELECT id FROM job_categories ORDER BY id LIMIT 1');
  const biz = await one(
    `INSERT INTO businesses (owner_user_id, name, business_type, address, barangay_id, verification_status, location, location_verified, data_origin)
     VALUES ($1, 'Test Biz', 'other', 'Test St', $2, 'verified', ${point(9.12, 125.53)}, false, 'test') RETURNING id`,
    [employer.user.id, brgy]
  );
  const vac = async (title, withPin) => one(
    `INSERT INTO job_vacancies (business_id, posted_by, title, description, category_id, employment_type, barangay_id, openings,
        application_deadline, status, published_at, location, location_verified, data_origin)
     VALUES ($1, $2, $3, 'Test', $4, 'full_time', $5, 2, (now() + interval '10 days')::date, 'approved', now(),
             ${withPin ? point(9.12, 125.53) : 'NULL'}, false, 'test') RETURNING id`,
    [biz, employer.user.id, title, cat, brgy]
  );
  const v1 = await vac('Test Job A', true);
  const v2 = await vac('Test Job B', true);
  const v3 = await vac('Test Job C', false);
  return { biz, v1, v2, v3, brgy };
}

describe('public map features', () => {
  test('unverified pins are not mapped but counted; verifying the business pin propagates to inherited vacancy pins', async () => {
    const { biz, v1, v2 } = await fixture();
    const before = await h.asViewer('/api/map/features?layers=jobs');
    expect(before.status).toBe(200);
    expect(before.body.features).toHaveLength(0);
    expect(before.body.unmapped.jobs).toBe(3);

    const peso = await h.createUserWithRole('peso_officer');
    const queue = await request(app).get('/api/map/pins/pending').set(auth(peso.token));
    expect(queue.body.data.map((r) => r.entity_type).sort()).toEqual(['business', 'vacancy', 'vacancy']);

    const d = await request(app).post('/api/map/pins/decision').set(auth(peso.token)).send({ entityType: 'business', id: biz, decision: 'verify' });
    expect(d.status).toBe(200);
    const after = await h.asViewer('/api/map/features?layers=jobs');
    expect(after.body.features).toHaveLength(1); // both vacancies share one point
    expect(after.body.features[0].geometry.coordinates).toEqual([125.53, 9.12]);
    expect(after.body.features[0].properties.items.map((i) => i.id).sort()).toEqual([v1, v2].sort());
    expect(after.body.unmapped.jobs).toBe(1);
    expect((await request(app).get('/api/map/pins/pending').set(auth(peso.token))).body.total).toBe(0);
  });

  test('closed listings are never mapped; invalid layers and bbox are rejected; bbox filters', async () => {
    const { biz, v1 } = await fixture();
    await h.query('UPDATE businesses SET location_verified = true WHERE id = $1', [biz]);
    await h.query('UPDATE job_vacancies SET location_verified = true');
    await h.query(`UPDATE job_vacancies SET status = 'closed' WHERE id <> $1`, [v1]);
    const r = await h.asViewer('/api/map/features?layers=jobs');
    expect(r.body.features[0].properties.items.map((i) => i.id)).toEqual([v1]);
    expect((await h.asViewer('/api/map/features?layers=residents')).status).toBe(400);
    expect((await h.asViewer('/api/map/features?bbox=1,2,3')).status).toBe(400);
    const far = await h.asViewer('/api/map/features?layers=jobs&bbox=120,10,121,11');
    expect(far.body.features).toHaveLength(0);
    const near = await h.asViewer('/api/map/features?layers=jobs&bbox=125,9,126,10');
    expect(near.body.features).toHaveLength(1);
  });

  test('a wrong pin can be cleared; residents cannot use the queue', async () => {
    const { v3, biz } = await fixture();
    const peso = await h.createUserWithRole('peso_officer');
    const clear = await request(app).post('/api/map/pins/decision').set(auth(peso.token)).send({ entityType: 'business', id: biz, decision: 'clear', note: 'Pin in the sea' });
    expect(clear.status).toBe(200);
    expect((await h.query('SELECT location FROM businesses WHERE id = $1', [biz])).rows[0].location).toBeNull();
    const noPin = await request(app).post('/api/map/pins/decision').set(auth(peso.token)).send({ entityType: 'vacancy', id: v3, decision: 'verify' });
    expect(noPin.status).toBe(422);
    const { body } = await h.registerResident();
    const res = await h.login(body.email);
    expect((await request(app).get('/api/map/pins/pending').set(auth(res.body.accessToken))).status).toBe(403);
  });
});

describe('service locations', () => {
  test('created by PESO, shown publicly only once the pin is verified; moving the pin unverifies it', async () => {
    const peso = await h.createUserWithRole('peso_officer');
    const body = { name: 'Test PESO Office', locationType: 'peso_office', officeHours: 'Mon–Fri 8–5', latitude: 9.13, longitude: 125.54 };
    const created = await request(app).post('/api/map/service-locations').set(auth(peso.token)).send(body);
    expect(created.status).toBe(201);
    expect((await h.asViewer('/api/map/features?layers=services')).body.unmapped.services).toBe(1);
    await request(app).post('/api/map/pins/decision').set(auth(peso.token)).send({ entityType: 'service_location', id: created.body.id, decision: 'verify' });
    const pub = await h.asViewer('/api/map/features?layers=services');
    expect(pub.body.features[0].properties.items[0]).toMatchObject({ title: 'Test PESO Office', locationType: 'peso_office' });

    const moved = await request(app).put(`/api/map/service-locations/${created.body.id}`).set(auth(peso.token)).send({ ...body, latitude: 9.14 });
    expect(moved.body.location_verified).toBe(false);
    const inactive = await request(app).put(`/api/map/service-locations/${created.body.id}`).set(auth(peso.token)).send({ ...body, isActive: false });
    expect(inactive.body.is_active).toBe(false);
  });
});

describe('barangay counts', () => {
  test('counts per barangay with small resident counts suppressed; scoped for barangay staff; centroid needs admin and a source', async () => {
    const { brgy, v3 } = await fixture();
    await h.query('UPDATE job_vacancies SET barangay_id = NULL WHERE id = $1', [v3]); // counted at the business's barangay
    for (let i = 0; i < 2; i += 1) await h.registerResident({ barangayId: brgy });
    const peso = await h.createUserWithRole('peso_officer');
    const all = await request(app).get('/api/map/barangays').set(auth(peso.token));
    const row = all.body.rows.find((r) => r.id === brgy);
    expect(row).toMatchObject({ residents: null, residents_suppressed: true, open_vacancies: 3, openings: 6 });
    expect(JSON.stringify(all.body)).not.toMatch(/first_name|email/);

    const staff = await h.createUserWithRole('barangay_staff');
    expect((await request(app).get('/api/map/barangays').set(auth(staff.token))).body.rows).toHaveLength(0);
    const other = (await h.query('SELECT id FROM barangays WHERE id <> $1 ORDER BY id LIMIT 1', [brgy])).rows[0].id;
    await h.query('INSERT INTO barangay_staff_assignments (user_id, barangay_id) VALUES ($1, $2)', [staff.user.id, brgy]);
    const scoped = await request(app).get('/api/map/barangays').set(auth(staff.token));
    expect(scoped.body.rows.map((r) => r.id)).toEqual([brgy]);
    expect((await request(app).get(`/api/map/barangays?barangayId=${other}`).set(auth(staff.token))).status).toBe(403);

    const c = { latitude: 9.1, longitude: 125.5, source: 'Test source' };
    expect((await request(app).put(`/api/map/barangays/${brgy}/centroid`).set(auth(peso.token)).send(c)).status).toBe(403);
    const admin = await h.createUserWithRole('super_admin');
    expect((await request(app).put(`/api/map/barangays/${brgy}/centroid`).set(auth(admin.token)).send({ latitude: 9.1, longitude: 125.5 })).status).toBe(400);
    const set = await request(app).put(`/api/map/barangays/${brgy}/centroid`).set(auth(admin.token)).send(c);
    expect(set.body).toMatchObject({ latitude: 9.1, longitude: 125.5 });
    const log = await h.query(`SELECT details FROM audit_logs WHERE action = 'barangay.centroid_set'`);
    expect(log.rows[0].details.source).toBe('Test source');
  });
});
