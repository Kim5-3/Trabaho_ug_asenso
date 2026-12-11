'use strict';
const { Router } = require('express');
const v = require('../validators/business.validators');
const { uuidParam } = require('../validators/common');
const svc = require('../services/business.service');
const { singleUpload } = require('../services/file.service');
const { validate } = require('../middleware/validate');
const { authenticate, requirePermission } = require('../middleware/auth');
const { mountStaffRoutes } = require('./orgStaff.routes');

const router = Router();
router.use(authenticate);

// Employer
router.get('/mine', requirePermission('business.manage_own'), async (req, res) => res.json({ data: await svc.listMine(req.user.id) }));

router.post('/', requirePermission('business.manage_own'), validate({ body: v.business }), async (req, res) =>
  res.status(201).json(await svc.createBusiness(req.user, req.body, req)));

router.put('/:id', requirePermission('business.manage_own'), validate({ params: uuidParam, body: v.business }), async (req, res) =>
  res.json(await svc.updateBusiness(req.user, req.validatedParams.id, req.body, req)));

router.post('/:id/documents', requirePermission('business.manage_own'), singleUpload,
  validate({ params: uuidParam, body: v.documentUpload }), async (req, res) =>
    res.status(201).json(await svc.addDocument(req.user, req.validatedParams.id, { documentType: req.body.documentType, file: req.file }, req)));

router.delete('/:id/documents/:docId', requirePermission('business.manage_own'), validate({ params: v.docParams }), async (req, res) =>
  res.json(await svc.removeDocument(req.user, req.validatedParams.id, req.validatedParams.docId, req)));

// Staff accounts (owner only, checked in the service)
mountStaffRoutes(router, 'business', 'business.manage_own');

// PESO verification
router.get('/', requirePermission('business.verify'), validate({ query: v.staffList }), async (req, res) =>
  res.json(await svc.listForVerification(req.validatedQuery)));

router.post('/:id/decision', requirePermission('business.verify'), validate({ params: uuidParam, body: v.decision }), async (req, res) =>
  res.json(await svc.decide(req.user, req.validatedParams.id, req.body, req)));

// Members or verifiers (checked in the service)
router.get('/:id', validate({ params: uuidParam }), async (req, res) => res.json(await svc.getBusiness(req.user, req.validatedParams.id)));

module.exports = router;
