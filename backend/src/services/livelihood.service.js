'use strict';
/**
 * Livelihood providers and programmes. Providers are agencies and organisations (city livelihood office, DTI, DA, BFAR,
 * NGOs, cooperatives...) that PESO encodes and confirms; PESO also publishes their programmes. Nothing here is seeded:
 * every provider and programme is entered by an officer, with the entry audited.
 */
const { query, withTransaction } = require('../db/pool');
const { audit } = require('./audit.service');
const { notFound, forbidden, unprocessable } = require('../utils/errors');

const PH_TODAY = `(now() AT TIME ZONE 'Asia/Manila')::date`;

/** Public: published, deadline not passed (or none), provider confirmed. */
const PUBLIC_VISIBLE = `lp.deleted_at IS NULL AND lp.status = 'approved'
  AND (lp.application_deadline IS NULL OR lp.application_deadline >= ${PH_TODAY})
  AND pv.verification_status = 'verified' AND pv.deleted_at IS NULL`;

const PROVIDER_COLUMNS = {
  name: 'name', providerType: 'provider_type', description: 'description', contactEmail: 'contact_email',
  contactPhone: 'contact_phone', address: 'address', barangayId: 'barangay_id', municipality: 'municipality',
};

const PROGRAM_COLUMNS = {
  title: 'title', description: 'description', categoryId: 'category_id', assistanceType: 'assistance_type',
  eligibility: 'eligibility', requiredDocuments: 'required_documents', targetBeneficiaries: 'target_beneficiaries',
  applicationDeadline: 'application_deadline', slots: 'slots',
};

const pointSql = (latIdx, lngIdx) =>
  `CASE WHEN $${latIdx}::float8 IS NULL THEN NULL ELSE ST_SetSRID(ST_MakePoint($${lngIdx}::float8, $${latIdx}::float8), 4326)::geography END`;

/** @param {boolean} exposeLocation false → coordinates only when verified */
const selectProvider = (exposeLocation) => `
  SELECT pv.id, pv.name, pv.provider_type, pv.description, pv.contact_email, pv.contact_phone, pv.address,
         pv.barangay_id, br.name AS barangay_name, pv.municipality, pv.location_verified, pv.verification_status,
         pv.verified_at, pv.data_origin, pv.created_at, pv.updated_at,
         CASE WHEN pv.location IS NULL ${exposeLocation ? '' : 'OR NOT pv.location_verified'} THEN NULL ELSE ST_Y(pv.location::geometry) END AS latitude,
         CASE WHEN pv.location IS NULL ${exposeLocation ? '' : 'OR NOT pv.location_verified'} THEN NULL ELSE ST_X(pv.location::geometry) END AS longitude
    FROM livelihood_providers pv LEFT JOIN barangays br ON br.id = pv.barangay_id`;

const OCCUPIED = `(SELECT count(*)::int FROM livelihood_applications a
    WHERE a.program_id = lp.id AND a.status IN ('approved', 'assistance_received', 'completed'))`;

const selectProgram = (exposeLocation) => `
  SELECT lp.id, lp.title, lp.description, lp.category_id, pc.name AS category_name, lp.assistance_type, lp.eligibility,
         lp.required_documents, lp.target_beneficiaries, lp.application_deadline, lp.slots, ${OCCUPIED} AS slots_taken,
         lp.status, lp.reviewed_at AS published_at, lp.data_origin, lp.created_at, lp.updated_at,
         pv.id AS provider_id, pv.name AS provider_name, pv.provider_type, pv.verification_status AS provider_verification_status,
         pv.contact_email AS provider_contact_email, pv.contact_phone AS provider_contact_phone, pv.address AS provider_address,
         br.name AS provider_barangay_name, pv.municipality AS provider_municipality,
         CASE WHEN pv.location IS NULL ${exposeLocation ? '' : 'OR NOT pv.location_verified'} THEN NULL ELSE ST_Y(pv.location::geometry) END AS latitude,
         CASE WHEN pv.location IS NULL ${exposeLocation ? '' : 'OR NOT pv.location_verified'} THEN NULL ELSE ST_X(pv.location::geometry) END AS longitude
    FROM livelihood_programs lp
    JOIN livelihood_providers pv ON pv.id = lp.provider_id
    JOIN program_categories pc ON pc.id = lp.category_id
    LEFT JOIN barangays br ON br.id = pv.barangay_id`;

const like = (q) => `%${q.replace(/[%_\\]/g, '\\$&')}%`;
const strip = (rows) => rows.map(({ total: _t, ...r }) => r);

// ---------------------------------------------------------------- providers (PESO)

