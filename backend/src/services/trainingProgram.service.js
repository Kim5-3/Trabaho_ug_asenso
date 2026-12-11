'use strict';
/**
 * Training programmes: drafted by a verified provider, approved by PESO, then public until the application deadline.
 */
const { query, withTransaction } = require('../db/pool');
const { audit } = require('./audit.service');
const { notifyUsers, notifyPermissionHolders } = require('./notification.service');
const { isMember, memberIds } = require('./orgStaff.service');
const { notFound, forbidden, unprocessable } = require('../utils/errors');

const PH_TODAY = `(now() AT TIME ZONE 'Asia/Manila')::date`;

/** A programme is public only when all of these hold. */
const PUBLIC_VISIBLE = `tp.deleted_at IS NULL AND tp.status = 'approved' AND tp.application_deadline >= ${PH_TODAY}
  AND pr.verification_status = 'verified' AND pr.deleted_at IS NULL`;

const SKILLS_JSON = `(SELECT COALESCE(json_agg(json_build_object('skill_id', s.id, 'name', s.name) ORDER BY s.name), '[]'::json)
    FROM training_program_skills ps JOIN skills s ON s.id = ps.skill_id WHERE ps.program_id = tp.id)`;

const OCCUPIED = `(SELECT count(*)::int FROM training_enrollments e WHERE e.program_id = tp.id AND e.status IN ('accepted', 'enrolled', 'completed'))`;

/** @param {boolean} exposeLocation false → coordinates only when verified (public views) */
const selectProgram = (exposeLocation) => `
  SELECT tp.id, tp.title, tp.description, tp.category_id, pc.name AS category_name, tp.eligibility,
         tp.min_education_level_id, el.name AS min_education_level_name, tp.duration_hours, tp.schedule_text,
         tp.start_date, tp.end_date, tp.delivery_mode, tp.address, tp.barangay_id, tb.name AS barangay_name,
         tp.location_verified,
         CASE WHEN tp.location IS NULL ${exposeLocation ? '' : 'OR NOT tp.location_verified'} THEN NULL ELSE ST_Y(tp.location::geometry) END AS latitude,
         CASE WHEN tp.location IS NULL ${exposeLocation ? '' : 'OR NOT tp.location_verified'} THEN NULL ELSE ST_X(tp.location::geometry) END AS longitude,
         tp.slots, ${OCCUPIED} AS slots_taken, tp.fee, tp.application_deadline, tp.status, tp.review_notes, tp.reviewed_at,
         tp.data_origin, tp.created_at, tp.updated_at,
         pr.id AS provider_id, pr.name AS provider_name, pr.provider_type, pr.verification_status AS provider_verification_status,
         CASE WHEN pr.verification_status = 'verified' THEN pr.accreditation_claim END AS provider_accreditation,
         ${SKILLS_JSON} AS skills
    FROM training_programs tp
    JOIN training_providers pr ON pr.id = tp.provider_id
    JOIN program_categories pc ON pc.id = tp.category_id
    LEFT JOIN education_levels el ON el.id = tp.min_education_level_id
    LEFT JOIN barangays tb ON tb.id = tp.barangay_id`;

const COLUMNS = {
  title: 'title', description: 'description', categoryId: 'category_id', eligibility: 'eligibility',
  minEducationLevelId: 'min_education_level_id', durationHours: 'duration_hours', scheduleText: 'schedule_text',
  startDate: 'start_date', endDate: 'end_date', deliveryMode: 'delivery_mode', address: 'address', barangayId: 'barangay_id',
  slots: 'slots', fee: 'fee', applicationDeadline: 'application_deadline',
};

const like = (q) => `%${q.replace(/[%_\\]/g, '\\$&')}%`;
const strip = (rows) => rows.map(({ total: _t, ...r }) => r);

/** Own pin (unverified until reviewed), else the provider's pin with its verified flag. */
const LOCATION_SQL = (latIdx, lngIdx) => `
  CASE WHEN $${latIdx}::float8 IS NULL THEN pr.location
       ELSE ST_SetSRID(ST_MakePoint($${lngIdx}::float8, $${latIdx}::float8), 4326)::geography END`;
const LOCATION_VERIFIED_SQL = (latIdx) => `CASE WHEN $${latIdx}::float8 IS NULL THEN pr.location_verified ELSE false END`;

async function isProviderMemberOfProgram(userId, programId, runner = { query }) {
  const { rowCount } = await runner.query(
    `SELECT 1 FROM training_programs tp JOIN training_providers pr ON pr.id = tp.provider_id
       JOIN provider_members pm ON pm.provider_id = pr.id AND pm.user_id = $2
      WHERE tp.id = $1 AND pr.deleted_at IS NULL`,
    [programId, userId]
  );
  return rowCount > 0;
}

