'use strict';
const h = require('./helpers');
const { app, request } = h;
const mailer = require('../src/services/mailer.service');
const { notifyUsers, dispatchEmails } = require('../src/services/notification.service');
const { sendReminders } = require('../src/services/referral.service');

const auth = (token) => ({ Authorization: `Bearer ${token}` });
beforeEach(h.resetData);
afterEach(() => jest.restoreAllMocks());
afterAll(() => h.pool.end());

async function resident(barangayId) {
  const { body } = await h.registerResident(barangayId ? { barangayId } : {});
  const login = await h.login(body.email);
  return { token: login.body.accessToken, id: login.body.user.id };
}
const note = (title) => ({ type: 'test', title, body: `${title} body`, link: '/app' });

describe('inbox', () => {
  test('own notifications only; unread count; mark one / all read', async () => {
    const a = await resident();
    const b = await resident();
    await notifyUsers([a.id], note('First'));
    await notifyUsers([a.id], note('Second'));
    await notifyUsers([b.id], note('Other'));

    const list = await request(app).get('/api/notifications').set(auth(a.token));
    expect(list.body.data.map((n) => n.title)).toEqual(['Second', 'First']);
    expect(list.body.unread).toBe(2);
    expect((await request(app).get('/api/notifications/unread-count').set(auth(a.token))).body.unread).toBe(2);

    const first = list.body.data[1].id;
    expect((await request(app).post(`/api/notifications/${first}/read`).set(auth(b.token))).status).toBe(404);
    const read = await request(app).post(`/api/notifications/${first}/read`).set(auth(a.token));
    expect(read.body.unread).toBe(1);
    expect((await request(app).get('/api/notifications?unread=true').set(auth(a.token))).body.data.map((n) => n.title)).toEqual(['Second']);
    await request(app).post('/api/notifications/read-all').set(auth(a.token));
    expect((await request(app).get('/api/notifications/unread-count').set(auth(a.token))).body.unread).toBe(0);
    expect((await request(app).get('/api/notifications/unread-count').set(auth(b.token))).body.unread).toBe(1);
    expect((await request(app).get('/api/notifications')).status).toBe(401);
  });
});

