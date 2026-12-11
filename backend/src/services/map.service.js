'use strict';
/**
 * GIS: public map layers, pin verification, service locations and barangay-level counts.
 *
 * Privacy rules enforced here:
 *  - Only verified pins are ever returned publicly; listings without one are counted, not placed.
 *  - Residents are never mapped. Barangay views return counts only, with small counts suppressed.
 *  - Barangay centroids are set only by administrators from a stated source (kept in the audit log).
 */
const { query, withTransaction } = require('../db/pool');
const { audit } = require('./audit.service');
const { staffBarangayScope } = require('./resident.service');
const { smallCountThreshold } = require('./skillsGap.service');
const { PUBLIC_VISIBLE: VACANCY_PUBLIC } = require('./vacancy.service');
const { PUBLIC_VISIBLE: TRAINING_PUBLIC } = require('./trainingProgram.service');
const { PUBLIC_VISIBLE: LIVELIHOOD_PUBLIC } = require('./livelihood.service');
const { notFound, forbidden, unprocessable } = require('../utils/errors');

const MAX_POINTS_PER_LAYER = 1000;
const lat = (col) => `ST_Y(${col}::geometry)`;
const lng = (col) => `ST_X(${col}::geometry)`;

function bboxSql(col, bbox, params) {
  if (!bbox) return '';
  params.push(...bbox);
  const n = params.length;
  return `AND ST_Intersects(${col}, ST_MakeEnvelope($${n - 3}, $${n - 2}, $${n - 1}, $${n}, 4326)::geography)`;
}

/** Points with the same coordinates are grouped into one feature listing its items. */
async function jobsLayer(bbox) {
  const params = [];
  const box = bboxSql('v.location', bbox, params);
  const { rows } = await query(
    `SELECT ${lat('v.location')} AS lat, ${lng('v.location')} AS lng,
            json_agg(json_build_object('id', v.id, 'title', v.title, 'subtitle', COALESCE(b.trade_name, b.name),
                     'link', '/jobs/' || v.id) ORDER BY v.published_at DESC) AS items
       FROM job_vacancies v JOIN businesses b ON b.id = v.business_id
      WHERE ${VACANCY_PUBLIC} AND v.location IS NOT NULL AND v.location_verified ${box}
      GROUP BY v.location LIMIT ${MAX_POINTS_PER_LAYER}`,
    params
  );
  const { rows: un } = await query(
    `SELECT count(*)::int AS n FROM job_vacancies v JOIN businesses b ON b.id = v.business_id
      WHERE ${VACANCY_PUBLIC} AND (v.location IS NULL OR NOT v.location_verified)`
  );
  return { points: rows, unmapped: un[0].n };
}

async function trainingLayer(bbox) {
  const params = [];
  const box = bboxSql('tp.location', bbox, params);
  // Online programmes have no venue to map.
  const { rows } = await query(
    `SELECT ${lat('tp.location')} AS lat, ${lng('tp.location')} AS lng,
            json_agg(json_build_object('id', tp.id, 'title', tp.title, 'subtitle', pr.name, 'link', '/training/' || tp.id)
                     ORDER BY tp.application_deadline) AS items
       FROM training_programs tp JOIN training_providers pr ON pr.id = tp.provider_id
      WHERE ${TRAINING_PUBLIC} AND tp.delivery_mode <> 'online' AND tp.location IS NOT NULL AND tp.location_verified ${box}
      GROUP BY tp.location LIMIT ${MAX_POINTS_PER_LAYER}`,
    params
  );
  const { rows: un } = await query(
    `SELECT count(*)::int AS n FROM training_programs tp JOIN training_providers pr ON pr.id = tp.provider_id
      WHERE ${TRAINING_PUBLIC} AND tp.delivery_mode <> 'online' AND (tp.location IS NULL OR NOT tp.location_verified)`
  );
  return { points: rows, unmapped: un[0].n };
}

/** Livelihood programmes are shown at their provider's office. */
async function livelihoodLayer(bbox) {
  const params = [];
  const box = bboxSql('pv.location', bbox, params);
  const { rows } = await query(
    `SELECT ${lat('pv.location')} AS lat, ${lng('pv.location')} AS lng,
            json_agg(json_build_object('id', lp.id, 'title', lp.title, 'subtitle', pv.name, 'link', '/livelihood/' || lp.id)
                     ORDER BY lp.title) AS items
       FROM livelihood_programs lp JOIN livelihood_providers pv ON pv.id = lp.provider_id
      WHERE ${LIVELIHOOD_PUBLIC} AND pv.location IS NOT NULL AND pv.location_verified ${box}
      GROUP BY pv.location LIMIT ${MAX_POINTS_PER_LAYER}`,
    params
  );
  const { rows: un } = await query(
    `SELECT count(*)::int AS n FROM livelihood_programs lp JOIN livelihood_providers pv ON pv.id = lp.provider_id
      WHERE ${LIVELIHOOD_PUBLIC} AND (pv.location IS NULL OR NOT pv.location_verified)`
  );
  return { points: rows, unmapped: un[0].n };
}

