'use strict';
const { Router } = require('express');
const v = require('../validators/training.validators');
const { uuidParam } = require('../validators/common');
const svc = require('../services/enrollment.service');
const { validate } = require('../middleware/validate');
const { authenticate, requirePermission } = require('../middleware/auth');
const { singleUpload } = require('../services/file.service');

const router = Router();
router.use(authenticate);

router.get('/mine', requirePermission('training.apply'), validate({ query: v.enrollmentsQuery }), async (req, res) =>
  res.json(await svc.listMine(req.user.id, req.validatedQuery)));
router.post('/:id/withdraw', requirePermission('training.apply'), validate({ params: uuidParam }), async (req, res) =>
  res.json(await svc.withdraw(req.user, req.validatedParams.id)));
router.patch('/:id/status', requirePermission('enrollments.review_own'), validate({ params: uuidParam, body: v.enrollmentStatus }), async (req, res) =>
  res.json(await svc.changeStatus(req.user, req.validatedParams.id, req.body, req)));
// Completion certificate (PDF, JPG or PNG), uploaded by the provider once the enrollee completed the training.
router.post('/:id/certificate', requirePermission('enrollments.review_own'), singleUpload, validate({ params: uuidParam }), async (req, res) =>
  res.status(201).json(await svc.attachCertificate(req.user, req.validatedParams.id, req.file, req)));
router.delete('/:id/certificate', requirePermission('enrollments.review_own'), validate({ params: uuidParam }), async (req, res) =>
  res.json(await svc.removeCertificate(req.user, req.validatedParams.id, req)));
router.get('/:id', validate({ params: uuidParam }), async (req, res) => res.json(await svc.getEnrollment(req.user, req.validatedParams.id)));

module.exports = router;
