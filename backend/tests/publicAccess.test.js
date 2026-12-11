'use strict';
const h = require('./helpers');
const { app, request } = h;

beforeEach(h.resetData);
afterAll(() => h.pool.end());

describe('signed-out visitors', () => {
  test('cannot browse jobs, training, livelihood or the map, or check a referral slip', async () => {
    const id = '00000000-0000-4000-8000-000000000000';
    for (const path of [
      '/api/vacancies', `/api/vacancies/${id}`,
      '/api/training-programs', `/api/training-programs/${id}`,
      '/api/livelihood/programs', `/api/livelihood/programs/${id}`,
      '/api/map/features?layers=jobs',
      '/api/referrals/verify/ABCDE23456',
    ]) {
      expect([path, (await request(app).get(path)).status]).toEqual([path, 401]);
    }
  });

  test('see only counts of open listings, and what registration needs', async () => {
    const count = await request(app).get('/api/vacancies/open-count');
    expect(count.status).toBe(200);
    expect(count.body).toEqual({ open: 0 });
    expect((await request(app).get('/api/reference/barangays')).status).toBe(200);
    const summary = await request(app).get('/api/public/summary');
    expect(summary.status).toBe(200);
    expect(summary.body).toEqual({ vacancies: 0, openings: 0, training_programs: 0, livelihood_programs: 0, barangays: expect.any(Number) });
    expect(summary.body.barangays).toBeGreaterThan(0);
    expect((await request(app).get('/api/health')).status).toBe(200);
  });

  test('any signed-in account can browse', async () => {
    expect((await h.asViewer('/api/vacancies')).status).toBe(200);
    expect((await h.asViewer('/api/training-programs')).status).toBe(200);
    expect((await h.asViewer('/api/livelihood/programs')).status).toBe(200);
    expect((await h.asViewer('/api/map/features?layers=jobs')).status).toBe(200);
  });
});
