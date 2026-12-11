'use strict';
const fs = require('node:fs/promises');
const path = require('node:path');
const config = require('../config');
const { query, withTransaction } = require('../db/pool');
const { audit } = require('./audit.service');
const { storeUpload } = require('./file.service');
const { notifyUsers, notifyPermissionHolders } = require('./notification.service');
const { assertOwner, listMembers } = require('./orgStaff.service');
const { notFound, forbidden, conflict, unprocessable } = require('../utils/errors');

const MAX_BUSINESSES_PER_USER = 5;
const MAX_DOCUMENTS_PER_BUSINESS = 15;

// Changing any of these on a verified business requires PESO to verify it again.
const IDENTITY_FIELDS = ['name', 'tradeName', 'businessType', 'registrationNumber', 'address', 'barangayId', 'municipality'];

const COLUMNS = {
  name: 'name', tradeName: 'trade_name', businessType: 'business_type', industry: 'industry',
  registrationNumber: 'registration_number', description: 'description', contactEmail: 'contact_email',
  contactPhone: 'contact_phone', website: 'website', address: 'address', barangayId: 'barangay_id',
  municipality: 'municipality',
};

const SELECT_BUSINESS = `
  SELECT b.id, b.name, b.trade_name, b.business_type, b.industry, b.registration_number, b.description,
         b.contact_email, b.contact_phone, b.website, b.address, b.barangay_id, br.name AS barangay_name,
         b.municipality, b.location_verified, b.verification_status, b.verification_notes,
         b.verified_at, b.data_origin, b.created_at, b.updated_at, b.owner_user_id,
         CASE WHEN b.location IS NULL THEN NULL ELSE ST_Y(b.location::geometry) END AS latitude,
         CASE WHEN b.location IS NULL THEN NULL ELSE ST_X(b.location::geometry) END AS longitude
    FROM businesses b LEFT JOIN barangays br ON br.id = b.barangay_id`;

const pointSql = (latIdx, lngIdx) =>
  `CASE WHEN $${latIdx}::float8 IS NULL THEN NULL ELSE ST_SetSRID(ST_MakePoint($${lngIdx}::float8, $${latIdx}::float8), 4326)::geography END`;

async function isMember(userId, businessId, runner = { query }) {
  const { rowCount } = await runner.query('SELECT 1 FROM employer_members WHERE business_id = $1 AND user_id = $2', [businessId, userId]);
  return rowCount > 0;
}

async function loadBusiness(businessId) {
  const { rows } = await query(`${SELECT_BUSINESS} WHERE b.id = $1 AND b.deleted_at IS NULL`, [businessId]);
  if (!rows[0]) return null;
  const [docs, members] = await Promise.all([
    query(
      `SELECT vd.id, vd.document_type, vd.review_status, vd.reviewed_at, vd.created_at,
              f.id AS file_id, f.original_name, f.mime_type, f.size_bytes
         FROM verification_documents vd JOIN files f ON f.id = vd.file_id
        WHERE vd.business_id = $1 AND f.deleted_at IS NULL ORDER BY vd.created_at`,
      [businessId]
    ),
    listMembers({ query }, 'business', businessId),
  ]);
  return { ...rows[0], documents: docs.rows, members };
}

/** Members and verifiers may view; everyone else gets 404 (no existence leak). */
async function getBusiness(user, businessId) {
  const business = await loadBusiness(businessId);
  if (!business) throw notFound('Business not found');
  if (!user.permissions.has('business.verify') && !(await isMember(user.id, businessId))) throw notFound('Business not found');
  return business;
}

async function listMine(userId) {
  const { rows } = await query(
    `${SELECT_BUSINESS} JOIN employer_members em ON em.business_id = b.id
      WHERE em.user_id = $1 AND b.deleted_at IS NULL ORDER BY b.created_at`,
    [userId]
  );
  return rows;
}

async function createBusiness(user, data, req) {
  const businessId = await withTransaction(async (client) => {
    const { rows: c } = await client.query(
      'SELECT count(*) AS n FROM businesses WHERE owner_user_id = $1 AND deleted_at IS NULL', [user.id]
    );
    if (c[0].n >= MAX_BUSINESSES_PER_USER) throw forbidden(`An account can register up to ${MAX_BUSINESSES_PER_USER} businesses`);

    const entries = Object.entries(COLUMNS);
    const n = entries.length;
    const { rows } = await client.query(
      `INSERT INTO businesses (owner_user_id, ${entries.map(([, col]) => col).join(', ')}, location)
       VALUES ($1, ${entries.map((_, i) => `$${i + 2}`).join(', ')}, ${pointSql(n + 2, n + 3)})
       RETURNING id`,
      [user.id, ...entries.map(([k]) => data[k] ?? null), data.latitude ?? null, data.longitude ?? null]
    );
    const id = rows[0].id;
    await client.query(
      'INSERT INTO employer_members (business_id, user_id, position, is_owner) VALUES ($1, $2, $3, true)',
      [id, user.id, data.position ?? null]
    );
    await audit({ actorId: user.id, action: 'business.register', entityType: 'business', entityId: id, req }, client);
    await notifyPermissionHolders('business.verify', {
      type: 'admin_alert', title: 'New business awaiting verification',
      body: `${data.name} registered and is waiting for verification.`, link: `/app/verification/businesses/${id}`,
    }, client);
    return id;
  });
  return loadBusiness(businessId);
}

