'use strict';
/** Staff management routes shared by businesses and training providers; the owner check is in orgStaff.service. */
const v = require('../validators/orgStaff.validators');
const { uuidParam } = require('../validators/common');
const svc = require('../services/orgStaff.service');
const { validate } = require('../middleware/validate');
const { requirePermission } = require('../middleware/auth');

function mountStaffRoutes(router, kind, permission) {
  const allowed = requirePermission(permission);
  router.post('/:id/staff', allowed, validate({ params: uuidParam, body: v.invite }), async (req, res) =>
    res.status(201).json(await svc.invite(req.user, kind, req.validatedParams.id, req.body, req)));
  router.post('/:id/staff/:userId/setup-link', allowed, validate({ params: v.memberParams }), async (req, res) =>
    res.json(await svc.resendInvite(req.user, kind, req.validatedParams.id, req.validatedParams.userId, req)));
  router.post('/:id/staff/:userId/make-owner', allowed, validate({ params: v.memberParams }), async (req, res) =>
    res.json(await svc.transferOwnership(req.user, kind, req.validatedParams.id, req.validatedParams.userId, req)));
  router.delete('/:id/staff/:userId', allowed, validate({ params: v.memberParams }), async (req, res) =>
    res.json(await svc.remove(req.user, kind, req.validatedParams.id, req.validatedParams.userId, req)));
}

module.exports = { mountStaffRoutes };
