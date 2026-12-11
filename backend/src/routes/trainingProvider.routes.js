'use strict';
const { Router } = require('express');
const v = require('../validators/training.validators');
const { z, uuidParam } = require('../validators/common');
const svc = require('../services/trainingProvider.service');
const { singleUpload } = require('../services/file.service');
const { validate } = require('../middleware/validate');
const { authenticate, requirePermission } = require('../middleware/auth');
const { mountStaffRoutes } = require('./orgStaff.routes');

const docParams = z.object({ id: z.uuid(), docId: z.uuid() });
const router = Router();
router.use(authenticate);

// Provider
router.get('/mine', requirePermission('training.manage_own'), async (req, res) => res.json({ data: await svc.listMine(req.user.id) }));
router.post('/', requirePermission('training.manage_own'), validate({ body: v.provider }), async (req, res) =>
  res.status(201).json(await svc.createProvider(req.user, req.body, req)));
router.put('/:id', requirePermission('training.manage_own'), validate({ params: uuidParam, body: v.provider }), async (req, res) =>
  res.json(await svc.updateProvider(req.user, req.validatedParams.id, req.body, req)));
router.post('/:id/documents', requirePermission('training.manage_own'), singleUpload,
  validate({ params: uuidParam, body: v.providerDocument }), async (req, res) =>
    res.status(201).json(await svc.addDocument(req.user, req.validatedParams.id, { documentType: req.body.documentType, file: req.file }, req)));
router.delete('/:id/documents/:docId', requirePermission('training.manage_own'), validate({ params: docParams }), async (req, res) =>
  res.json(await svc.removeDocument(req.user, req.validatedParams.id, req.validatedParams.docId, req)));

// Staff accounts (owner only, checked in the service)
mountStaffRoutes(router, 'training_provider', 'training.manage_own');

// PESO verification
router.get('/', requirePermission('provider.verify'), validate({ query: v.providerList }), async (req, res) =>
  res.json(await svc.listForVerification(req.validatedQuery)));
router.post('/:id/decision', requirePermission('provider.verify'), validate({ params: uuidParam, body: v.providerDecision }), async (req, res) =>
  res.json(await svc.decide(req.user, req.validatedParams.id, req.body, req)));

// Members or verifiers (checked in the service)
router.get('/:id', validate({ params: uuidParam }), async (req, res) => res.json(await svc.getProvider(req.user, req.validatedParams.id)));

module.exports = router;