describe('e-mail copies', () => {
  test('opt-in only, only new unread notifications, one attempt each, real status recorded', async () => {
    const a = await resident();
    const send = jest.spyOn(mailer, 'sendMail').mockResolvedValue({ status: 'sent', messageId: 'm-1' });
    await notifyUsers([a.id], note('Before opting in'));
    expect(await dispatchEmails()).toEqual({ sent: 0, failed: 0, skipped_not_configured: 0 });

    const s = await request(app).put('/api/notifications/settings').set(auth(a.token)).send({ emailEnabled: true });
    expect(s.body.emailEnabled).toBe(true);
    expect(typeof s.body.emailAvailable).toBe('boolean');
    await notifyUsers([a.id], note('After opting in'));
    await notifyUsers([a.id], note('Already read'));
    await h.query(`UPDATE notifications SET read_at = now() WHERE title = 'Already read'`);

    expect(await dispatchEmails()).toEqual({ sent: 1, failed: 0, skipped_not_configured: 0 });
    expect(send).toHaveBeenCalledTimes(1);
    expect(send.mock.calls[0][0]).toMatchObject({ subject: 'After opting in — Trabaho ug Asenso' });
    expect(send.mock.calls[0][0].text).toMatch(/Open: http\S*\/#\/app$/m);
    expect(await dispatchEmails()).toEqual({ sent: 0, failed: 0, skipped_not_configured: 0 });

    send.mockResolvedValue({ status: 'skipped_not_configured' });
    await notifyUsers([a.id], note('No SMTP'));
    await dispatchEmails();
    const d = await h.query(`SELECT n.title, d.status, d.provider_message_id FROM notification_deliveries d JOIN notifications n ON n.id = d.notification_id ORDER BY d.id`);
    expect(d.rows).toEqual([
      { title: 'After opting in', status: 'sent', provider_message_id: 'm-1' },
      { title: 'No SMTP', status: 'skipped_not_configured', provider_message_id: null },
    ]);

    await request(app).put('/api/notifications/settings').set(auth(a.token)).send({ emailEnabled: false });
    await notifyUsers([a.id], note('Opted out'));
    expect((await dispatchEmails()).sent).toBe(0);
    expect((await request(app).put('/api/notifications/settings').set(auth(a.token)).send({ emailEnabled: 'yes' })).status).toBe(400);
  });
});

describe('announcements', () => {
  test('PESO only; in-app links only; barangay targeting for residents; counts and history', async () => {
    const [b1, b2] = (await h.query('SELECT id FROM barangays ORDER BY id LIMIT 2')).rows.map((r) => r.id);
    const peso = await h.createUserWithRole('peso_officer');
    const r1 = await resident(b1);
    const r2 = await resident(b2);
    const employer = await h.createUserWithRole('employer');
    const msg = { title: 'Job fair on Friday', body: 'Bring your resume.', link: '/jobs', audience: 'residents', barangayId: b1 };

    expect((await request(app).post('/api/notifications/announcements').set(auth(r1.token)).send(msg)).status).toBe(403);
    expect((await request(app).post('/api/notifications/announcements').set(auth(peso.token)).send({ ...msg, link: 'https://example.test' })).status).toBe(400);
    expect((await request(app).post('/api/notifications/announcements').set(auth(peso.token)).send({ ...msg, link: '//evil.test' })).status).toBe(400);
    expect((await request(app).post('/api/notifications/announcements').set(auth(peso.token)).send({ ...msg, audience: 'employers' })).status).toBe(400);

    const count = await request(app).get(`/api/notifications/announcements/recipients?audience=residents&barangayId=${b1}`).set(auth(peso.token));
    expect(count.body.recipients).toBe(1);
    const sent = await request(app).post('/api/notifications/announcements').set(auth(peso.token)).send(msg);
    expect(sent.status).toBe(201);
    expect(sent.body).toMatchObject({ recipient_count: 1, read_count: 0, audience: 'residents' });
    expect((await request(app).get('/api/notifications').set(auth(r1.token))).body.data[0]).toMatchObject({ type: 'announcement', title: 'Job fair on Friday', link: '/jobs' });
    expect((await request(app).get('/api/notifications').set(auth(r2.token))).body.data).toHaveLength(0);
    expect((await request(app).get('/api/notifications').set(auth(employer.token))).body.data).toHaveLength(0);

    const all = await request(app).post('/api/notifications/announcements').set(auth(peso.token)).send({ title: 'Office closed', body: 'Holiday.', audience: 'all' });
    expect(all.body.recipient_count).toBe(4); // peso, two residents, employer
    await request(app).post('/api/notifications/read-all').set(auth(r1.token));
    const history = await request(app).get('/api/notifications/announcements').set(auth(peso.token));
    expect(history.body.data.map((a) => [a.title, a.recipient_count, a.read_count])).toEqual([['Office closed', 4, 1], ['Job fair on Friday', 1, 1]]);
    const log = await h.query(`SELECT count(*)::int AS n FROM audit_logs WHERE action = 'announcement.send'`);
    expect(log.rows[0].n).toBe(2);
  });
});

describe('referral reminders', () => {
  test('one reminder to the resident and the referrer for referrals left open past the setting', async () => {
    const peso = await h.createUserWithRole('peso_officer');
    const res = await resident();
    const mk = async () => (await request(app).post('/api/referrals').set(auth(peso.token))
      .send({ residentId: res.id, referralType: 'service', reason: 'Test', slipNote: 'Go to the test office' })).body.id;
    const old = await mk();
    const recent = await mk();
    const progressing = await mk();
    await h.query(`UPDATE referrals SET created_at = now() - interval '15 days' WHERE id = ANY($1)`, [[old, progressing]]);
    await h.query(`UPDATE referrals SET status = 'in_progress' WHERE id = $1`, [progressing]);

    expect(await sendReminders()).toBe(1);
    expect(await sendReminders()).toBe(0);
    const n = await h.query(`SELECT user_id, link FROM notifications WHERE type = 'referral_reminder' ORDER BY link`);
    expect(n.rows).toEqual(expect.arrayContaining([
      { user_id: res.id, link: `/app/my-referrals/${old}` },
      { user_id: peso.user.id, link: `/app/referrals/${old}` },
    ]));
    expect(n.rows).toHaveLength(2);
    expect(recent).toBeTruthy();

    await h.query(`UPDATE system_settings SET value = '30' WHERE key = 'referrals.reminder_days'`);
    await h.query(`UPDATE referrals SET reminder_sent_at = NULL`);
    expect(await sendReminders()).toBe(0);
  });
});
