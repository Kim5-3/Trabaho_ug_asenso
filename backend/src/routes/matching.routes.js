'use strict';
const { Router } = require('express');
const v = require('../validators/matching.validators');
const { uuidParam } = require('../validators/common');
const svc = require('../services/matching.service');
const { validate } = require('../middleware/validate');
const { authenticate, requirePermission } = require('../middleware/auth');

const router = Router();
router.use(authenticate);

// Resident: own recommendations and per-vacancy explanation.
router.get('/me/jobs', requirePermission('recommendations.view_own'), validate({ query: v.recommendationsQuery }), async (req, res) =>
  res.json(await svc.recommendForResident(req.user.id, req.validatedQuery)));
router.get('/me/jobs/:id', requirePermission('recommendations.view_own'), validate({ params: uuidParam }), async (req, res) =>
  res.json(await svc.matchVacancyForResident(req.user.id, req.validatedParams.id)));

// PESO / barangay personnel (scoped): residents who fit an open vacancy — to support referrals. Never employers.
router.get('/vacancies/:id/candidates', requirePermission('referrals.create'), validate({ params: uuidParam }), async (req, res) =>
  res.json(await svc.candidatesForVacancy(req.user, req.validatedParams.id, req)));

// Configuration. Reading is open to anyone signed in (transparency: weights are shown with every explanation).
router.get('/settings', async (req, res) => res.json(await svc.getSettings()));
router.put('/settings', requirePermission('matching.configure'), validate({ body: v.settings }), async (req, res) =>
  res.json(await svc.updateSettings(req.user, req.body, req)));

// Experimental KNN (optional Python service): status and aggregate comparison, admin only.
router.get('/knn/status', requirePermission('matching.configure'), async (req, res) => res.json(await svc.knnStatus()));
router.post('/evaluate', requirePermission('matching.configure'), validate({ body: v.evaluate }), async (req, res) =>
  res.json(await svc.evaluateMethods(req.user, req.body, req)));

module.exports = router;
