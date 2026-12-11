'use strict';
const { Router } = require('express');
const v = require('../validators/resident.validators');
const { z } = require('zod');
const svc = require('../services/resident.service');
const assisted = require('../services/assisted.service');
const { validate } = require('../middleware/validate');
const { authenticate, requirePermission, requireRole } = require('../middleware/auth');
const { singleUpload } = require('../services/file.service');

const router = Router();
router.use(authenticate);

// ---------- A resident's own profile ----------
const me = Router();
me.use(requireRole('resident'));

me.get('/', async (req, res) => res.json(await svc.getOwnProfile(req.user.id)));
me.put('/', validate({ body: v.updateProfile }), async (req, res) => res.json(await svc.updateProfile(req.user.id, req.body)));
me.put('/skills', validate({ body: v.skills }), async (req, res) => res.json(await svc.replaceSkills(req.user.id, req.body.skills)));
me.put('/preferred-categories', validate({ body: v.preferredCategories }), async (req, res) =>
  res.json(await svc.replacePreferredCategories(req.user.id, req.body.categoryIds)));

for (const [path, kind, schema] of [
  ['education', 'education', v.education],
  ['experience', 'experience', v.experience],
  ['certifications', 'certifications', v.certification],
]) {
  me.post(`/${path}`, validate({ body: schema }), async (req, res) =>
    res.status(201).json(await svc.createChild(kind, req.user.id, req.body)));
  me.put(`/${path}/:id`, validate({ params: v.uuidParam, body: schema }), async (req, res) =>
    res.json(await svc.updateChild(kind, req.user.id, req.validatedParams.id, req.body)));
  me.delete(`/${path}/:id`, validate({ params: v.uuidParam }), async (req, res) =>
    res.json(await svc.deleteChild(kind, req.user.id, req.validatedParams.id)));
}

// Scanned copy of a certificate (PDF, JPG or PNG).
me.post('/certifications/:id/file', singleUpload, validate({ params: v.uuidParam }), async (req, res) =>
  res.status(201).json(await svc.attachCertificateFile(req.user.id, req.validatedParams.id, req.file)));
me.delete('/certifications/:id/file', validate({ params: v.uuidParam }), async (req, res) =>
  res.json(await svc.removeCertificateFile(req.user.id, req.validatedParams.id)));

router.use('/me/profile', me);

// ---------- Staff access (PESO: city-wide; barangay personnel: assigned barangays only) ----------
router.get('/', requirePermission('resident.read_scoped'), validate({ query: v.staffList }), async (req, res) =>
  res.json(await svc.listResidentsForStaff(req.user, req.validatedQuery)));

// The barangays this staff member works with (null = city-wide), e.g. to offer only those in forms.
router.get('/scope', requirePermission('resident.read_scoped'), async (req, res) => {
  const barangayIds = await svc.staffBarangayScope(req.user);
  res.json({ scope: barangayIds ? 'assigned_barangays' : 'citywide', barangayIds });
});

router.get('/:id', requirePermission('resident.read_scoped'), validate({ params: v.uuidParam }), async (req, res) =>
  res.json(await svc.getResidentForStaff(req.user, req.validatedParams.id, req)));

// ---------- Staff-assisted registration and staff-managed profiles (see assisted.service.js) ----------
const assist = requirePermission('resident.assist_encode');

router.post('/', assist, validate({ body: v.assistedRegister }), async (req, res) =>
  res.status(201).json(await assisted.registerAssisted(req.user, req.body, req)));

router.post('/:id/online-access', assist, validate({ params: v.uuidParam, body: v.onlineAccess }), async (req, res) =>
  res.json(await assisted.giveOnlineAccess(req.user, req.validatedParams.id, req.body, req)));

const managed = Router({ mergeParams: true });
managed.use(assist, validate({ params: v.uuidParam }));
const rid = (req) => req.validatedParams.id;

managed.put('/', validate({ body: v.updateProfile }), async (req, res) =>
  res.json(await assisted.updateManagedProfile(req.user, rid(req), req.body, req)));
managed.put('/skills', validate({ body: v.skills }), async (req, res) =>
  res.json(await assisted.editManaged(req.user, rid(req), 'skills', req, () => svc.replaceSkills(rid(req), req.body.skills))));