async function listProviders({ status, page, pageSize }) {
  const params = [];
  let filter = '';
  if (status) {
    params.push(status);
    filter = 'AND pv.verification_status = $1';
  }
  params.push(pageSize, (page - 1) * pageSize);
  const { rows } = await query(
    `${selectProvider(true).replace('SELECT pv.id,', `SELECT count(*) OVER () AS total,
        (SELECT count(*)::int FROM livelihood_programs lp WHERE lp.provider_id = pv.id AND lp.deleted_at IS NULL) AS program_count, pv.id,`)}
      WHERE pv.deleted_at IS NULL ${filter}
      ORDER BY pv.name LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  return { data: strip(rows), total: rows[0]?.total ?? 0, page, pageSize };
}

async function getProvider(providerId) {
  const { rows } = await query(`${selectProvider(true)} WHERE pv.id = $1 AND pv.deleted_at IS NULL`, [providerId]);
  if (!rows[0]) throw notFound('Livelihood provider not found');
  return rows[0];
}

async function createProvider(user, data, req) {
  const id = await withTransaction(async (client) => {
    const entries = Object.entries(PROVIDER_COLUMNS);
    const n = entries.length;
    const { rows } = await client.query(
      `INSERT INTO livelihood_providers (${entries.map(([, c]) => c).join(', ')}, location)
       VALUES (${entries.map((_, i) => `$${i + 1}`).join(', ')}, ${pointSql(n + 1, n + 2)}) RETURNING id`,
      [...entries.map(([k]) => data[k] ?? null), data.latitude ?? null, data.longitude ?? null]
    );
    await audit({ actorId: user.id, action: 'livelihood_provider.create', entityType: 'livelihood_provider', entityId: rows[0].id, req }, client);
    return rows[0].id;
  });
  return getProvider(id);
}

async function updateProvider(user, providerId, data, req) {
  await withTransaction(async (client) => {
    const { rows } = await client.query(
      `SELECT CASE WHEN location IS NULL THEN NULL ELSE ST_Y(location::geometry) END AS lat,
              CASE WHEN location IS NULL THEN NULL ELSE ST_X(location::geometry) END AS lng
         FROM livelihood_providers WHERE id = $1 AND deleted_at IS NULL FOR UPDATE`,
      [providerId]
    );
    if (!rows[0]) throw notFound('Livelihood provider not found');
    const moved = (data.latitude ?? null) !== (rows[0].lat ?? null) || (data.longitude ?? null) !== (rows[0].lng ?? null);
    const entries = Object.entries(PROVIDER_COLUMNS);
    const n = entries.length;
    await client.query(
      `UPDATE livelihood_providers SET ${entries.map(([, c], i) => `${c} = $${i + 2}`).join(', ')},
              location = ${pointSql(n + 2, n + 3)},
              location_verified = CASE WHEN $${n + 4}::boolean THEN false ELSE location_verified END
        WHERE id = $1`,
      [providerId, ...entries.map(([k]) => data[k] ?? null), data.latitude ?? null, data.longitude ?? null, moved]
    );
    await audit({ actorId: user.id, action: 'livelihood_provider.update', entityType: 'livelihood_provider', entityId: providerId, req,
      details: { location_changed: moved } }, client);
  });
  return getProvider(providerId);
}

/** Confirm (verified) or suspend a provider. Suspension hides all its programmes from the public. */
async function setProviderStatus(user, providerId, { status, locationVerified }, req) {
  await withTransaction(async (client) => {
    const { rows } = await client.query(
      'SELECT verification_status, location IS NOT NULL AS has_location FROM livelihood_providers WHERE id = $1 AND deleted_at IS NULL FOR UPDATE',
      [providerId]
    );
    if (!rows[0]) throw notFound('Livelihood provider not found');
    if (locationVerified && !rows[0].has_location) throw unprocessable('This provider has no map location to verify');
    await client.query(
      `UPDATE livelihood_providers SET verification_status = $2::text, verified_by = $3, verified_at = now(),
              location_verified = CASE WHEN $2::text = 'verified' THEN $4::boolean ELSE location_verified END
        WHERE id = $1`,
      [providerId, status, user.id, locationVerified]
    );
    await audit({ actorId: user.id, action: `livelihood_provider.${status}`, entityType: 'livelihood_provider', entityId: providerId, req,
      details: { from: rows[0].verification_status, location_verified: locationVerified } }, client);
  });
  return getProvider(providerId);
}

// ---------------------------------------------------------------- programmes

async function searchPublic(f) {
  const params = [];
  const where = [PUBLIC_VISIBLE];
  const add = (sql, ...values) => {
    let out = sql;
    for (const val of values) {
      params.push(val);
      out = out.replace('?', `$${params.length}`);
    }
    where.push(out);
  };
  if (f.q) {
    add(`(to_tsvector('simple', lp.title || ' ' || lp.description) @@ plainto_tsquery('simple', ?) OR lp.title ILIKE ? OR pv.name ILIKE ?)`,
      f.q, like(f.q), like(f.q));
  }
  if (f.categoryId) add('lp.category_id = ?', f.categoryId);
  if (f.assistanceType) add('lp.assistance_type = ?', f.assistanceType);
  // A programme with no target groups is open to everyone.
  if (f.beneficiary) add(`(cardinality(lp.target_beneficiaries) = 0 OR ? = ANY(lp.target_beneficiaries))`, f.beneficiary);
  const order = {
    newest: 'lp.reviewed_at DESC NULLS LAST, lp.created_at DESC',
    deadline: 'lp.application_deadline ASC NULLS LAST, lp.reviewed_at DESC',
  }[f.sort];
  params.push(f.pageSize, (f.page - 1) * f.pageSize);
  const { rows } = await query(
    `${selectProgram(false).replace('SELECT lp.id,', 'SELECT count(*) OVER () AS total, lp.id,')}
      WHERE ${where.join(' AND ')} ORDER BY ${order}
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  return { data: strip(rows), total: rows[0]?.total ?? 0, page: f.page, pageSize: f.pageSize };
}

/** Public if visible; livelihood officers see any non-deleted programme. Residents also get their application and target match. */
async function getProgram(user, programId) {
  if (user?.permissions.has('livelihood.manage')) {
    const { rows } = await query(`${selectProgram(true)} WHERE lp.id = $1 AND lp.deleted_at IS NULL`, [programId]);
    if (!rows[0]) throw notFound('Livelihood programme not found');
    const { rows: pub } = await query(`SELECT 1 FROM livelihood_programs lp JOIN livelihood_providers pv ON pv.id = lp.provider_id
      WHERE lp.id = $1 AND ${PUBLIC_VISIBLE}`, [programId]);
    return { ...rows[0], is_public: pub.length > 0 };
  }
  const { rows } = await query(`${selectProgram(false)} WHERE lp.id = $1 AND ${PUBLIC_VISIBLE}`, [programId]);
  if (!rows[0]) throw notFound('This livelihood programme is not available');
  const p = { ...rows[0], is_public: true, my_application: null, targets_me: null };
  if (user?.role === 'resident') {
    const { rows: a } = await query('SELECT id, status, submitted_at FROM livelihood_applications WHERE program_id = $1 AND resident_id = $2', [programId, user.id]);
    p.my_application = a[0] || null;
    const { rows: rp } = await query('SELECT employment_status FROM resident_profiles WHERE user_id = $1', [user.id]);
    p.targets_me = p.target_beneficiaries.length === 0 || p.target_beneficiaries.includes(rp[0]?.employment_status);
  }
  return p;
}

async function listForStaff({ status, providerId, page, pageSize }) {
  const params = [];
  const where = ['lp.deleted_at IS NULL'];
  if (status) {
    params.push(status);
    where.push(`lp.status = $${params.length}::listing_status`);
  }
  if (providerId) {
    params.push(providerId);
    where.push(`lp.provider_id = $${params.length}`);
  }
  params.push(pageSize, (page - 1) * pageSize);
  const { rows } = await query(
    `${selectProgram(true).replace('SELECT lp.id,', `SELECT count(*) OVER () AS total,
        (SELECT count(*)::int FROM livelihood_applications a WHERE a.program_id = lp.id AND a.status <> 'withdrawn') AS application_count,
        (SELECT count(*)::int FROM livelihood_applications a WHERE a.program_id = lp.id AND a.status = 'submitted') AS new_application_count,
        lp.id,`)}
      WHERE ${where.join(' AND ')} ORDER BY lp.updated_at DESC
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  return { data: strip(rows), total: rows[0]?.total ?? 0, page, pageSize };
}

async function checkCategory(client, categoryId) {
  const { rowCount } = await client.query(`SELECT 1 FROM program_categories WHERE id = $1 AND domain = 'livelihood'`, [categoryId]);
  if (!rowCount) throw unprocessable('Choose a livelihood category');
}

async function requireVerifiedProvider(client, providerId) {
  const { rows } = await client.query('SELECT verification_status FROM livelihood_providers WHERE id = $1 AND deleted_at IS NULL', [providerId]);
  if (!rows[0]) throw notFound('Livelihood provider not found');
  if (rows[0].verification_status !== 'verified') throw forbidden('Confirm the provider (mark it verified) before publishing its programmes');
}

const programValues = (data) => Object.keys(PROGRAM_COLUMNS).map((k) => data[k] ?? null);

async function createProgram(user, data, req) {
  const id = await withTransaction(async (client) => {
    const { rowCount } = await client.query('SELECT 1 FROM livelihood_providers WHERE id = $1 AND deleted_at IS NULL', [data.providerId]);
    if (!rowCount) throw notFound('Livelihood provider not found');
    await checkCategory(client, data.categoryId);
    if (data.publish) await requireVerifiedProvider(client, data.providerId);
    const cols = Object.values(PROGRAM_COLUMNS);
    const status = data.publish ? 'approved' : 'draft';
    const { rows } = await client.query(
      `INSERT INTO livelihood_programs (provider_id, created_by, status, reviewed_by, reviewed_at, ${cols.join(', ')})
       VALUES ($1, $2, $3::text, CASE WHEN $3::text = 'approved' THEN $2::uuid END, CASE WHEN $3::text = 'approved' THEN now() END,
               ${cols.map((_, i) => `$${i + 4}`).join(', ')})
       RETURNING id`,
      [data.providerId, user.id, status, ...programValues(data)]
    );
    await audit({ actorId: user.id, action: 'livelihood_program.create', entityType: 'livelihood_program', entityId: rows[0].id, req, details: { status } }, client);
    return rows[0].id;
  });
  return getProgram(user, id);
}

async function lockProgram(client, programId) {
  const { rows } = await client.query(
    'SELECT id, status, provider_id, slots FROM livelihood_programs WHERE id = $1 AND deleted_at IS NULL FOR UPDATE',
    [programId]
  );
  if (!rows[0]) throw notFound('Livelihood programme not found');
  return rows[0];
}

async function updateProgram(user, programId, data, req) {
  await withTransaction(async (client) => {
    const p = await lockProgram(client, programId);
    if (['closed', 'expired'].includes(p.status)) throw forbidden('Closed or expired programmes cannot be edited. Create a new one instead.');
    await checkCategory(client, data.categoryId);
    if (data.slots != null) {
      const { rows } = await client.query(
        `SELECT count(*)::int AS n FROM livelihood_applications WHERE program_id = $1 AND status IN ('approved', 'assistance_received', 'completed')`,
        [programId]
      );
      if (data.slots < rows[0].n) throw unprocessable(`${rows[0].n} applicants are already approved. Slots cannot be lower than that.`);
    }
    const cols = Object.values(PROGRAM_COLUMNS);
    await client.query(
      `UPDATE livelihood_programs SET ${cols.map((c, i) => `${c} = $${i + 2}`).join(', ')} WHERE id = $1`,
      [programId, ...programValues(data)]
    );
    await audit({ actorId: user.id, action: 'livelihood_program.update', entityType: 'livelihood_program', entityId: programId, req }, client);
  });
  return getProgram(user, programId);
}

async function publishProgram(user, programId, req) {
  await withTransaction(async (client) => {
    const p = await lockProgram(client, programId);
    if (p.status !== 'draft') throw unprocessable('Only drafts can be published');
    await requireVerifiedProvider(client, p.provider_id);
    const { rows } = await client.query(
      `SELECT application_deadline IS NULL OR application_deadline >= ${PH_TODAY} AS ok FROM livelihood_programs WHERE id = $1`, [programId]);
    if (!rows[0].ok) throw unprocessable('The application deadline has passed. Update it before publishing.');
    await client.query(`UPDATE livelihood_programs SET status = 'approved', reviewed_by = $2, reviewed_at = now() WHERE id = $1`, [programId, user.id]);
    await audit({ actorId: user.id, action: 'livelihood_program.publish', entityType: 'livelihood_program', entityId: programId, req }, client);
  });
  return getProgram(user, programId);
}

async function closeProgram(user, programId, req) {
  await withTransaction(async (client) => {
    const p = await lockProgram(client, programId);
    if (p.status !== 'approved') throw unprocessable('Only published programmes can be closed');
    await client.query(`UPDATE livelihood_programs SET status = 'closed' WHERE id = $1`, [programId]);
    await audit({ actorId: user.id, action: 'livelihood_program.close', entityType: 'livelihood_program', entityId: programId, req }, client);
  });
  return getProgram(user, programId);
}

async function deleteProgram(user, programId, req) {
  await withTransaction(async (client) => {
    const p = await lockProgram(client, programId);
    if (p.status !== 'draft') throw unprocessable('Only drafts can be deleted. Close the programme instead.');
    await client.query('UPDATE livelihood_programs SET deleted_at = now() WHERE id = $1', [programId]);
    await audit({ actorId: user.id, action: 'livelihood_program.delete', entityType: 'livelihood_program', entityId: programId, req }, client);
  });
}

async function expirePrograms() {
  const { rowCount } = await query(
    `UPDATE livelihood_programs SET status = 'expired'
      WHERE status = 'approved' AND application_deadline < ${PH_TODAY} AND deleted_at IS NULL`
  );
  return rowCount;
}

module.exports = {
  listProviders, getProvider, createProvider, updateProvider, setProviderStatus,
  searchPublic, getProgram, listForStaff, createProgram, updateProgram, publishProgram, closeProgram, deleteProgram, expirePrograms,
  PUBLIC_VISIBLE,
};
