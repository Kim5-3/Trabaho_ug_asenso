'use strict';
const { Router } = require('express');
const v = require('../validators/notification.validators');
const { uuidParam } = require('../validators/common');
const svc = require('../services/notification.service');
const announcements = require('../services/announcement.service');
const { validate } = require('../middleware/validate');
const { authenticate, requirePermission } = require('../middleware/auth');

const router = Router();
router.use(authenticate);

// Own inbox: every signed-in user, only their own notifications.
router.get('/', validate({ query: v.inbox }), async (req, res) => res.json(await svc.listForUser(req.user.id, req.validatedQuery)));
router.get('/unread-count', async (req, res) => res.json({ unread: await svc.unreadCount(req.user.id) }));
router.post('/read-all', async (req, res) => res.json(await svc.markAllRead(req.user.id)));
router.get('/settings', async (req, res) => res.json(await svc.getSettings(req.user.id)));
router.put('/settings', validate({ body: v.settings }), async (req, res) => res.json(await svc.updateSettings(req.user.id, req.body, req)));

// Announcements (PESO).
const broadcast = requirePermission('notifications.broadcast');
router.get('/announcements', broadcast, validate({ query: v.list }), async (req, res) => res.json(await announcements.list(req.validatedQuery)));
router.get('/announcements/recipients', broadcast, validate({ query: v.audienceQuery }), async (req, res) =>
  res.json(await announcements.countRecipients(req.validatedQuery)));
router.post('/announcements', broadcast, validate({ body: v.announcement }), async (req, res) =>
  res.status(201).json(await announcements.send(req.user, req.body, req)));

router.post('/:id/read', validate({ params: uuidParam }), async (req, res) => res.json(await svc.markRead(req.user.id, req.validatedParams.id)));

module.exports = router;