managed.put('/preferred-categories', validate({ body: v.preferredCategories }), async (req, res) =>
  res.json(await assisted.editManaged(req.user, rid(req), 'preferred_categories', req,
    () => svc.replacePreferredCategories(rid(req), req.body.categoryIds))));

const childParam = z.object({ id: z.uuid('Invalid id'), childId: z.uuid('Invalid id') });
for (const [path, kind, schema] of [
  ['education', 'education', v.education],
  ['experience', 'experience', v.experience],
  ['certifications', 'certifications', v.certification],
]) {
  managed.post(`/${path}`, validate({ body: schema }), async (req, res) =>
    res.status(201).json(await assisted.editManaged(req.user, rid(req), kind, req, () => svc.createChild(kind, rid(req), req.body))));
  managed.put(`/${path}/:childId`, validate({ params: childParam, body: schema }), async (req, res) =>
    res.json(await assisted.editManaged(req.user, rid(req), kind, req,
      () => svc.updateChild(kind, rid(req), req.validatedParams.childId, req.body))));
  managed.delete(`/${path}/:childId`, validate({ params: childParam }), async (req, res) =>
    res.json(await assisted.editManaged(req.user, rid(req), kind, req,
      () => svc.deleteChild(kind, rid(req), req.validatedParams.childId))));
}

managed.post('/certifications/:childId/file', singleUpload, validate({ params: childParam }), async (req, res) =>
  res.status(201).json(await assisted.editManaged(req.user, rid(req), 'certificate_file', req,
    () => svc.attachCertificateFile(rid(req), req.validatedParams.childId, req.file))));
managed.delete('/certifications/:childId/file', validate({ params: childParam }), async (req, res) =>
  res.json(await assisted.editManaged(req.user, rid(req), 'certificate_file', req,
    () => svc.removeCertificateFile(rid(req), req.validatedParams.childId))));

router.use('/:id/profile', managed);

// Livelihood applications of a staff-managed resident, made and kept up to date by staff (see assisted.service.js).
const lv = require('../validators/livelihood.validators');
const managedApp = z.object({ id: z.uuid('Invalid id'), appId: z.uuid('Invalid id') });
const managedDoc = managedApp.extend({ docId: z.uuid('Invalid id') });
const applyFor = lv.apply.extend({ programId: z.uuid('Choose a programme') });
const livelihoodFor = Router({ mergeParams: true });
livelihoodFor.use(assist);
livelihoodFor.get('/', validate({ params: v.uuidParam, query: lv.applicationsQuery }), async (req, res) =>
  res.json(await assisted.listManagedLivelihood(req.user, req.validatedParams.id, req.validatedQuery)));
livelihoodFor.post('/', validate({ params: v.uuidParam, body: applyFor }), async (req, res) =>
  res.status(201).json(await assisted.applyManagedLivelihood(req.user, req.validatedParams.id, req.body, req)));
livelihoodFor.get('/:appId', validate({ params: managedApp }), async (req, res) =>
  res.json(await assisted.getManagedLivelihood(req.user, req.validatedParams.id, req.validatedParams.appId)));
livelihoodFor.post('/:appId/withdraw', validate({ params: managedApp }), async (req, res) =>
  res.json(await assisted.withdrawManagedLivelihood(req.user, req.validatedParams.id, req.validatedParams.appId, req)));
livelihoodFor.post('/:appId/documents', singleUpload, validate({ params: managedApp, body: lv.documentUpload }), async (req, res) =>
  res.status(201).json(await assisted.addManagedLivelihoodDocument(req.user, req.validatedParams.id, req.validatedParams.appId,
    { label: req.body.label, file: req.file }, req)));
livelihoodFor.delete('/:appId/documents/:docId', validate({ params: managedDoc }), async (req, res) =>
  res.json(await assisted.removeManagedLivelihoodDocument(req.user, req.validatedParams.id, req.validatedParams.appId,
    req.validatedParams.docId, req)));
router.use('/:id/livelihood-applications', livelihoodFor);

// PESO verifies a resident's certificate (against the original or the issuer), or marks it not verified.
router.post('/:id/certifications/:childId/decision', requirePermission('certificates.verify'),
  validate({ params: childParam, body: v.certificateDecision }), async (req, res) =>
    res.json(await svc.decideCertificate(req.user, req.validatedParams.id, req.validatedParams.childId, req.body, req)));

module.exports = router;