async function updateBusiness(user, businessId, data, req) {
  await withTransaction(async (client) => {
    const { rows } = await client.query(
      `SELECT b.*, CASE WHEN b.location IS NULL THEN NULL ELSE ST_Y(b.location::geometry) END AS lat,
              CASE WHEN b.location IS NULL THEN NULL ELSE ST_X(b.location::geometry) END AS lng
         FROM businesses b WHERE id = $1 AND deleted_at IS NULL FOR UPDATE`,
      [businessId]
    );
    const current = rows[0];
    if (!current) throw notFound('Business not found');
    await assertOwner(client, 'business', businessId, user.id, 'edit its details');
    if (current.verification_status === 'suspended') {
      throw forbidden('This business is suspended. Please contact the PESO office.');
    }

    const identityChanged = IDENTITY_FIELDS.some((k) => String(data[k] ?? '') !== String(current[COLUMNS[k]] ?? ''));
    const locationChanged = (data.latitude ?? null) !== (current.lat ?? null) || (data.longitude ?? null) !== (current.lng ?? null);
    let status = current.verification_status;
    if (status === 'rejected' || (status === 'verified' && identityChanged)) status = 'pending';

    const entries = Object.entries(COLUMNS);
    const n = entries.length;
    await client.query(
      `UPDATE businesses SET ${entries.map(([, col], i) => `${col} = $${i + 2}`).join(', ')},
              location = ${pointSql(n + 2, n + 3)},
              location_verified = CASE WHEN $${n + 4}::boolean THEN false ELSE location_verified END,
              verification_status = $${n + 5}::text,
              verified_by = CASE WHEN $${n + 5}::text = 'pending' THEN NULL ELSE verified_by END,
              verified_at = CASE WHEN $${n + 5}::text = 'pending' THEN NULL ELSE verified_at END
        WHERE id = $1`,
      [businessId, ...entries.map(([k]) => data[k] ?? null), data.latitude ?? null, data.longitude ?? null, locationChanged, status]
    );
    if (data.position !== undefined) {
      await client.query('UPDATE employer_members SET position = $3 WHERE business_id = $1 AND user_id = $2', [businessId, user.id, data.position]);
    }
    await audit({
      actorId: user.id, action: 'business.update', entityType: 'business', entityId: businessId, req,
      details: { status_before: current.verification_status, status_after: status, identity_changed: identityChanged, location_changed: locationChanged },
    }, client);
    if (status === 'pending' && current.verification_status !== 'pending') {
      await notifyPermissionHolders('business.verify', {
        type: 'admin_alert', title: 'Business resubmitted for verification',
        body: `${data.name} updated its details and needs verification again.`, link: `/app/verification/businesses/${businessId}`,
      }, client);
    }
  });
  return loadBusiness(businessId);
}

async function addDocument(user, businessId, { documentType, file }, req) {
  await withTransaction(async (client) => {
    const { rows } = await client.query('SELECT verification_status FROM businesses WHERE id = $1 AND deleted_at IS NULL', [businessId]);
    if (!rows[0]) throw notFound('Business not found');
    await assertOwner(client, 'business', businessId, user.id, 'manage its documents');
    if (rows[0].verification_status === 'suspended') throw forbidden('This business is suspended. Please contact the PESO office.');
    const { rows: c } = await client.query('SELECT count(*) AS n FROM verification_documents WHERE business_id = $1', [businessId]);
    if (c[0].n >= MAX_DOCUMENTS_PER_BUSINESS) throw conflict(`A business can have up to ${MAX_DOCUMENTS_PER_BUSINESS} documents`);

    const stored = await storeUpload(client, { file, ownerUserId: user.id, purpose: 'verification_document' });
    await client.query(
      'INSERT INTO verification_documents (business_id, file_id, document_type) VALUES ($1, $2, $3)',
      [businessId, stored.id, documentType]
    );
    await audit({ actorId: user.id, action: 'business.document_upload', entityType: 'business', entityId: businessId, req,
      details: { document_type: documentType, file_id: stored.id } }, client);
  });
  return loadBusiness(businessId);
}

