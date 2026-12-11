'use strict';
// Backend ↔ ML service contract, using a fake ML server (the real Python service is covered by its own pytest suite).
const http = require('node:http');
const h = require('./helpers');
const config = require('../src/config');
const { phDate } = require('../src/utils/dates');
const { app, request } = h;

const auth = (token) => ({ Authorization: `Bearer ${token}` });
let server, received, mode;

beforeAll(async () => {
  server = http.createServer((req, res) => {
    let body = '';
    req.on('data', (c) => (body += c));
    req.on('end', () => {
      if (mode === 'error') { res.writeHead(500); return res.end('boom'); }
      if (req.url === '/health') {
        res.writeHead(200, { 'Content-Type': 'application/json' });
        return res.end(JSON.stringify({ status: 'ok', algorithm: 'knn-cosine', version: 'knn-test' }));
      }
      received = { body: JSON.parse(body), token: req.headers['x-service-token'] };
      const p = received.body;
      // Fake KNN: the last vacancy first, so it disagrees with the weighted engine on purpose.
      const order = [...p.vacancies].reverse().slice(0, p.k);
      const results = {}, skipped = [];
      for (const r of p.residents) {
        if (!r.skills.length && !r.categoryIds.length) { skipped.push(r.key); continue; }
        results[r.key] = order.map((v, i) => ({ vacancyKey: v.key, similarity: 0.9 - i * 0.1, rank: i + 1 }));
      }
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ algorithm: 'knn-cosine', version: 'knn-test', featureCount: 7, results, skipped }));
    });
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
});
afterAll(async () => {
  await new Promise((resolve) => server.close(resolve));
  await h.pool.end();
});
beforeEach(async () => {
  await h.resetData();
  received = null;
  mode = 'ok';
  config.mlService.url = `http://127.0.0.1:${server.address().port}`;
  config.mlService.token = '';
});

const one = async (sql, params) => (await h.query(sql, params)).rows[0].id;

async function seedData() {
  const skillA = await one('SELECT id FROM skills ORDER BY id LIMIT 1');
  const skillB = await one('SELECT id FROM skills ORDER BY id OFFSET 1 LIMIT 1');
  const cat = await one('SELECT id FROM job_categories ORDER BY id LIMIT 1');
  const b1 = await one('SELECT id FROM barangays ORDER BY id LIMIT 1');
  const emp = await h.createUserWithRole('employer');
  const biz = await one(`INSERT INTO businesses (owner_user_id, name, business_type, address, barangay_id, verification_status, data_origin)
    VALUES ($1, 'Test Biz', 'other', 'Test St', $2, 'verified', 'test') RETURNING id`, [emp.user.id, b1]);
  for (const [title, skill] of [['Match', skillA], ['Other', skillB]]) {
    const v = await one(`INSERT INTO job_vacancies (business_id, posted_by, title, description, category_id, employment_type, barangay_id,
        application_deadline, status, data_origin) VALUES ($1, $2, $3, 'Test', $4, 'full_time', $5, $6, 'approved', 'test') RETURNING id`,
      [biz, emp.user.id, title, cat, b1, phDate(30)]);
    await h.query('INSERT INTO job_vacancy_skills (vacancy_id, skill_id, is_mandatory, min_proficiency) VALUES ($1, $2, true, 2)', [v, skill]);
  }
  const withSkills = await h.registerResident({ barangayId: b1, firstName: 'Secretname' });
  const rid = (await h.login(withSkills.body.email)).body.user.id;
  await h.query('INSERT INTO resident_skills (resident_id, skill_id, proficiency) VALUES ($1, $2, 3)', [rid, skillA]);
  await h.registerResident({ barangayId: b1 }); // empty profile → skipped by KNN
  return { email: withSkills.body.email };
}

test('status reports availability and never throws', async () => {
  const admin = await h.createUserWithRole('super_admin');
  let res = await request(app).get('/api/matching/knn/status').set(auth(admin.token));
  expect(res.body).toMatchObject({ available: true, version: 'knn-test' });
  config.mlService.url = 'http://127.0.0.1:1'; // nothing listens here
  res = await request(app).get('/api/matching/knn/status').set(auth(admin.token));
  expect(res.status).toBe(200);
  expect(res.body).toMatchObject({ available: false, configured: true });
  config.mlService.url = '';
  res = await request(app).get('/api/matching/knn/status').set(auth(admin.token));
  expect(res.body).toMatchObject({ available: false, configured: false });
});

