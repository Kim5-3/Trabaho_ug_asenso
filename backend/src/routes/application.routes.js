'use strict';
const { Router } = require('express');
const v = require('../validators/vacancy.validators');
const { uuidParam } = require('../validators/common');
const svc = require('../services/application.service');
const { validate } = require('../middleware/validate');
const { authenticate, requirePermission } = require('../middleware/auth');

const router = Router();
router.use(authenticate);

router.get('/mine', requirePermission('jobs.apply'), validate({ query: v.applicationsQuery }), async (req, res) =>
  res.json(await svc.listMine(req.user.id, req.validatedQuery)));
router.post('/:id/withdraw', requirePermission('jobs.apply'), validate({ params: uuidParam }), async (req, res) =>
  res.json(await svc.withdraw(req.user, req.validatedParams.id)));
router.patch('/:id/status', requirePermission('applicants.review_own'), validate({ params: uuidParam, body: v.applicationStatus }), async (req, res) =>
  res.json(await svc.changeStatus(req.user, req.validatedParams.id, req.body, req)));
router.get('/:id/applicant', requirePermission('applicants.review_own'), validate({ params: uuidParam }), async (req, res) =>
  res.json(await svc.applicantProfile(req.user, req.validatedParams.id, req)));
router.get('/:id', validate({ params: uuidParam }), async (req, res) => res.json(await svc.getApplication(req.user, req.validatedParams.id)));

module.exports = router;
