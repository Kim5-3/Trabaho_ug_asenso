'use strict';
/**
 * Training providers: registration by a provider account, verification documents, PESO verification.
 * A provider is managed by its members (provider_members): the owner who registered it, plus staff the owner invited
 * (see orgStaff.service). Only the owner edits the institution's details and documents.
 * The declared accreditation is never presented as accreditation until PESO has verified the provider.
 */
const fs = require('node:fs/promises');
const path = require('node:path');
const config = require('../config');
const { query, withTransaction } = require('../db/pool');
const { audit } = require('./audit.service');
const { storeUpload } = require('./file.service');
const { notifyUsers, notifyPermissionHolders } = require('./notification.service');
const { assertOwner, isMember, listMembers, memberIds } = require('./orgStaff.service');
const { notFound, forbidden, conflict, unprocessable } = require('../utils/errors');

const MAX_PROVIDERS_PER_USER = 3;
const MAX_DOCUMENTS = 15;
const IDENTITY_FIELDS = ['name', 'providerType', 'accreditationClaim', 'address', 'barangayId', 'municipality'];

const COLUMNS = {
  name: 'name', providerType: 'provider_type', accreditationClaim: 'accreditation_claim', description: 'description',
  contactEmail: 'contact_email', contactPhone: 'contact_phone', address: 'address', barangayId: 'barangay_id',
  municipality: 'municipality',
};

const SELECT_PROVIDER = `
  SELECT p.id, p.name, p.provider_type, p.accreditation_claim, p.description, p.contact_email, p.contact_phone,
         p.address, p.barangay_id, br.name AS barangay_name, p.municipality, p.location_verified,
         p.verification_status, p.verification_notes, p.verified_at, p.data_origin, p.created_at, p.updated_at, p.owner_user_id,
         CASE WHEN p.location IS NULL THEN NULL ELSE ST_Y(p.location::geometry) END AS latitude,
         CASE WHEN p.location IS NULL THEN NULL ELSE ST_X(p.location::geometry) END AS longitude
    FROM training_providers p LEFT JOIN barangays br ON br.id = p.barangay_id`;

const pointSql = (latIdx, lngIdx) =>
  `CASE WHEN $${latIdx}::float8 IS NULL THEN NULL ELSE ST_SetSRID(ST_MakePoint($${lngIdx}::float8, $${latIdx}::float8), 4326)::geography END`;

async function loadProvider(providerId) {
  const { rows } = await query(`${SELECT_PROVIDER} WHERE p.id = $1 AND p.deleted_at IS NULL`, [providerId]);
  if (!rows[0]) return null;
  const { rows: docs } = await query(
    `SELECT vd.id, vd.document_type, vd.review_status, vd.reviewed_at, vd.created_at,
            f.id AS file_id, f.original_name, f.mime_type, f.size_bytes
       FROM verification_documents vd JOIN files f ON f.id = vd.file_id
      WHERE vd.training_provider_id = $1 AND f.deleted_at IS NULL ORDER BY vd.created_at`,
    [providerId]
  );
  const { rows: owner } = await query('SELECT id, display_name, email FROM users WHERE id = $1', [rows[0].owner_user_id]);
  const members = await listMembers({ query }, 'training_provider', providerId);
  return { ...rows[0], documents: docs, owner: owner[0] ?? null, members };
}

/** Members and verifiers may view; others get 404. */
async function getProvider(user, providerId) {
  const p = await loadProvider(providerId);
  if (!p || !(user.permissions.has('provider.verify') || (await isMember({ query }, 'training_provider', providerId, user.id)))) {
    throw notFound('Training provider not found');
  }
  return p;
}

async function listMine(userId) {
  const { rows } = await query(
    `${SELECT_PROVIDER} JOIN provider_members pm ON pm.provider_id = p.id AND pm.user_id = $1
      WHERE p.deleted_at IS NULL ORDER BY p.created_at`, [userId]);
  return rows;
}

async function createProvider(user, data, req) {
  const providerId = await withTransaction(async (client) => {
    const { rows: c } = await client.query('SELECT count(*)::int AS n FROM training_providers WHERE owner_user_id = $1 AND deleted_at IS NULL', [user.id]);
    if (c[0].n >= MAX_PROVIDERS_PER_USER) throw forbidden(`An account can register up to ${MAX_PROVIDERS_PER_USER} training institutions`);
    const entries = Object.entries(COLUMNS);
    const n = entries.length;
    const { rows } = await client.query(
      `INSERT INTO training_providers (owner_user_id, ${entries.map(([, col]) => col).join(', ')}, location)
       VALUES ($1, ${entries.map((_, i) => `$${i + 2}`).join(', ')}, ${pointSql(n + 2, n + 3)}) RETURNING id`,
      [user.id, ...entries.map(([k]) => data[k] ?? null), data.latitude ?? null, data.longitude ?? null]
    );
    const id = rows[0].id;
    await client.query('INSERT INTO provider_members (provider_id, user_id, is_owner) VALUES ($1, $2, true)', [id, user.id]);
    await audit({ actorId: user.id, action: 'provider.register', entityType: 'training_provider', entityId: id, req }, client);
    await notifyPermissionHolders('provider.verify', {
      type: 'admin_alert', title: 'New training provider awaiting verification',
      body: `${data.name} registered and is waiting for verification.`, link: `/app/verification/providers/${id}`,
    }, client);
    return id;
  });
  return loadProvider(providerId);
}