test('comparison sends only pseudonymous features and returns aggregate metrics (audited)', async () => {
  const { email } = await seedData();
  config.mlService.token = 'svc-secret';
  const admin = await h.createUserWithRole('super_admin');
  const res = await request(app).post('/api/matching/evaluate').set(auth(admin.token)).send({ k: 1 });
  expect(res.status).toBe(200);

  // What left the backend: opaque keys and numbers only.
  const sent = JSON.stringify(received.body);
  expect(received.token).toBe('svc-secret');
  // Case-sensitive: the field name "residents" is expected; real names, e-mails, business names, titles and UUIDs are not.
  expect(sent).not.toMatch(/Secretname|Resident|example\.test|Test Biz|Match|Other|[0-9a-f]{8}-[0-9a-f]{4}-/);
  expect(received.body.residents.map((r) => r.key)).toEqual(['r0', 'r1']);
  expect(Object.keys(received.body.residents[0]).sort()).toEqual(['categoryIds', 'educationRank', 'employmentTypes', 'key', 'skills', 'workArrangement']);
  expect(sent).not.toContain(email);

  expect(res.body).toMatchObject({ k: 1, openVacancies: 2, residents: 2, evaluated: 1, skippedInsufficientProfile: 1, knnVersion: 'knn-test' });
  // Weighted puts "Match" first; the fake KNN puts the other vacancy first → no agreement.
  expect(res.body.metrics.top1Agreement).toBe(0);
  expect(res.body.metrics.overlapAtK).toBe(0);
  expect(res.body.metrics.mandatoryMetRateWeightedTopK).toBe(1);
  expect(res.body.metrics.meanWeightedScoreOfWeightedTopK).toBeGreaterThan(res.body.metrics.meanWeightedScoreOfKnnTopK);
  expect(res.body.note).toMatch(/too few/);
  expect(res.body.note).toMatch(/No confirmed hiring outcomes/);
  expect(JSON.stringify(res.body)).not.toMatch(/Secretname/);

  const logged = await h.query(`SELECT details FROM audit_logs WHERE action = 'matching.evaluate'`);
  expect(logged.rows[0].details.evaluated).toBe(1);
});

test('service down → 503 with a clear message; weighted recommendations keep working', async () => {
  await seedData();
  mode = 'error';
  const admin = await h.createUserWithRole('super_admin');
  const res = await request(app).post('/api/matching/evaluate').set(auth(admin.token)).send({ k: 5 });
  expect(res.status).toBe(503);
  expect(res.body.error.code).toBe('ML_SERVICE_UNAVAILABLE');

  config.mlService.url = '';
  const { body } = await h.registerResident();
  const me = await h.login(body.email);
  const rec = await request(app).get('/api/matching/me/jobs').set(auth(me.body.accessToken));
  expect(rec.status).toBe(200);
  expect(rec.body.algorithm).toBe('weighted');
});

test('no data → explanatory result without calling the service', async () => {
  const admin = await h.createUserWithRole('super_admin');
  const res = await request(app).post('/api/matching/evaluate').set(auth(admin.token)).send({});
  expect(res.status).toBe(200);
  expect(res.body.evaluated).toBe(0);
  expect(res.body.note).toMatch(/Nothing to compare/);
  expect(received).toBeNull();
});

test('only matching.configure may use KNN endpoints; k is bounded', async () => {
  const peso = await h.createUserWithRole('peso_officer');
  expect((await request(app).get('/api/matching/knn/status').set(auth(peso.token))).status).toBe(403);
  expect((await request(app).post('/api/matching/evaluate').set(auth(peso.token)).send({ k: 5 })).status).toBe(403);
  const admin = await h.createUserWithRole('super_admin');
  expect((await request(app).post('/api/matching/evaluate').set(auth(admin.token)).send({ k: 500 })).status).toBe(400);
});
