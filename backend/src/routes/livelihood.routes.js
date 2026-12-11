'use strict';
const { Router } = require('express');
const v = require('../validators/livelihood.validators');
const { uuidParam } = require('../validators/common');
const svc = require('../services/livelihood.service');
const apps = require('../services/livelihoodApplication.service');
const { validate } = require('../middleware/validate');
const { authenticate, requirePermission } = require('../middleware/auth');
const { singleUpload } = require('../services/file.service');

const router = Router();
const officer = [authenticate, requirePermission('livelihood.manage')];

// ---- providers (PESO-maintained directory)
router.get('/providers', ...officer, validate({ query: v.providerList }), async (req, res) => res.json(await svc.listProviders(req.validatedQuery)));
router.post('/providers', ...officer, validate({ body: v.provider }), async (req, res) =>
  res.status(201).json(await svc.createProvider(req.user, req.body, req)));
router.get('/providers/:id', ...officer, validate({ params: uuidParam }), async (req, res) => res.json(await svc.getProvider(req.validatedParams.id)));
router.put('/providers/:id', ...officer, validate({ params: uuidParam, body: v.provider }), async (req, res) =>
  res.json(await svc.updateProvider(req.user, req.validatedParams.id, req.body, req)));
router.post('/providers/:id/status', ...officer, validate({ params: uuidParam, body: v.providerStatus }), async (req, res) =>
  res.json(await svc.setProviderStatus(req.user, req.validatedParams.id, req.body, req)));

// ---- programmes
router.get('/programs', authenticate, validate({ query: v.programSearch }), async (req, res) => res.json(await svc.searchPublic(req.validatedQuery)));
router.get('/programs/manage', ...officer, validate({ query: v.programStaffList }), async (req, res) => res.json(await svc.listForStaff(req.validatedQuery)));
router.post('/programs', ...officer, validate({ body: v.createProgram }), async (req, res) =>
  res.status(201).json(await svc.createProgram(req.user, req.body, req)));
router.put('/programs/:id', ...officer, validate({ params: uuidParam, body: v.updateProgram }), async (req, res) =>
  res.json(await svc.updateProgram(req.user, req.validatedParams.id, req.body, req)));
router.post('/programs/:id/publish', ...officer, validate({ params: uuidParam }), async (req, res) =>
  res.json(await svc.publishProgram(req.user, req.validatedParams.id, req)));
router.post('/programs/:id/close', ...officer, validate({ params: uuidParam }), async (req, res) =>
  res.json(await svc.closeProgram(req.user, req.validatedParams.id, req)));
router.delete('/programs/:id', ...officer, validate({ params: uuidParam }), async (req, res) => {
  await svc.deleteProgram(req.user, req.validatedParams.id, req);
  res.status(204).end();
});
router.get('/programs/:id/applications', ...officer, validate({ params: uuidParam, query: v.applicationsQuery }), async (req, res) =>
  res.json(await apps.listForProgram(req.validatedParams.id, req.validatedQuery)));
router.post('/programs/:id/apply', authenticate, requirePermission('livelihood.apply'), validate({ params: uuidParam, body: v.apply }), async (req, res) =>
  res.status(201).json(await apps.apply(req.user, req.validatedParams.id, req.body)));
router.get('/programs/:id', authenticate, validate({ params: uuidParam }), async (req, res) =>
  res.json(await svc.getProgram(req.user, req.validatedParams.id)));

// ---- applications
router.get('/applications/mine', authenticate, requirePermission('livelihood.apply'), validate({ query: v.applicationsQuery }), async (req, res) =>
  res.json(await apps.listMine(req.user.id, req.validatedQuery)));
router.post('/applications/:id/withdraw', authenticate, requirePermission('livelihood.apply'), validate({ params: uuidParam }), async (req, res) =>
  res.json(await apps.withdraw(req.user, req.validatedParams.id)));
// Requirement documents (PDF, JPG or PNG), while the application is still being considered.
router.post('/applications/:id/documents', authenticate, requirePermission('livelihood.apply'), singleUpload,
  validate({ params: uuidParam, body: v.documentUpload }), async (req, res) =>
    res.status(201).json(await apps.addDocument(req.user, req.validatedParams.id, { label: req.body.label, file: req.file }, req)));
router.delete('/applications/:id/documents/:docId', authenticate, requirePermission('livelihood.apply'),
  validate({ params: v.documentParams }), async (req, res) =>
    res.json(await apps.removeDocument(req.user, req.validatedParams.id, req.validatedParams.docId, req)));
router.patch('/applications/:id/status', ...officer, validate({ params: uuidParam, body: v.applicationStatus }), async (req, res) =>
  res.json(await apps.changeStatus(req.user, req.validatedParams.id, req.body, req)));
router.get('/applications/:id', authenticate, validate({ params: uuidParam }), async (req, res) =>
  res.json(await apps.getApplication(req.user, req.validatedParams.id)));

module.exports = router;