// ---------------------------------------------------------------- public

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
    add(`(to_tsvector('simple', tp.title || ' ' || tp.description) @@ plainto_tsquery('simple', ?)
          OR tp.title ILIKE ? OR pr.name ILIKE ?)`, f.q, like(f.q), like(f.q));
  }
  if (f.categoryId) add('tp.category_id = ?', f.categoryId);
  if (f.skillId) add('EXISTS (SELECT 1 FROM training_program_skills ps WHERE ps.program_id = tp.id AND ps.skill_id = ?)', f.skillId);
  if (f.deliveryMode) add('tp.delivery_mode = ?', f.deliveryMode);
  if (f.barangayId) add('tp.barangay_id = ?', f.barangayId);
  if (f.freeOnly) where.push('tp.fee = 0');
  const order = {
    newest: 'tp.reviewed_at DESC NULLS LAST, tp.created_at DESC',
    deadline: 'tp.application_deadline ASC, tp.reviewed_at DESC',
    start: 'tp.start_date ASC NULLS LAST, tp.application_deadline ASC',
  }[f.sort];
  params.push(f.pageSize, (f.page - 1) * f.pageSize);
  const { rows } = await query(
    `${selectProgram(false).replace('SELECT tp.id,', 'SELECT count(*) OVER () AS total, tp.id,')}
      WHERE ${where.join(' AND ')} ORDER BY ${order}
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  return { data: strip(rows).map(({ review_notes: _n, ...r }) => r), total: rows[0]?.total ?? 0, page: f.page, pageSize: f.pageSize };
}

/** Public if visible; otherwise only the provider owner and reviewers may see it. */
async function getProgram(user, programId) {
  const { rows: pub } = await query(`${selectProgram(false)} WHERE tp.id = $1 AND ${PUBLIC_VISIBLE}`, [programId]);
  const privileged = user && (user.permissions.has('training.approve') || (await isProviderMemberOfProgram(user.id, programId)));
  if (privileged) {
    const { rows } = await query(`${selectProgram(true)} WHERE tp.id = $1 AND tp.deleted_at IS NULL`, [programId]);
    if (rows[0]) return { ...rows[0], is_public: Boolean(pub[0]) };
  }
  if (!pub[0]) throw notFound('This training programme is not available');
  const { review_notes: _n, ...publicView } = pub[0];
  let myEnrollment = null;
  if (user?.role === 'resident') {
    const { rows } = await query('SELECT id, status, applied_at FROM training_enrollments WHERE program_id = $1 AND resident_id = $2', [programId, user.id]);
    myEnrollment = rows[0] || null;
  }
  return { ...publicView, is_public: true, my_enrollment: myEnrollment };
}

// ---------------------------------------------------------------- provider

async function listMine(userId, { status, page, pageSize }) {
  const params = [userId];
  let filter = '';
  if (status) {
    params.push(status);
    filter = `AND tp.status = $${params.length}`;
  }
  params.push(pageSize, (page - 1) * pageSize);
  const { rows } = await query(
    `${selectProgram(true).replace('SELECT tp.id,', `SELECT count(*) OVER () AS total,
        (SELECT count(*)::int FROM training_enrollments e WHERE e.program_id = tp.id AND e.status <> 'withdrawn') AS enrollment_count,
        (SELECT count(*)::int FROM training_enrollments e WHERE e.program_id = tp.id AND e.status = 'applied') AS new_enrollment_count,
        tp.id,`)}
     WHERE tp.deleted_at IS NULL AND pr.deleted_at IS NULL ${filter}
       AND EXISTS (SELECT 1 FROM provider_members pm WHERE pm.provider_id = pr.id AND pm.user_id = $1)
     ORDER BY tp.updated_at DESC
     LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  return { data: strip(rows), total: rows[0]?.total ?? 0, page, pageSize };
}

async function checkReferences(client, data) {
  const { rowCount } = await client.query(`SELECT 1 FROM program_categories WHERE id = $1 AND domain = 'training'`, [data.categoryId]);
  if (!rowCount) throw unprocessable('Choose a training category');
  const { rows } = await client.query('SELECT count(*)::int AS n FROM skills WHERE id = ANY($1::int[])', [data.skills]);
  if (rows[0].n !== data.skills.length) throw unprocessable('One or more skills do not exist');
}

async function replaceSkills(client, programId, skills) {
  await client.query('DELETE FROM training_program_skills WHERE program_id = $1', [programId]);
  await client.query(
    'INSERT INTO training_program_skills (program_id, skill_id) SELECT $1, unnest($2::int[])',
    [programId, skills]
  );
}

async function notifyReviewers(client, programId, title, resubmitted = false) {
  await notifyPermissionHolders('training.approve', {
    type: 'admin_alert',
    title: resubmitted ? 'Training programme changed and needs review' : 'New training programme awaiting approval',
    body: `"${title}" is waiting for approval.`,
    link: `/app/review/training/${programId}`,
  }, client);
}

