'use strict';
const { Router } = require('express');
const v = require('../validators/referral.validators');
const { uuidParam } = require('../validators/common');
const svc = require('../services/outcome.service');
const { validate } = require('../middleware/validate');
const { authenticate, requirePermission } = require('../middleware/auth');

const router = Router();
const officer = [authenticate, requirePermission('outcomes.manage')];
const resident = [authenticate, requirePermission('jobs.apply')];

router.get('/mine', ...resident, async (req, res) => res.json(await svc.listMine(req.user.id)));
router.post('/mine', ...resident, validate({ body: v.selfReport }), async (req, res) => res.status(201).json(await svc.reportOwn(req.user, req.body, req)));

router.get('/', ...officer, validate({ query: v.outcomeList }), async (req, res) => res.json(await svc.listForStaff(req.validatedQuery)));
router.post('/', ...officer, validate({ body: v.recordOutcome }), async (req, res) => res.status(201).json(await svc.record(req.user, req.body, req)));
router.post('/:id/review', ...officer, validate({ params: uuidParam, body: v.reviewOutcome }), async (req, res) =>
  res.json(await svc.review(req.user, req.validatedParams.id, req.body, req)));

module.exports = router;