async function updateProvider(user, providerId, data, req) {
  await withTransaction(async (client) => {
    const { rows } = await client.query(
      `SELECT p.*, CASE WHEN p.location IS NULL THEN NULL ELSE ST_Y(p.location::geometry) END AS lat,
              CASE WHEN p.location IS NULL THEN NULL ELSE ST_X(p.location::geometry) END AS lng
         FROM training_providers p WHERE id = $1 AND deleted_at IS NULL FOR UPDATE`,
      [providerId]
    );
    const current = rows[0];
    if (!current) throw notFound('Training provider not found');
    await assertOwner(client, 'training_provider', providerId, user.id, 'edit its details');
    if (current.verification_status === 'suspended') throw forbidden('This institution is suspended. Please contact the PESO office.');

    const identityChanged = IDENTITY_FIELDS.some((k) => String(data[k] ?? '') !== String(current[COLUMNS[k]] ?? ''));
    const locationChanged = (data.latitude ?? null) !== (current.lat ?? null) || (data.longitude ?? null) !== (current.lng ?? null);
    let status = current.verification_status;
    if (status === 'rejected' || (status === 'verified' && identityChanged)) status = 'pending';

    const entries = Object.entries(COLUMNS);
    const n = entries.length;
    await client.query(
      `UPDATE training_providers SET ${entries.map(([, col], i) => `${col} = $${i + 2}`).join(', ')},
              location = ${pointSql(n + 2, n + 3)},
              location_verified = CASE WHEN $${n + 4}::boolean THEN false ELSE location_verified END,
              verification_status = $${n + 5}::text,
              verified_by = CASE WHEN $${n + 5}::text = 'pending' THEN NULL ELSE verified_by END,
              verified_at = CASE WHEN $${n + 5}::text = 'pending' THEN NULL ELSE verified_at END
        WHERE id = $1`,
      [providerId, ...entries.map(([k]) => data[k] ?? null), data.latitude ?? null, data.longitude ?? null, locationChanged, status]
    );
    await audit({
      actorId: user.id, action: 'provider.update', entityType: 'training_provider', entityId: providerId, req,
      details: { status_before: current.verification_status, status_after: status, identity_changed: identityChanged, location_changed: locationChanged },
    }, client);
    if (status === 'pending' && current.verification_status !== 'pending') {
      await notifyPermissionHolders('provider.verify', {
        type: 'admin_alert', title: 'Training provider resubmitted for verification',
        body: `${data.name} updated its details and needs verification again.`, link: `/app/verification/providers/${providerId}`,
      }, client);
    }
  });
  return loadProvider(providerId);
}

async function addDocument(user, providerId, { documentType, file }, req) {
  await withTransaction(async (client) => {
    const { rows } = await client.query('SELECT verification_status FROM training_providers WHERE id = $1 AND deleted_at IS NULL', [providerId]);
    if (!rows[0]) throw notFound('Training provider not found');
    await assertOwner(client, 'training_provider', providerId, user.id, 'manage its documents');
    if (rows[0].verification_status === 'suspended') throw forbidden('This institution is suspended. Please contact the PESO office.');
    const { rows: c } = await client.query('SELECT count(*)::int AS n FROM verification_documents WHERE training_provider_id = $1', [providerId]);
    if (c[0].n >= MAX_DOCUMENTS) throw conflict(`An institution can have up to ${MAX_DOCUMENTS} documents`);
    const stored = await storeUpload(client, { file, ownerUserId: user.id, purpose: 'verification_document' });
    await client.query('INSERT INTO verification_documents (training_provider_id, file_id, document_type) VALUES ($1, $2, $3)', [providerId, stored.id, documentType]);
    await audit({ actorId: user.id, action: 'provider.document_upload', entityType: 'training_provider', entityId: providerId, req,
      details: { document_type: documentType, file_id: stored.id } }, client);
  });
  return loadProvider(providerId);
}

