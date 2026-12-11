'use strict';
const { Router } = require('express');
const v = require('../validators/analytics.validators');
const svc = require('../services/analytics.service');
const { validate } = require('../middleware/validate');
const { authenticate, requirePermission } = require('../middleware/auth');

const router = Router();
router.use(authenticate, requirePermission('analytics.view_citywide', 'analytics.view_barangay'));

router.get('/overview', validate({ query: v.overview }), async (req, res) => res.json(await svc.overview(req.user, req.validatedQuery)));
router.get('/trends', validate({ query: v.trends }), async (req, res) => res.json(await svc.trends(req.user, req.validatedQuery)));

module.exports = router;
