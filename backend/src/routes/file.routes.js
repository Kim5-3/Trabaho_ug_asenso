'use strict';
const { Router } = require('express');
const { uuidParam } = require('../validators/common');
const { getFileForDownload } = require('../services/file.service');
const { validate } = require('../middleware/validate');
const { authenticate } = require('../middleware/auth');

const router = Router();

/** Authorised download. Always served as an attachment so the browser never renders it inline. */
router.get('/:id/download', authenticate, validate({ params: uuidParam }), async (req, res) => {
  const { file, absolutePath } = await getFileForDownload(req.user, req.validatedParams.id, req);
  res.set('Cache-Control', 'private, no-store');
  res.set('Access-Control-Expose-Headers', 'Content-Disposition');
  res.attachment(file.original_name);
  res.type(file.mime_type);
  res.sendFile(absolutePath, (err) => {
    if (err && !res.headersSent) res.status(404).json({ error: { code: 'NOT_FOUND', message: 'File is no longer available' } });
  });
});

module.exports = router;