async function removeDocument(user, providerId, docId, req) {
  const storedName = await withTransaction(async (client) => {
    await assertOwner(client, 'training_provider', providerId, user.id, 'manage its documents');
    const { rows } = await client.query(
      `SELECT vd.review_status, f.id AS file_id, f.stored_name FROM verification_documents vd
         JOIN files f ON f.id = vd.file_id WHERE vd.id = $1 AND vd.training_provider_id = $2`,
      [docId, providerId]
    );
    const doc = rows[0];
    if (!doc) throw notFound('Document not found');
    if (doc.review_status !== 'pending') throw forbidden('Reviewed documents cannot be removed');
    await client.query('DELETE FROM verification_documents WHERE id = $1', [docId]);
    await client.query('DELETE FROM files WHERE id = $1', [doc.file_id]);
    await audit({ actorId: user.id, action: 'provider.document_remove', entityType: 'training_provider', entityId: providerId, req, details: { file_id: doc.file_id } }, client);
    return doc.stored_name;
  });
  await fs.unlink(path.join(config.uploads.dir, storedName)).catch(() => {});
  return loadProvider(providerId);
}

// ---------------------------------------------------------------- PESO verification

async function listForVerification({ status, q, page, pageSize }) {
  const params = [];
  const where = ['p.deleted_at IS NULL'];
  if (status) {
    params.push(status);
    where.push(`p.verification_status = $${params.length}`);
  }
  if (q) {
    params.push(`%${q.replace(/[%_\\]/g, '\\$&')}%`);
    where.push(`p.name ILIKE $${params.length}`);
  }
  params.push(pageSize, (page - 1) * pageSize);
  const { rows } = await query(
    `SELECT p.id, p.name, p.provider_type, p.municipality, br.name AS barangay_name, p.verification_status, p.location_verified,
            p.data_origin, p.created_at, p.updated_at,
            (SELECT count(*)::int FROM verification_documents vd WHERE vd.training_provider_id = p.id) AS document_count,
            count(*) OVER () AS total
       FROM training_providers p LEFT JOIN barangays br ON br.id = p.barangay_id
      WHERE ${where.join(' AND ')}
      ORDER BY (p.verification_status = 'pending') DESC, p.updated_at ASC
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  return { data: rows.map(({ total: _t, ...r }) => r), total: rows[0]?.total ?? 0, page, pageSize };
}

async function decide(user, providerId, { decision, notes, locationVerified }, req) {
  await withTransaction(async (client) => {
    const { rows } = await client.query(
      'SELECT name, owner_user_id, verification_status, location IS NOT NULL AS has_location FROM training_providers WHERE id = $1 AND deleted_at IS NULL FOR UPDATE',
      [providerId]
    );
    const p = rows[0];
    if (!p) throw notFound('Training provider not found');
    if (locationVerified && !p.has_location) throw unprocessable('This institution has no map location to verify');
    if (decision === 'verified') {
      const { rows: d } = await client.query('SELECT count(*)::int AS n FROM verification_documents WHERE training_provider_id = $1', [providerId]);
      if (d[0].n === 0) throw unprocessable('A training provider cannot be verified without at least one supporting document');
    }
    await client.query(
      `UPDATE training_providers SET verification_status = $2::text, verification_notes = $3, verified_by = $4, verified_at = now(),
              location_verified = CASE WHEN $2::text = 'verified' THEN $5::boolean ELSE location_verified END
        WHERE id = $1`,
      [providerId, decision, notes ?? null, user.id, locationVerified]
    );
    if (decision === 'verified' && locationVerified) {
      // Listings that inherited this pin become verified too (lazy require avoids a circular import).
      await require('./map.service').propagateOwnerPin(client, 'training_provider', providerId);
    }
    if (decision !== 'suspended') {
      await client.query(
        `UPDATE verification_documents SET review_status = $2, reviewed_by = $3, reviewed_at = now()
          WHERE training_provider_id = $1 AND review_status = 'pending'`,
        [providerId, decision === 'verified' ? 'verified' : 'rejected', user.id]
      );
    }
    await audit({ actorId: user.id, action: `provider.${decision}`, entityType: 'training_provider', entityId: providerId, req,
      details: { from: p.verification_status, notes: notes ?? null, location_verified: locationVerified } }, client);
    const messages = {
      verified: ['Institution verified', `${p.name} has been verified. You can now publish training programmes.`],
      rejected: ['Verification needs attention', `${p.name} was not verified: ${notes}. Please update your details or documents.`],
      suspended: ['Institution suspended', `${p.name} has been suspended: ${notes}. Please contact the PESO office.`],
    };
    await notifyUsers(await memberIds(client, 'training_provider', providerId), {
      type: 'provider_verification', title: messages[decision][0], body: messages[decision][1], link: '/app/institution',
      data: { training_provider_id: providerId, decision },
    }, client);
  });
  return loadProvider(providerId);
}

module.exports = { listMine, getProvider, createProvider, updateProvider, addDocument, removeDocument, listForVerification, decide };
