'use strict';
const { Router } = require('express');
const v = require('../validators/admin.validators');
const svc = require('../services/admin.service');
const erasure = require('../services/erasure.service');
const { validate } = require('../middleware/validate');
const { authenticate, requirePermission } = require('../middleware/auth');

const router = Router();
router.use(authenticate);
const users = requirePermission('users.manage');

router.get('/users', users, validate({ query: v.userList }), async (req, res) => res.json(await svc.listUsers(req.validatedQuery)));
router.post('/users', users, validate({ body: v.createStaff }), async (req, res) =>
  res.status(201).json(await svc.createStaff(req.user, req.body, req)));
router.get('/users/:id', users, validate({ params: v.userParam }), async (req, res) => res.json(await svc.getUser(req.user, req.validatedParams.id, req)));
router.patch('/users/:id/status', users, validate({ params: v.userParam, body: v.setStatus }), async (req, res) =>
  res.json(await svc.setStatus(req.user, req.validatedParams.id, req.body, req)));
router.patch('/users/:id/role', users, validate({ params: v.userParam, body: v.setRole }), async (req, res) =>
  res.json(await svc.setRole(req.user, req.validatedParams.id, req.body, req)));
router.put('/users/:id/barangays', users, validate({ params: v.userParam, body: v.setBarangays }), async (req, res) =>
  res.json(await svc.setBarangays(req.user, req.validatedParams.id, req.body, req)));
router.post('/users/:id/reset-link', users, validate({ params: v.userParam }), async (req, res) =>
  res.json(await svc.resetLink(req.user, req.validatedParams.id, req)));
router.post('/users/:id/erase', users, validate({ params: v.userParam, body: v.erase }), async (req, res) =>
  res.json(await erasure.eraseByAdmin(req.user, req.validatedParams.id, req.body.reason, req)));

router.get('/audit', requirePermission('audit.read'), validate({ query: v.auditList }), async (req, res) =>
  res.json(await svc.listAudit(req.validatedQuery)));
router.get('/audit/actions', requirePermission('audit.read'), async (_req, res) => res.json({ data: await svc.auditActions() }));

router.get('/settings', requirePermission('settings.manage'), async (_req, res) => res.json({ data: await svc.listSettings() }));
router.put('/settings/:key', requirePermission('settings.manage'), validate({ params: v.settingParam, body: v.settingBody }), async (req, res) =>
  res.json(await svc.updateSetting(req.user, req.validatedParams.key, req.body.value, req)));

module.exports = router;