async function servicesLayer(bbox) {
  const params = [];
  const box = bboxSql('s.location', bbox, params);
  const { rows } = await query(
    `SELECT ${lat('s.location')} AS lat, ${lng('s.location')} AS lng,
            json_agg(json_build_object('id', s.id, 'title', s.name, 'subtitle', concat_ws(' · ', s.address, s.office_hours, s.contact_info),
                     'locationType', s.location_type, 'link', NULL) ORDER BY s.name) AS items
       FROM service_locations s
      WHERE s.is_active AND s.location IS NOT NULL AND s.location_verified ${box}
      GROUP BY s.location LIMIT ${MAX_POINTS_PER_LAYER}`,
    params
  );
  const { rows: un } = await query(
    'SELECT count(*)::int AS n FROM service_locations s WHERE s.is_active AND (s.location IS NULL OR NOT s.location_verified)'
  );
  return { points: rows, unmapped: un[0].n };
}

const LAYER_FNS = { jobs: jobsLayer, training: trainingLayer, livelihood: livelihoodLayer, services: servicesLayer };

/** Public map data as GeoJSON, with per-layer counts of listings that have no verified pin. */
async function features({ layers, bbox }) {
  const out = { type: 'FeatureCollection', features: [], unmapped: {} };
  for (const layer of layers) {
    const { points, unmapped } = await LAYER_FNS[layer](bbox);
    out.unmapped[layer] = unmapped;
    for (const p of points) {
      out.features.push({
        type: 'Feature',
        geometry: { type: 'Point', coordinates: [p.lng, p.lat] },
        properties: { layer, count: p.items.length, items: p.items.slice(0, 25) },
      });
    }
  }
  return out;
}

// ---------------------------------------------------------------- pin verification

/** Table, label and "listing" flag for every entity that can carry a pin. */
const PIN_TABLES = {
  business: { table: 'businesses', label: `COALESCE(t.trade_name, t.name)`, extra: `'business'`, deleted: true },
  training_provider: { table: 'training_providers', label: 't.name', extra: `'training provider'`, deleted: true },
  livelihood_provider: { table: 'livelihood_providers', label: 't.name', extra: `'livelihood provider'`, deleted: true },
  vacancy: { table: 'job_vacancies', label: 't.title', extra: `'job vacancy'`, deleted: true },
  training_program: { table: 'training_programs', label: 't.title', extra: `'training programme'`, deleted: true },
  service_location: { table: 'service_locations', label: 't.name', extra: `'service location'`, deleted: false },
};

async function pendingPins({ entityType, page, pageSize }) {
  const types = entityType ? [entityType] : Object.keys(PIN_TABLES);
  const parts = types.map((type) => {
    const t = PIN_TABLES[type];
    return `SELECT '${type}' AS entity_type, t.id, ${t.label} AS label, ${t.extra} AS kind, t.address,
                   ${lat('t.location')} AS latitude, ${lng('t.location')} AS longitude, t.updated_at
              FROM ${t.table} t
             WHERE t.location IS NOT NULL AND NOT t.location_verified ${t.deleted ? 'AND t.deleted_at IS NULL' : ''}`;
  });
  const { rows } = await query(
    `SELECT count(*) OVER () AS total, x.* FROM (${parts.join(' UNION ALL ')}) x ORDER BY x.updated_at ASC LIMIT $1 OFFSET $2`,
    [pageSize, (page - 1) * pageSize]
  );
  return { data: rows.map(({ total: _t, ...r }) => r), total: rows[0]?.total ?? 0, page, pageSize };
}

/**
 * Listings that inherited the owner's pin (same point) follow the owner's verification.
 * Called after a business or training-provider pin is verified, from here and from the verification services.
 */
async function propagateOwnerPin(client, entityType, ownerId) {
  if (entityType === 'business') {
    await client.query(
      `UPDATE job_vacancies v SET location_verified = true FROM businesses b
        WHERE b.id = $1 AND v.business_id = b.id AND b.location_verified AND v.location IS NOT NULL
          AND NOT v.location_verified AND ST_Equals(v.location::geometry, b.location::geometry)`,
      [ownerId]
    );
  } else if (entityType === 'training_provider') {
    await client.query(
      `UPDATE training_programs tp SET location_verified = true FROM training_providers pr
        WHERE pr.id = $1 AND tp.provider_id = pr.id AND pr.location_verified AND tp.location IS NOT NULL
          AND NOT tp.location_verified AND ST_Equals(tp.location::geometry, pr.location::geometry)`,
      [ownerId]
    );
  }
}

