'use strict';
const { Router } = require('express');
const { z, id } = require('../validators/common');
const svc = require('../services/skillsGap.service');
const { validate } = require('../middleware/validate');
const { authenticate, requirePermission } = require('../middleware/auth');

const router = Router();
router.use(authenticate);

router.get('/me', requirePermission('recommendations.view_own'), validate({ query: z.object({ vacancyId: z.uuid().optional() }) }), async (req, res) =>
  res.json(await svc.residentGap(req.user.id, req.validatedQuery)));

router.get('/overview', requirePermission('analytics.view_citywide', 'analytics.view_barangay'),
  validate({ query: z.object({ barangayId: id.optional() }) }), async (req, res) =>
    res.json(await svc.overview(req.user, req.validatedQuery)));

module.exports = router;