async function createProgram(user, data, req) {
  const programId = await withTransaction(async (client) => {
    const { rows } = await client.query(
      'SELECT verification_status FROM training_providers WHERE id = $1 AND deleted_at IS NULL',
      [data.providerId]
    );
    if (!rows[0] || !(await isMember(client, 'training_provider', data.providerId, user.id))) throw notFound('Training provider not found');
    if (rows[0].verification_status !== 'verified') {
      throw forbidden('Your institution must be verified by PESO before you can publish training programmes');
    }
    await checkReferences(client, data);
    const entries = Object.entries(COLUMNS);
    const n = entries.length;
    const status = data.submit ? 'pending_approval' : 'draft';
    const { rows: created } = await client.query(
      `INSERT INTO training_programs (provider_id, created_by, status, ${entries.map(([, c]) => c).join(', ')}, location, location_verified)
       SELECT pr.id, $2, $3::listing_status, ${entries.map((_, i) => `$${i + 4}`).join(', ')}, ${LOCATION_SQL(n + 4, n + 5)}, ${LOCATION_VERIFIED_SQL(n + 4)}
         FROM training_providers pr WHERE pr.id = $1
       RETURNING id`,
      [data.providerId, user.id, status, ...entries.map(([k]) => data[k] ?? null), data.latitude ?? null, data.longitude ?? null]
    );
    const id = created[0].id;
    await replaceSkills(client, id, data.skills);
    await audit({ actorId: user.id, action: 'training_program.create', entityType: 'training_program', entityId: id, req, details: { status } }, client);
    if (status === 'pending_approval') await notifyReviewers(client, id, data.title);
    return id;
  });
  return getProgram(user, programId);
}

async function lockOwnProgram(client, user, programId) {
  const { rows } = await client.query(
    'SELECT id, status, title, provider_id FROM training_programs WHERE id = $1 AND deleted_at IS NULL FOR UPDATE',
    [programId]
  );
  if (!rows[0] || !(await isProviderMemberOfProgram(user.id, programId, client))) throw notFound('Training programme not found');
  return rows[0];
}

async function updateProgram(user, programId, data, req) {
  await withTransaction(async (client) => {
    const p = await lockOwnProgram(client, user, programId);
    if (['closed', 'expired'].includes(p.status)) throw forbidden('Closed or expired programmes cannot be edited. Create a new programme instead.');
    await checkReferences(client, data);
    const { rows: occ } = await client.query(
      `SELECT count(*)::int AS n FROM training_enrollments WHERE program_id = $1 AND status IN ('accepted', 'enrolled', 'completed')`,
      [programId]
    );
    if (data.slots < occ[0].n) throw unprocessable(`${occ[0].n} learners are already accepted. Slots cannot be lower than that.`);
    // An approved programme that changes must be reviewed again before it is public.
    const status = p.status === 'approved' ? 'pending_approval' : p.status;
    const entries = Object.entries(COLUMNS);
    const n = entries.length;
    await client.query(
      `UPDATE training_programs tp SET ${entries.map(([, c], i) => `${c} = $${i + 2}`).join(', ')},
              location = ${LOCATION_SQL(n + 2, n + 3)}, location_verified = ${LOCATION_VERIFIED_SQL(n + 2)},
              status = $${n + 4}::listing_status
         FROM training_providers pr WHERE pr.id = tp.provider_id AND tp.id = $1`,
      [programId, ...entries.map(([k]) => data[k] ?? null), data.latitude ?? null, data.longitude ?? null, status]
    );
    await replaceSkills(client, programId, data.skills);
    await audit({ actorId: user.id, action: 'training_program.update', entityType: 'training_program', entityId: programId, req,
      details: { status_before: p.status, status_after: status } }, client);
    if (p.status === 'approved') await notifyReviewers(client, programId, data.title, true);
  });
  return getProgram(user, programId);
}

async function submitProgram(user, programId, req) {
  await withTransaction(async (client) => {
    const p = await lockOwnProgram(client, user, programId);
    if (!['draft', 'rejected'].includes(p.status)) throw unprocessable('Only drafts or rejected programmes can be submitted');
    const { rows } = await client.query(
      `SELECT pr.verification_status, tp.application_deadline >= ${PH_TODAY} AS deadline_ok
         FROM training_programs tp JOIN training_providers pr ON pr.id = tp.provider_id WHERE tp.id = $1`,
      [programId]
    );
    if (rows[0].verification_status !== 'verified') throw forbidden('Your institution must be verified by PESO before you can publish training programmes');
    if (!rows[0].deadline_ok) throw unprocessable('The application deadline has passed. Update it before submitting.');
    await client.query(`UPDATE training_programs SET status = 'pending_approval' WHERE id = $1`, [programId]);
    await audit({ actorId: user.id, action: 'training_program.submit', entityType: 'training_program', entityId: programId, req }, client);
    await notifyReviewers(client, programId, p.title);
  });
  return getProgram(user, programId);
}

