'use strict';
const { query, withTransaction } = require('../db/pool');
const { audit } = require('./audit.service');
const { notifyUsers, notifyPermissionHolders } = require('./notification.service');
const { isMember } = require('./business.service');
const { notFound, forbidden, unprocessable } = require('../utils/errors');

const PH_TODAY = `(now() AT TIME ZONE 'Asia/Manila')::date`;

/** A vacancy is publicly visible (and recommendable) only when all of these hold. */
const PUBLIC_VISIBLE = `v.deleted_at IS NULL AND v.status = 'approved' AND v.application_deadline >= ${PH_TODAY}
  AND b.verification_status = 'verified' AND b.deleted_at IS NULL`;

const SKILLS_JSON = `(SELECT COALESCE(json_agg(json_build_object(
      'skill_id', s.id, 'name', s.name, 'is_mandatory', vs.is_mandatory, 'min_proficiency', vs.min_proficiency)
      ORDER BY vs.is_mandatory DESC, s.name), '[]'::json)
    FROM job_vacancy_skills vs JOIN skills s ON s.id = vs.skill_id WHERE vs.vacancy_id = v.id)`;

/** @param {boolean} exposeLocation false → coordinates only when verified (public views) */
const selectVacancy = (exposeLocation) => `
  SELECT v.id, v.title, v.description, v.category_id, jc.name AS category_name,
         v.min_education_level_id, el.name AS min_education_level_name, v.education_mandatory,
         v.min_experience_months, v.experience_mandatory, v.salary_min, v.salary_max, v.salary_period,
         v.employment_type, v.work_arrangement, v.address, v.barangay_id, vb.name AS barangay_name, v.municipality,
         v.location_verified,
         CASE WHEN v.location IS NULL ${exposeLocation ? '' : 'OR NOT v.location_verified'} THEN NULL ELSE ST_Y(v.location::geometry) END AS latitude,
         CASE WHEN v.location IS NULL ${exposeLocation ? '' : 'OR NOT v.location_verified'} THEN NULL ELSE ST_X(v.location::geometry) END AS longitude,
         v.openings, v.application_deadline, v.status, v.review_notes, v.published_at, v.closed_at,
         v.data_origin, v.created_at, v.updated_at,
         b.id AS business_id, b.name AS business_name, b.trade_name AS business_trade_name,
         b.verification_status AS business_verification_status,
         ${SKILLS_JSON} AS skills
    FROM job_vacancies v
    JOIN businesses b ON b.id = v.business_id
    JOIN job_categories jc ON jc.id = v.category_id
    LEFT JOIN education_levels el ON el.id = v.min_education_level_id
    LEFT JOIN barangays vb ON vb.id = v.barangay_id`;

const COLUMNS = {
  title: 'title', description: 'description', categoryId: 'category_id', minEducationLevelId: 'min_education_level_id',
  educationMandatory: 'education_mandatory', minExperienceMonths: 'min_experience_months',
  experienceMandatory: 'experience_mandatory', salaryMin: 'salary_min', salaryMax: 'salary_max',
  salaryPeriod: 'salary_period', employmentType: 'employment_type', workArrangement: 'work_arrangement',
  address: 'address', barangayId: 'barangay_id', municipality: 'municipality', openings: 'openings',
  applicationDeadline: 'application_deadline',
};