async function decidePin(user, { entityType, id, decision, note }, req) {
  const t = PIN_TABLES[entityType];
  await withTransaction(async (client) => {
    const { rows } = await client.query(
      `SELECT t.location IS NOT NULL AS has_location FROM ${t.table} t WHERE t.id = $1 ${t.deleted ? 'AND t.deleted_at IS NULL' : ''} FOR UPDATE`,
      [id]
    );
    if (!rows[0]) throw notFound('Record not found');
    if (!rows[0].has_location) throw unprocessable('This record has no map location');
    if (decision === 'verify') {
      await client.query(`UPDATE ${t.table} SET location_verified = true WHERE id = $1`, [id]);
      await propagateOwnerPin(client, entityType, id);
    } else {
      await client.query(`UPDATE ${t.table} SET location = NULL, location_verified = false WHERE id = $1`, [id]);
    }
    await audit({ actorId: user.id, action: `map.pin_${decision}`, entityType, entityId: id, req, details: { note: note ?? null } }, client);
  });
  return { entityType, id, decision };
}

// ---------------------------------------------------------------- service locations

const SERVICE_COLUMNS = {
  name: 'name', locationType: 'location_type', address: 'address', barangayId: 'barangay_id',
  contactInfo: 'contact_info', officeHours: 'office_hours', isActive: 'is_active',
};

const SELECT_SERVICE = `
  SELECT s.id, s.name, s.location_type, s.address, s.barangay_id, br.name AS barangay_name, s.contact_info, s.office_hours,
         s.is_active, s.location_verified, s.data_origin, s.created_at, s.updated_at,
         CASE WHEN s.location IS NULL THEN NULL ELSE ${lat('s.location')} END AS latitude,
         CASE WHEN s.location IS NULL THEN NULL ELSE ${lng('s.location')} END AS longitude
    FROM service_locations s LEFT JOIN barangays br ON br.id = s.barangay_id`;

async function listServiceLocations() {
  const { rows } = await query(`${SELECT_SERVICE} ORDER BY s.is_active DESC, s.name`);
  return { data: rows };
}

async function getServiceLocation(id) {
  const { rows } = await query(`${SELECT_SERVICE} WHERE s.id = $1`, [id]);
  if (!rows[0]) throw notFound('Service location not found');
  return rows[0];
}

const pointSql = (latIdx, lngIdx) =>
  `CASE WHEN $${latIdx}::float8 IS NULL THEN NULL ELSE ST_SetSRID(ST_MakePoint($${lngIdx}::float8, $${latIdx}::float8), 4326)::geography END`;

async function createServiceLocation(user, data, req) {
  const id = await withTransaction(async (client) => {
    const entries = Object.entries(SERVICE_COLUMNS);
    const n = entries.length;
    const { rows } = await client.query(
      `INSERT INTO service_locations (created_by, ${entries.map(([, c]) => c).join(', ')}, location)
       VALUES ($1, ${entries.map((_, i) => `$${i + 2}`).join(', ')}, ${pointSql(n + 2, n + 3)}) RETURNING id`,
      [user.id, ...entries.map(([k]) => data[k] ?? null), data.latitude ?? null, data.longitude ?? null]
    );
    await audit({ actorId: user.id, action: 'service_location.create', entityType: 'service_location', entityId: rows[0].id, req }, client);
    return rows[0].id;
  });
  return getServiceLocation(id);
}

async function updateServiceLocation(user, id, data, req) {
  await withTransaction(async (client) => {
    const { rows } = await client.query(
      `SELECT CASE WHEN location IS NULL THEN NULL ELSE ${lat('location')} END AS lat,
              CASE WHEN location IS NULL THEN NULL ELSE ${lng('location')} END AS lng
         FROM service_locations WHERE id = $1 FOR UPDATE`,
      [id]
    );
    if (!rows[0]) throw notFound('Service location not found');
    const moved = (data.latitude ?? null) !== (rows[0].lat ?? null) || (data.longitude ?? null) !== (rows[0].lng ?? null);
    const entries = Object.entries(SERVICE_COLUMNS);
    const n = entries.length;
    await client.query(
      `UPDATE service_locations SET ${entries.map(([, c], i) => `${c} = $${i + 2}`).join(', ')}, location = ${pointSql(n + 2, n + 3)},
              location_verified = CASE WHEN $${n + 4}::boolean THEN false ELSE location_verified END
        WHERE id = $1`,
      [id, ...entries.map(([k]) => data[k] ?? null), data.latitude ?? null, data.longitude ?? null, moved]
    );
    await audit({ actorId: user.id, action: 'service_location.update', entityType: 'service_location', entityId: id, req,
      details: { location_changed: moved } }, client);
  });
  return getServiceLocation(id);
}

