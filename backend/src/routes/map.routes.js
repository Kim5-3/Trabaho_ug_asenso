'use strict';
const { Router } = require('express');
const v = require('../validators/map.validators');
const { z, uuidParam } = require('../validators/common');
const svc = require('../services/map.service');
const { validate } = require('../middleware/validate');
const { authenticate, requirePermission } = require('../middleware/auth');

const router = Router();
const manage = [authenticate, requirePermission('locations.manage')];

// Map layers (verified pins only), for signed-in accounts.
router.get('/features', authenticate, validate({ query: v.features }), async (req, res) => res.json(await svc.features(req.validatedQuery)));

// Pin verification queue
router.get('/pins/pending', ...manage, validate({ query: v.pendingPins }), async (req, res) => res.json(await svc.pendingPins(req.validatedQuery)));
router.post('/pins/decision', ...manage, validate({ body: v.pinDecision }), async (req, res) => res.json(await svc.decidePin(req.user, req.body, req)));

// Service locations
router.get('/service-locations', ...manage, async (req, res) => res.json(await svc.listServiceLocations()));
router.post('/service-locations', ...manage, validate({ body: v.serviceLocation }), async (req, res) =>
  res.status(201).json(await svc.createServiceLocation(req.user, req.body, req)));
router.put('/service-locations/:id', ...manage, validate({ params: uuidParam, body: v.serviceLocation }), async (req, res) =>
  res.json(await svc.updateServiceLocation(req.user, req.validatedParams.id, req.body, req)));

// Barangay counts and centroids
router.get('/barangays', authenticate, requirePermission('analytics.view_citywide', 'analytics.view_barangay'), validate({ query: v.barangayQuery }),
  async (req, res) => res.json(await svc.barangayStats(req.user, req.validatedQuery)));
router.put('/barangays/:id/centroid', authenticate, requirePermission('reference.manage'),
  validate({ params: z.object({ id: z.coerce.number().int().positive() }), body: v.centroid }),
  async (req, res) => res.json(await svc.setCentroid(req.user, req.validatedParams.id, req.body, req)));

module.exports = router;
