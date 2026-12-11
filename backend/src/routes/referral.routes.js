'use strict';
const { Router } = require('express');
const v = require('../validators/referral.validators');
const { uuidParam } = require('../validators/common');
const svc = require('../services/referral.service');
const { validate } = require('../middleware/validate');
const { authenticate, requirePermission } = require('../middleware/auth');

const router = Router();
const staff = [authenticate, requirePermission('referrals.create', 'referrals.manage')];
const resident = [authenticate, requirePermission('jobs.apply')];

// Any signed-in account (the receiving employer/office) checks a slip code. Reveals no personal details.
router.get('/verify/:ref', authenticate, validate({ params: v.referenceParam }), async (req, res) => res.json(await svc.verifyReference(req.validatedParams.ref)));

// Resident
router.get('/mine', ...resident, validate({ query: v.myReferrals }), async (req, res) => res.json(await svc.listMine(req.user.id, req.validatedQuery)));
router.get('/mine/:id', ...resident, validate({ params: uuidParam }), async (req, res) => res.json(await svc.getMine(req.user, req.validatedParams.id)));
router.post('/mine/:id/acknowledge', ...resident, validate({ params: uuidParam }), async (req, res) =>
  res.json(await svc.acknowledge(req.user, req.validatedParams.id)));

// Slip: the resident or staff who can see the referral.
router.get('/:id/slip', authenticate, validate({ params: uuidParam }), async (req, res) => res.json(await svc.getSlip(req.user, req.validatedParams.id, req)));

// Staff
router.get('/', ...staff, validate({ query: v.referralList }), async (req, res) => res.json(await svc.listForStaff(req.user, req.validatedQuery)));
router.post('/', authenticate, requirePermission('referrals.create'), validate({ body: v.createReferral }), async (req, res) =>
  res.status(201).json(await svc.createReferral(req.user, req.body, req)));
router.get('/:id', ...staff, validate({ params: uuidParam }), async (req, res) => res.json(await svc.getForStaff(req.user, req.validatedParams.id, req)));
router.post('/:id/status', ...staff, validate({ params: uuidParam, body: v.referralStatus }), async (req, res) =>
  res.json(await svc.changeStatus(req.user, req.validatedParams.id, req.body, req)));

module.exports = router;
