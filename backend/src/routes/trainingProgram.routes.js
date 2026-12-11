'use strict';
const { Router } = require('express');
const v = require('../validators/training.validators');
const { uuidParam } = require('../validators/common');
const svc = require('../services/trainingProgram.service');
const enrollments = require('../services/enrollment.service');
const { validate } = require('../middleware/validate');
const { authenticate, requirePermission } = require('../middleware/auth');

const router = Router();

// Search (any signed-in account).
router.get('/', authenticate, validate({ query: v.programSearch }), async (req, res) => res.json(await svc.searchPublic(req.validatedQuery)));

// Provider
router.get('/mine', authenticate, requirePermission('training.manage_own'), validate({ query: v.programMine }), async (req, res) =>
  res.json(await svc.listMine(req.user.id, req.validatedQuery)));
router.post('/', authenticate, requirePermission('training.manage_own'), validate({ body: v.createProgram }), async (req, res) =>
  res.status(201).json(await svc.createProgram(req.user, req.body, req)));
router.put('/:id', authenticate, requirePermission('training.manage_own'), validate({ params: uuidParam, body: v.updateProgram }), async (req, res) =>
  res.json(await svc.updateProgram(req.user, req.validatedParams.id, req.body, req)));
router.post('/:id/submit', authenticate, requirePermission('training.manage_own'), validate({ params: uuidParam }), async (req, res) =>
  res.json(await svc.submitProgram(req.user, req.validatedParams.id, req)));
router.post('/:id/close', authenticate, requirePermission('training.manage_own'), validate({ params: uuidParam }), async (req, res) =>
  res.json(await svc.closeProgram(req.user, req.validatedParams.id, req)));
router.delete('/:id', authenticate, requirePermission('training.manage_own'), validate({ params: uuidParam }), async (req, res) => {
  await svc.deleteProgram(req.user, req.validatedParams.id, req);
  res.status(204).end();
});
router.get('/:id/enrollments', authenticate, requirePermission('enrollments.review_own'),
  validate({ params: uuidParam, query: v.enrollmentsQuery }), async (req, res) =>
    res.json(await enrollments.listForProgram(req.user, req.validatedParams.id, req.validatedQuery)));

// PESO review
router.get('/review/queue', authenticate, requirePermission('training.approve'), validate({ query: v.programQueue }), async (req, res) =>
  res.json(await svc.reviewQueue(req.validatedQuery)));
router.post('/:id/review', authenticate, requirePermission('training.approve'), validate({ params: uuidParam, body: v.programReview }), async (req, res) =>
  res.json(await svc.reviewProgram(req.user, req.validatedParams.id, req.body, req)));

// Resident
router.post('/:id/enroll', authenticate, requirePermission('training.apply'), validate({ params: uuidParam, body: v.enroll }), async (req, res) =>
  res.status(201).json(await enrollments.apply(req.user, req.validatedParams.id, req.body)));

// Detail (signed-in): visible programmes; owner/reviewers see more.
router.get('/:id', authenticate, validate({ params: uuidParam }), async (req, res) =>
  res.json(await svc.getProgram(req.user, req.validatedParams.id)));

module.exports = router;