const like = (q) => `%${q.replace(/[%_\\]/g, '\\$&')}%`;
const strip = (rows) => rows.map(({ total: _t, ...r }) => r);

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
    add(`(to_tsvector('simple', v.title || ' ' || v.description) @@ plainto_tsquery('simple', ?)
          OR v.title ILIKE ? OR b.name ILIKE ? OR b.trade_name ILIKE ?)`, f.q, like(f.q), like(f.q), like(f.q));
  }
  if (f.categoryId) add('v.category_id = ?', f.categoryId);
  if (f.employmentType) add('v.employment_type = ?', f.employmentType);
  if (f.workArrangement) add('v.work_arrangement = ?', f.workArrangement);
  if (f.barangayId) add('v.barangay_id = ?', f.barangayId);
  if (f.municipality) add('v.municipality ILIKE ?', like(f.municipality));
  if (f.minSalary != null) add('COALESCE(v.salary_max, v.salary_min) >= ?', f.minSalary);
  const order = {
    newest: 'v.published_at DESC NULLS LAST, v.created_at DESC',
    deadline: 'v.application_deadline ASC, v.published_at DESC',
    salary: 'COALESCE(v.salary_max, v.salary_min) DESC NULLS LAST, v.published_at DESC',
  }[f.sort];
  params.push(f.pageSize, (f.page - 1) * f.pageSize);
  const result = await query(
    `${selectVacancy(false).replace('SELECT v.id,', 'SELECT count(*) OVER () AS total, v.id,')}
      WHERE ${where.join(' AND ')} ORDER BY ${order}
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  return { data: strip(result.rows), total: result.rows[0]?.total ?? 0, page: f.page, pageSize: f.pageSize };
}

/** Public if visible; otherwise only business members and reviewers may see it. */
async function getVacancy(user, vacancyId) {
  const { rows: pub } = await query(`${selectVacancy(false)} WHERE v.id = $1 AND ${PUBLIC_VISIBLE}`, [vacancyId]);
  const privileged = user && (user.permissions.has('jobs.approve') || (await isMemberOfVacancy(user.id, vacancyId)));
  if (privileged) {
    const { rows } = await query(`${selectVacancy(true)} WHERE v.id = $1 AND v.deleted_at IS NULL`, [vacancyId]);
    if (rows[0]) return { ...rows[0], is_public: Boolean(pub[0]) };
  }
  if (!pub[0]) throw notFound('This vacancy is not available');
  const { review_notes: _n, ...publicView } = pub[0];
  let myApplication = null;
  if (user?.role === 'resident') {
    const { rows } = await query('SELECT id, status, submitted_at FROM job_applications WHERE vacancy_id = $1 AND resident_id = $2', [vacancyId, user.id]);
    myApplication = rows[0] || null;
  }
  return { ...publicView, is_public: true, my_application: myApplication };
}

async function isMemberOfVacancy(userId, vacancyId, runner = { query }) {
  const { rowCount } = await runner.query(
    `SELECT 1 FROM job_vacancies v JOIN employer_members em ON em.business_id = v.business_id
      WHERE v.id = $1 AND em.user_id = $2`,
    [vacancyId, userId]
  );
  return rowCount > 0;
}

// ---------------------------------------------------------------- employer

async function listMine(userId, { status, page, pageSize }) {
  const params = [userId];
  let filter = '';
  if (status) {
    params.push(status);
    filter = `AND v.status = $${params.length}`;
  }
  params.push(pageSize, (page - 1) * pageSize);
  const { rows } = await query(
    `${selectVacancy(true).replace('SELECT v.id,', `SELECT count(*) OVER () AS total,
        (SELECT count(*) FROM job_applications a WHERE a.vacancy_id = v.id AND a.status <> 'withdrawn') AS application_count,
        (SELECT count(*) FROM job_applications a WHERE a.vacancy_id = v.id AND a.status = 'submitted') AS new_application_count,
        v.id,`)}
      JOIN employer_members em ON em.business_id = v.business_id AND em.user_id = $1
     WHERE v.deleted_at IS NULL ${filter}
     ORDER BY v.updated_at DESC
     LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  return { data: strip(rows), total: rows[0]?.total ?? 0, page, pageSize };
}

async function replaceSkills(client, vacancyId, skills) {
  await client.query('DELETE FROM job_vacancy_skills WHERE vacancy_id = $1', [vacancyId]);
  for (const s of skills) {
    await client.query(
      'INSERT INTO job_vacancy_skills (vacancy_id, skill_id, is_mandatory, min_proficiency) VALUES ($1, $2, $3, $4)',
      [vacancyId, s.skillId, s.isMandatory, s.minProficiency]
    );
  }
}

/** Vacancy location: its own pin (unverified until reviewed), else the business pin with the business's verified flag. */
const LOCATION_SQL = (latIdx, lngIdx) => `
  CASE WHEN $${latIdx}::float8 IS NULL THEN b.location
       ELSE ST_SetSRID(ST_MakePoint($${lngIdx}::float8, $${latIdx}::float8), 4326)::geography END`;
const LOCATION_VERIFIED_SQL = (latIdx) => `CASE WHEN $${latIdx}::float8 IS NULL THEN b.location_verified ELSE false END`;

async function notifyReviewers(client, vacancyId, title, resubmitted = false) {
  await notifyPermissionHolders('jobs.approve', {
    type: 'admin_alert',
    title: resubmitted ? 'Vacancy changed and needs review' : 'New vacancy awaiting approval',
    body: `"${title}" is waiting for approval.`,
    link: `/app/review/vacancies/${vacancyId}`,
  }, client);
}

