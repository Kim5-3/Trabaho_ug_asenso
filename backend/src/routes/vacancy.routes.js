'use strict';
const { Router } = require('express');
const v = require('../validators/vacancy.validators');
const { uuidParam } = require('../validators/common');
const svc = require('../services/vacancy.service');
const apps = require('../services/application.service');
const { validate } = require('../middleware/validate');
const { authenticate, requirePermission } = require('../middleware/auth');

const router = Router();

// Signed-out visitors only see how many vacancies are open; browsing listings needs an account.
router.get('/open-count', async (_req, res) => res.json(await svc.openCount()));

// Search (any signed-in account).
router.get('/', authenticate, validate({ query: v.publicSearch }), async (req, res) => res.json(await svc.searchPublic(req.validatedQuery)));

// Employer
router.get('/mine', authenticate, requirePermission('jobs.manage_own'), validate({ query: v.mineQuery }), async (req, res) =>
  res.json(await svc.listMine(req.user.id, req.validatedQuery)));
router.post('/', authenticate, requirePermission('jobs.manage_own'), validate({ body: v.createVacancy }), async (req, res) =>
  res.status(201).json(await svc.createVacancy(req.user, req.body, req)));
router.put('/:id', authenticate, requirePermission('jobs.manage_own'), validate({ params: uuidParam, body: v.updateVacancy }), async (req, res) =>
  res.json(await svc.updateVacancy(req.user, req.validatedParams.id, req.body, req)));
router.post('/:id/submit', authenticate, requirePermission('jobs.manage_own'), validate({ params: uuidParam }), async (req, res) =>
  res.json(await svc.submitVacancy(req.user, req.validatedParams.id, req)));
router.post('/:id/close', authenticate, requirePermission('jobs.manage_own'), validate({ params: uuidParam }), async (req, res) =>
  res.json(await svc.closeVacancy(req.user, req.validatedParams.id, req)));
router.delete('/:id', authenticate, requirePermission('jobs.manage_own'), validate({ params: uuidParam }), async (req, res) => {
  await svc.deleteVacancy(req.user, req.validatedParams.id, req);
  res.status(204).end();
});
router.get('/:id/applications', authenticate, requirePermission('applicants.review_own'),
  validate({ params: uuidParam, query: v.applicationsQuery }), async (req, res) =>
    res.json(await apps.listForVacancy(req.user, req.validatedParams.id, req.validatedQuery)));

// PESO review
router.get('/review/queue', authenticate, requirePermission('jobs.approve'), validate({ query: v.reviewQueue }), async (req, res) =>
  res.json(await svc.reviewQueue(req.validatedQuery)));
router.post('/:id/review', authenticate, requirePermission('jobs.approve'), validate({ params: uuidParam, body: v.review }), async (req, res) =>
  res.json(await svc.reviewVacancy(req.user, req.validatedParams.id, req.body, req)));

// Resident
router.post('/:id/apply', authenticate, requirePermission('jobs.apply'), validate({ params: uuidParam, body: v.apply }), async (req, res) =>
  res.status(201).json(await apps.apply(req.user, req.validatedParams.id, req.body)));

// Detail (signed-in): visible listings; members/reviewers see more.
router.get('/:id', authenticate, validate({ params: uuidParam }), async (req, res) =>
  res.json(await svc.getVacancy(req.user, req.validatedParams.id)));

module.exports = router;
