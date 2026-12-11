'use strict';
/** PESO's certificate lists (certificates.verify). Decisions: POST /api/residents/:id/certifications/:certId/decision. */
const { Router } = require('express');
const v = require('../validators/certificate.validators');
const svc = require('../services/certificate.service');
const { validate } = require('../middleware/validate');
const { authenticate, requirePermission } = require('../middleware/auth');

const router = Router();
router.use(authenticate, requirePermission('certificates.verify'));

router.get('/residents', validate({ query: v.residentList }), async (req, res) =>
  res.json(await svc.listResidentCertificates(req.user, req.validatedQuery)));

router.get('/training', validate({ query: v.trainingList }), async (req, res) =>
  res.json(await svc.listTrainingCertificates(req.user, req.validatedQuery)));

module.exports = router;
