'use strict';
const crypto = require('node:crypto');
const fs = require('node:fs/promises');
const path = require('node:path');
const multer = require('multer');
const config = require('../config');
const { query } = require('../db/pool');
const logger = require('../utils/logger');
const { audit } = require('./audit.service');
const { badRequest, notFound } = require('../utils/errors');

// Allowed types are detected from the file's first bytes, never from its name or the browser's claim.
const SIGNATURES = [
  { mime: 'application/pdf', ext: 'pdf', test: (b) => b.subarray(0, 5).toString('latin1') === '%PDF-' },
  { mime: 'image/png', ext: 'png', test: (b) => b.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) },
  { mime: 'image/jpeg', ext: 'jpg', test: (b) => b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff },
];

/** Multer middleware: one file in field "file", held in memory (max size from config) until validated. */
const singleUpload = multer({
  storage: multer.memoryStorage(),
  limits: { fileSize: config.uploads.maxBytes, files: 1, fields: 10 },
}).single('file');

function detectType(buffer) {
  return SIGNATURES.find((s) => buffer.length >= 8 && s.test(buffer)) || null;
}

function safeOriginalName(name) {
  const base = path.basename(String(name || 'file')).replace(/[^\w.\- ()]+/g, '_').slice(0, 200);
  return base || 'file';
}

/**
 * Validate and persist an uploaded file. Returns the files row.
 * @param {import('pg').PoolClient|{query:Function}} runner
 */
async function storeUpload(runner, { file, ownerUserId, purpose }) {
  if (!file || !file.buffer?.length) throw badRequest('Please attach a file');
  const type = detectType(file.buffer);
  if (!type) throw badRequest('Only PDF, JPG and PNG files are accepted');

  const storedName = `${crypto.randomUUID()}.${type.ext}`;
  const sha256 = crypto.createHash('sha256').update(file.buffer).digest('hex');
  await fs.mkdir(config.uploads.dir, { recursive: true });
  const fullPath = path.join(config.uploads.dir, storedName);
  await fs.writeFile(fullPath, file.buffer, { flag: 'wx' });
  try {
    const { rows } = await runner.query(
      `INSERT INTO files (owner_user_id, purpose, original_name, stored_name, mime_type, size_bytes, sha256)
       VALUES ($1, $2, $3, $4, $5, $6, $7) RETURNING id, original_name, mime_type, size_bytes, created_at`,
      [ownerUserId, purpose, safeOriginalName(file.originalname), storedName, type.mime, file.buffer.length, sha256]
    );
    return rows[0];
  } catch (err) {
    await fs.unlink(fullPath).catch(() => {});
    throw err;
  }
}

/** Delete files rows (inside the caller's transaction). Returns stored names to remove from disk after commit. */
async function deleteFileRows(runner, ids) {
  const list = ids.filter(Boolean);
  if (!list.length) return [];
  const { rows } = await runner.query('DELETE FROM files WHERE id = ANY($1::uuid[]) RETURNING stored_name', [list]);
  return rows.map((r) => r.stored_name);
}

/** Remove stored files from disk (after the transaction that deleted their rows committed). Returns the failure count. */
async function removeStoredFiles(names) {
  let failed = 0;
  for (const name of names) {
    try {
      await fs.unlink(path.join(config.uploads.dir, path.basename(name)));
    } catch (err) {
      if (err.code !== 'ENOENT') {
        failed += 1;
        logger.error({ err, name }, 'Could not delete a stored file');
      }
    }
  }
  return failed;
}

/**
 * Who may download a file: its owner; staff reviewing the organisation it was submitted for; staff with access to the
 * resident whose certificate it is (PESO city-wide, barangay personnel for their barangays); livelihood officers for
 * documents attached to a livelihood application. Employers never get residents' files.
 */
async function canAccessFile(user, fileRow) {
  if (fileRow.owner_user_id === user.id) return true;
  if (fileRow.purpose === 'certificate') {
    // A training completion certificate is also open to the provider that issued it.
    const { rows: training } = await query(
      'SELECT program_id FROM training_enrollments WHERE certificate_file_id = $1', [fileRow.id]);
    if (training[0]) {
      const { isProviderMemberOfProgram } = require('./trainingProgram.service');
      if (await isProviderMemberOfProgram(user.id, training[0].program_id)) return true;
    }
    if (!user.permissions.has('resident.read_scoped')) return false;
    const { rows } = await query(
      `SELECT rp.barangay_id FROM resident_profiles rp
        WHERE rp.user_id IN (SELECT resident_id FROM certifications WHERE file_id = $1
                             UNION SELECT resident_id FROM training_enrollments WHERE certificate_file_id = $1)`,
      [fileRow.id]
    );
    if (!rows[0]) return false;
    const { staffBarangayScope } = require('./resident.service'); // lazy: resident.service uses this module
    const scope = await staffBarangayScope(user);
    return !scope || scope.includes(rows[0].barangay_id);
  }
  if (fileRow.purpose === 'requirement') {
    const { rowCount } = await query('SELECT 1 FROM livelihood_application_documents WHERE file_id = $1', [fileRow.id]);
    if (!rowCount) return false;
    if (user.permissions.has('livelihood.manage')) return true;
    // Staff who keep a staff-managed resident's records (in their barangays) open the documents they keep for them.
    if (!user.permissions.has('resident.assist_encode')) return false;
    const { rows: [owner] } = await query(
      `SELECT rp.barangay_id FROM users u JOIN resident_profiles rp ON rp.user_id = u.id
        WHERE u.id = $1 AND u.password_hash = '!assisted' AND u.deleted_at IS NULL`, [fileRow.owner_user_id]);
    if (!owner) return false;
    const { staffBarangayScope } = require('./resident.service');
    const scope = await staffBarangayScope(user);
    return !scope || scope.includes(owner.barangay_id);
  }
  const { rows } = await query(
    `SELECT vd.business_id, vd.training_provider_id FROM verification_documents vd WHERE vd.file_id = $1`,
    [fileRow.id]
  );
  for (const r of rows) {
    if (r.business_id) {
      if (user.permissions.has('business.verify')) return true;
      const m = await query('SELECT 1 FROM employer_members WHERE business_id = $1 AND user_id = $2', [r.business_id, user.id]);
      if (m.rowCount) return true;
    }
    if (r.training_provider_id) {
      if (user.permissions.has('provider.verify')) return true;
      const m = await query('SELECT 1 FROM provider_members WHERE provider_id = $1 AND user_id = $2', [r.training_provider_id, user.id]);
      if (m.rowCount) return true;
    }
  }
  return false;
}

async function getFileForDownload(user, fileId, req) {
  const { rows } = await query('SELECT * FROM files WHERE id = $1 AND deleted_at IS NULL', [fileId]);
  const file = rows[0];
  // Same response for "missing" and "not allowed" so file ids cannot be probed.
  if (!file || !(await canAccessFile(user, file))) throw notFound('File not found');
  // Staff opening someone else's personal document is recorded, like viewing a resident record.
  if (file.owner_user_id !== user.id && file.purpose !== 'verification_document') {
    await audit({ actorId: user.id, action: 'file.download', entityType: 'file', entityId: file.id, req,
      details: { purpose: file.purpose, owner_user_id: file.owner_user_id } });
  }
  return { file, absolutePath: path.join(config.uploads.dir, file.stored_name) };
}

module.exports = { singleUpload, storeUpload, getFileForDownload, detectType, deleteFileRows, removeStoredFiles };