/** Members may remove a document only while it has not been reviewed. */
async function removeDocument(user, businessId, docId, req) {
  const storedName = await withTransaction(async (client) => {
    await assertOwner(client, 'business', businessId, user.id, 'manage its documents');
    const { rows } = await client.query(
      `SELECT vd.review_status, f.id AS file_id, f.stored_name FROM verification_documents vd
         JOIN files f ON f.id = vd.file_id WHERE vd.id = $1 AND vd.business_id = $2`,
      [docId, businessId]
    );
    const doc = rows[0];
    if (!doc) throw notFound('Document not found');
    if (doc.review_status !== 'pending') throw forbidden('Reviewed documents cannot be removed');
    await client.query('DELETE FROM verification_documents WHERE id = $1', [docId]);
    await client.query('DELETE FROM files WHERE id = $1', [doc.file_id]);
    await audit({ actorId: user.id, action: 'business.document_remove', entityType: 'business', entityId: businessId, req, details: { file_id: doc.file_id } }, client);
    return doc.stored_name;
  });
  await fs.unlink(path.join(config.uploads.dir, storedName)).catch(() => {});
  return loadBusiness(businessId);
}

// ---------------------------------------------------------------- PESO verification

async function listForVerification({ status, q, page, pageSize }) {
  const params = [];
  const where = ['b.deleted_at IS NULL'];
  if (status) {
    params.push(status);
    where.push(`b.verification_status = $${params.length}`);
  }
  if (q) {
    params.push(`%${q.replace(/[%_\\]/g, '\\$&')}%`);
    where.push(`(b.name ILIKE $${params.length} OR b.trade_name ILIKE $${params.length})`);
  }
  params.push(pageSize, (page - 1) * pageSize);
  const { rows } = await query(
    `SELECT b.id, b.name, b.trade_name, b.business_type, b.municipality, br.name AS barangay_name,
            b.verification_status, b.location_verified, b.data_origin, b.created_at, b.updated_at,
            (SELECT count(*) FROM verification_documents vd WHERE vd.business_id = b.id) AS document_count,
            count(*) OVER () AS total
       FROM businesses b LEFT JOIN barangays br ON br.id = b.barangay_id
      WHERE ${where.join(' AND ')}
      ORDER BY (b.verification_status = 'pending') DESC, b.updated_at ASC
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  return { data: rows.map(({ total: _t, ...r }) => r), total: rows[0]?.total ?? 0, page, pageSize };
}

async function decide(user, businessId, { decision, notes, locationVerified }, req) {
  await withTransaction(async (client) => {
    const { rows } = await client.query(
      'SELECT name, verification_status, location IS NOT NULL AS has_location FROM businesses WHERE id = $1 AND deleted_at IS NULL FOR UPDATE',
      [businessId]
    );
    const b = rows[0];
    if (!b) throw notFound('Business not found');
    if (locationVerified && !b.has_location) throw unprocessable('This business has no map location to verify');
    if (decision === 'verified') {
      const { rows: d } = await client.query('SELECT count(*) AS n FROM verification_documents WHERE business_id = $1', [businessId]);
      if (d[0].n === 0) throw unprocessable('A business cannot be verified without at least one supporting document');
    }

    await client.query(
      `UPDATE businesses SET verification_status = $2::text, verification_notes = $3,
              verified_by = $4, verified_at = now(),
              location_verified = CASE WHEN $2::text = 'verified' THEN $5::boolean ELSE location_verified END
        WHERE id = $1`,
      [businessId, decision, notes ?? null, user.id, locationVerified]
    );
    if (decision === 'verified' && locationVerified) {
      // Listings that inherited this pin become verified too (lazy require avoids a circular import).
      await require('./map.service').propagateOwnerPin(client, 'business', businessId);
    }
    if (decision !== 'suspended') {
      await client.query(
        `UPDATE verification_documents SET review_status = $2, reviewed_by = $3, reviewed_at = now()
          WHERE business_id = $1 AND review_status = 'pending'`,
        [businessId, decision === 'verified' ? 'verified' : 'rejected', user.id]
      );
    }
    await audit({ actorId: user.id, action: `business.${decision}`, entityType: 'business', entityId: businessId, req,
      details: { from: b.verification_status, notes: notes ?? null, location_verified: locationVerified } }, client);

    const { rows: members } = await client.query('SELECT user_id FROM employer_members WHERE business_id = $1', [businessId]);
    const messages = {
      verified: ['Business verified', `${b.name} has been verified. You can now publish job vacancies.`],
      rejected: ['Business verification needs attention', `${b.name} was not verified: ${notes}. Please update your details or documents.`],
      suspended: ['Business suspended', `${b.name} has been suspended: ${notes}. Please contact the PESO office.`],
    };
    await notifyUsers(members.map((m) => m.user_id), {
      type: 'business_verification', title: messages[decision][0], body: messages[decision][1], link: '/app/business',
      data: { business_id: businessId, decision },
    }, client);
  });
  return loadBusiness(businessId);
}

module.exports = {
  listMine, getBusiness, createBusiness, updateBusiness, addDocument, removeDocument,
  listForVerification, decide, isMember,
};