async function closeProgram(user, programId, req) {
  await withTransaction(async (client) => {
    const p = await lockOwnProgram(client, user, programId);
    if (!['approved', 'pending_approval'].includes(p.status)) throw unprocessable('Only open programmes can be closed');
    await client.query(`UPDATE training_programs SET status = 'closed' WHERE id = $1`, [programId]);
    await audit({ actorId: user.id, action: 'training_program.close', entityType: 'training_program', entityId: programId, req }, client);
  });
  return getProgram(user, programId);
}

/** Drafts and rejected programmes may be deleted (soft delete). */
async function deleteProgram(user, programId, req) {
  await withTransaction(async (client) => {
    const p = await lockOwnProgram(client, user, programId);
    if (!['draft', 'rejected'].includes(p.status)) throw unprocessable('Only drafts or rejected programmes can be deleted. Close it instead.');
    await client.query('UPDATE training_programs SET deleted_at = now() WHERE id = $1', [programId]);
    await audit({ actorId: user.id, action: 'training_program.delete', entityType: 'training_program', entityId: programId, req }, client);
  });
}

// ---------------------------------------------------------------- PESO review

async function reviewQueue({ status, q, page, pageSize }) {
  const params = [status];
  let search = '';
  if (q) {
    params.push(like(q));
    search = 'AND (tp.title ILIKE $2 OR pr.name ILIKE $2)';
  }
  params.push(pageSize, (page - 1) * pageSize);
  const { rows } = await query(
    `${selectProgram(true).replace('SELECT tp.id,', 'SELECT count(*) OVER () AS total, tp.id,')}
      WHERE tp.deleted_at IS NULL AND tp.status = $1::listing_status ${search}
      ORDER BY tp.updated_at ASC
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  return { data: strip(rows), total: rows[0]?.total ?? 0, page, pageSize };
}

async function reviewProgram(user, programId, { decision, notes, locationVerified }, req) {
  await withTransaction(async (client) => {
    const { rows } = await client.query(
      `SELECT tp.status, tp.title, tp.provider_id, tp.location IS NOT NULL AS has_location, pr.verification_status,
              tp.application_deadline >= ${PH_TODAY} AS deadline_ok
         FROM training_programs tp JOIN training_providers pr ON pr.id = tp.provider_id
        WHERE tp.id = $1 AND tp.deleted_at IS NULL FOR UPDATE OF tp`,
      [programId]
    );
    const p = rows[0];
    if (!p) throw notFound('Training programme not found');
    if (p.status !== 'pending_approval') throw unprocessable('Only programmes awaiting approval can be reviewed');
    if (decision === 'approved') {
      if (p.verification_status !== 'verified') throw unprocessable('The training provider is no longer verified');
      if (!p.deadline_ok) throw unprocessable('The application deadline has already passed');
      if (locationVerified && !p.has_location) throw unprocessable('This programme has no map location to verify');
    }
    await client.query(
      `UPDATE training_programs SET status = $2::listing_status, review_notes = $3, reviewed_by = $4, reviewed_at = now(),
              location_verified = CASE WHEN $2::text = 'approved' AND $5::boolean THEN true ELSE location_verified END
        WHERE id = $1`,
      [programId, decision, notes ?? null, user.id, locationVerified]
    );
    await audit({ actorId: user.id, action: `training_program.${decision}`, entityType: 'training_program', entityId: programId, req,
      details: { notes: notes ?? null } }, client);
    await notifyUsers(await memberIds(client, 'training_provider', p.provider_id), {
      type: 'training_review',
      title: decision === 'approved' ? 'Training programme approved' : 'Training programme needs changes',
      body: decision === 'approved' ? `"${p.title}" is now published.` : `"${p.title}" was not approved: ${notes}`,
      link: '/app/programs',
      data: { training_program_id: programId, decision },
    }, client);
  });
  return getProgram(user, programId);
}

/** Marks approved programmes past their application deadline as expired. Safe to run repeatedly. */
async function expirePrograms() {
  const { rowCount } = await query(
    `UPDATE training_programs SET status = 'expired'
      WHERE status = 'approved' AND application_deadline < ${PH_TODAY} AND deleted_at IS NULL`
  );
  return rowCount;
}

module.exports = {
  searchPublic, getProgram, listMine, createProgram, updateProgram, submitProgram, closeProgram, deleteProgram,
  reviewQueue, reviewProgram, expirePrograms, isProviderMemberOfProgram, PUBLIC_VISIBLE,
};