// ---------------------------------------------------------------- barangays

/**
 * Per-barangay counts for staff. Resident counts below the small-count threshold are suppressed.
 * Barangay personnel only see their assigned barangays.
 */
async function barangayStats(user, { barangayId } = {}) {
  const scope = await staffBarangayScope(user);
  if (barangayId != null && scope !== null && !scope.includes(barangayId)) throw forbidden('That barangay is outside your assigned area');
  const threshold = await smallCountThreshold();
  if (scope !== null && !scope.length) {
    return { threshold, rows: [], note: 'You have no assigned barangays yet. Ask an administrator to assign them.' };
  }
  const params = [];
  const where = ['b.is_active', `b.city = 'Cabadbaran City'`];
  if (scope !== null) {
    params.push(scope);
    where.push(`b.id = ANY($${params.length}::int[])`);
  }
  if (barangayId != null) {
    params.push(barangayId);
    where.push(`b.id = $${params.length}`);
  }
  const { rows } = await query(
    `SELECT b.id, b.name, b.psgc_code, b.reference_verified,
            CASE WHEN b.centroid IS NULL THEN NULL ELSE ${lat('b.centroid')} END AS latitude,
            CASE WHEN b.centroid IS NULL THEN NULL ELSE ${lng('b.centroid')} END AS longitude,
            (SELECT count(*)::int FROM resident_profiles rp JOIN users u ON u.id = rp.user_id
              WHERE rp.barangay_id = b.id AND u.deleted_at IS NULL AND u.status = 'active') AS residents,
            (SELECT count(*)::int FROM resident_profiles rp JOIN users u ON u.id = rp.user_id
              WHERE rp.barangay_id = b.id AND u.deleted_at IS NULL AND u.status = 'active' AND rp.open_to_work) AS jobseekers,
            (SELECT count(*)::int FROM job_vacancies v JOIN businesses bz ON bz.id = v.business_id
              WHERE COALESCE(v.barangay_id, bz.barangay_id) = b.id AND ${VACANCY_PUBLIC.replace(/\bb\./g, 'bz.')}) AS open_vacancies,
            (SELECT COALESCE(sum(v.openings), 0)::int FROM job_vacancies v JOIN businesses bz ON bz.id = v.business_id
              WHERE COALESCE(v.barangay_id, bz.barangay_id) = b.id AND ${VACANCY_PUBLIC.replace(/\bb\./g, 'bz.')}) AS openings,
            (SELECT count(*)::int FROM training_programs tp JOIN training_providers pr ON pr.id = tp.provider_id
              WHERE COALESCE(tp.barangay_id, pr.barangay_id) = b.id AND ${TRAINING_PUBLIC}) AS open_training,
            (SELECT count(*)::int FROM service_locations s WHERE s.barangay_id = b.id AND s.is_active) AS service_points
       FROM barangays b
      WHERE ${where.join(' AND ')}
      ORDER BY b.name`,
    params
  );
  const suppress = (n) => (n > 0 && n < threshold ? null : n);
  return {
    threshold,
    rows: rows.map((r) => ({
      ...r,
      residents: suppress(r.residents),
      residents_suppressed: r.residents > 0 && r.residents < threshold,
      jobseekers: suppress(r.jobseekers),
      jobseekers_suppressed: r.jobseekers > 0 && r.jobseekers < threshold,
    })),
  };
}

/** Admin: set or clear a barangay centroid. The source is required and kept in the audit log. */
async function setCentroid(user, barangayId, { latitude, longitude, source }, req) {
  await withTransaction(async (client) => {
    const { rowCount } = await client.query(
      `UPDATE barangays SET centroid = ${pointSql(2, 3)} WHERE id = $1`,
      [barangayId, latitude, longitude]
    );
    if (!rowCount) throw notFound('Barangay not found');
    await audit({ actorId: user.id, action: 'barangay.centroid_set', entityType: 'barangay', entityId: String(barangayId), req,
      details: { latitude, longitude, source } }, client);
  });
  const { rows } = await query(
    `SELECT id, name, CASE WHEN centroid IS NULL THEN NULL ELSE ${lat('centroid')} END AS latitude,
            CASE WHEN centroid IS NULL THEN NULL ELSE ${lng('centroid')} END AS longitude FROM barangays WHERE id = $1`,
    [barangayId]
  );
  return rows[0];
}

module.exports = {
  features, pendingPins, decidePin, propagateOwnerPin, listServiceLocations, getServiceLocation, createServiceLocation,
  updateServiceLocation, barangayStats, setCentroid,
};