async function createVacancy(user, data, req) {
  const vacancyId = await withTransaction(async (client) => {
    const { rows } = await client.query('SELECT verification_status FROM businesses WHERE id = $1 AND deleted_at IS NULL', [data.businessId]);
    if (!rows[0] || !(await isMember(user.id, data.businessId, client))) throw notFound('Business not found');
    if (rows[0].verification_status !== 'verified') {
      throw forbidden('Your business must be verified by PESO before you can post vacancies');
    }
    const entries = Object.entries(COLUMNS);
    const n = entries.length;
    const status = data.submit ? 'pending_approval' : 'draft';
    const { rows: created } = await client.query(
      `INSERT INTO job_vacancies (business_id, posted_by, status, ${entries.map(([, c]) => c).join(', ')}, location, location_verified)
       SELECT b.id, $2, $3, ${entries.map((_, i) => `$${i + 4}`).join(', ')}, ${LOCATION_SQL(n + 4, n + 5)}, ${LOCATION_VERIFIED_SQL(n + 4)}
         FROM businesses b WHERE b.id = $1
       RETURNING id`,
      [data.businessId, user.id, status, ...entries.map(([k]) => data[k] ?? null), data.latitude ?? null, data.longitude ?? null]
    );
    const id = created[0].id;
    await replaceSkills(client, id, data.skills);
    await audit({ actorId: user.id, action: 'vacancy.create', entityType: 'vacancy', entityId: id, req, details: { status } }, client);
    if (status === 'pending_approval') await notifyReviewers(client, id, data.title);
    return id;
  });
  return getVacancy(user, vacancyId);
}

async function lockOwnVacancy(client, user, vacancyId) {
  const { rows } = await client.query(
    'SELECT id, status, title, business_id FROM job_vacancies WHERE id = $1 AND deleted_at IS NULL FOR UPDATE',
    [vacancyId]
  );
  if (!rows[0] || !(await isMemberOfVacancy(user.id, vacancyId, client))) throw notFound('Vacancy not found');
  return rows[0];
}

async function updateVacancy(user, vacancyId, data, req) {
  await withTransaction(async (client) => {
    const v = await lockOwnVacancy(client, user, vacancyId);
    if (['closed', 'expired'].includes(v.status)) throw forbidden('Closed or expired vacancies cannot be edited. Post a new vacancy instead.');
    // An approved vacancy that changes must be reviewed again before it is public.
    const status = v.status === 'approved' ? 'pending_approval' : v.status;
    const entries = Object.entries(COLUMNS);
    const n = entries.length;
    await client.query(
      `UPDATE job_vacancies v SET ${entries.map(([, c], i) => `${c} = $${i + 2}`).join(', ')},
              location = ${LOCATION_SQL(n + 2, n + 3)}, location_verified = ${LOCATION_VERIFIED_SQL(n + 2)},
              status = $${n + 4}::text
         FROM businesses b WHERE b.id = v.business_id AND v.id = $1`,
      [vacancyId, ...entries.map(([k]) => data[k] ?? null), data.latitude ?? null, data.longitude ?? null, status]
    );
    await replaceSkills(client, vacancyId, data.skills);
    await audit({ actorId: user.id, action: 'vacancy.update', entityType: 'vacancy', entityId: vacancyId, req,
      details: { status_before: v.status, status_after: status } }, client);
    if (v.status === 'approved') await notifyReviewers(client, vacancyId, data.title, true);
  });
  return getVacancy(user, vacancyId);
}

async function submitVacancy(user, vacancyId, req) {
  await withTransaction(async (client) => {
    const v = await lockOwnVacancy(client, user, vacancyId);
    if (!['draft', 'rejected'].includes(v.status)) throw unprocessable('Only drafts or rejected vacancies can be submitted');
    const { rows } = await client.query(
      `SELECT b.verification_status, v.application_deadline >= ${PH_TODAY} AS deadline_ok
         FROM job_vacancies v JOIN businesses b ON b.id = v.business_id WHERE v.id = $1`,
      [vacancyId]
    );
    if (rows[0].verification_status !== 'verified') throw forbidden('Your business must be verified by PESO before you can post vacancies');
    if (!rows[0].deadline_ok) throw unprocessable('The application deadline has passed. Update it before submitting.');
    await client.query(`UPDATE job_vacancies SET status = 'pending_approval' WHERE id = $1`, [vacancyId]);
    await audit({ actorId: user.id, action: 'vacancy.submit', entityType: 'vacancy', entityId: vacancyId, req }, client);
    await notifyReviewers(client, vacancyId, v.title);
  });
  return getVacancy(user, vacancyId);
}

async function closeVacancy(user, vacancyId, req) {
  await withTransaction(async (client) => {
    const v = await lockOwnVacancy(client, user, vacancyId);
    if (!['approved', 'pending_approval'].includes(v.status)) throw unprocessable('Only open vacancies can be closed');
    await client.query(`UPDATE job_vacancies SET status = 'closed', closed_at = now() WHERE id = $1`, [vacancyId]);
    await audit({ actorId: user.id, action: 'vacancy.close', entityType: 'vacancy', entityId: vacancyId, req }, client);
  });
  return getVacancy(user, vacancyId);
}

/** Drafts and rejected vacancies without applications may be deleted (soft delete). */
async function deleteVacancy(user, vacancyId, req) {
  await withTransaction(async (client) => {
    const v = await lockOwnVacancy(client, user, vacancyId);
    if (!['draft', 'rejected'].includes(v.status)) throw unprocessable('Only drafts or rejected vacancies can be deleted. Close it instead.');
    await client.query('UPDATE job_vacancies SET deleted_at = now() WHERE id = $1', [vacancyId]);
    await audit({ actorId: user.id, action: 'vacancy.delete', entityType: 'vacancy', entityId: vacancyId, req }, client);
  });
}

// ---------------------------------------------------------------- PESO review

async function reviewQueue({ status, q, page, pageSize }) {
  const params = [status];
  let search = '';
  if (q) {
    params.push(like(q));
    search = `AND (v.title ILIKE $2 OR b.name ILIKE $2)`;
  }
  params.push(pageSize, (page - 1) * pageSize);
  const { rows } = await query(
    `${selectVacancy(true).replace('SELECT v.id,', 'SELECT count(*) OVER () AS total, v.id,')}
      WHERE v.deleted_at IS NULL AND v.status = $1 ${search}
      ORDER BY v.updated_at ASC
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  return { data: strip(rows), total: rows[0]?.total ?? 0, page, pageSize };
}

async function reviewVacancy(user, vacancyId, { decision, notes, locationVerified }, req) {
  await withTransaction(async (client) => {
    const { rows } = await client.query(
      `SELECT v.status, v.title, v.business_id, v.location IS NOT NULL AS has_location, b.verification_status,
              v.application_deadline >= ${PH_TODAY} AS deadline_ok
         FROM job_vacancies v JOIN businesses b ON b.id = v.business_id
        WHERE v.id = $1 AND v.deleted_at IS NULL FOR UPDATE OF v`,
      [vacancyId]
    );
    const v = rows[0];
    if (!v) throw notFound('Vacancy not found');
    if (v.status !== 'pending_approval') throw unprocessable('Only vacancies awaiting approval can be reviewed');
    if (decision === 'approved') {
      if (v.verification_status !== 'verified') throw unprocessable('The business is no longer verified');
      if (!v.deadline_ok) throw unprocessable('The application deadline has already passed');
      if (locationVerified && !v.has_location) throw unprocessable('This vacancy has no map location to verify');
    }
    await client.query(
      `UPDATE job_vacancies SET status = $2::text, review_notes = $3, reviewed_by = $4, reviewed_at = now(),
              published_at = CASE WHEN $2::text = 'approved' THEN COALESCE(published_at, now()) ELSE published_at END,
              location_verified = CASE WHEN $2::text = 'approved' AND $5::boolean THEN true ELSE location_verified END
        WHERE id = $1`,
      [vacancyId, decision, notes ?? null, user.id, locationVerified]
    );
    await audit({ actorId: user.id, action: `vacancy.${decision}`, entityType: 'vacancy', entityId: vacancyId, req,
      details: { notes: notes ?? null } }, client);
    const { rows: members } = await client.query('SELECT user_id FROM employer_members WHERE business_id = $1', [v.business_id]);
    await notifyUsers(members.map((m) => m.user_id), {
      type: 'vacancy_review',
      title: decision === 'approved' ? 'Vacancy approved' : 'Vacancy needs changes',
      body: decision === 'approved' ? `"${v.title}" is now published.` : `"${v.title}" was not approved: ${notes}`,
      link: '/app/vacancies',
      data: { vacancy_id: vacancyId, decision },
    }, client);
  });
  return getVacancy(user, vacancyId);
}

/** Marks approved vacancies past their deadline as expired. Safe to run repeatedly. */
async function expireVacancies() {
  const { rowCount } = await query(
    `UPDATE job_vacancies SET status = 'expired', closed_at = now()
      WHERE status = 'approved' AND application_deadline < ${PH_TODAY} AND deleted_at IS NULL`
  );
  return rowCount;
}

/** Number of open vacancies: the only job information shown to visitors who are not signed in. */
async function openCount() {
  const { rows } = await query(`SELECT count(*)::int AS open FROM job_vacancies v JOIN businesses b ON b.id = v.business_id WHERE ${PUBLIC_VISIBLE}`);
  return { open: rows[0].open };
}

module.exports = {
  openCount, searchPublic, getVacancy, listMine, createVacancy, updateVacancy, submitVacancy, closeVacancy, deleteVacancy,
  reviewQueue, reviewVacancy, expireVacancies, isMemberOfVacancy, PUBLIC_VISIBLE, PH_TODAY, selectVacancy,
};
