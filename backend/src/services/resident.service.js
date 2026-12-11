'use strict';
const { query, withTransaction } = require('../db/pool');
const { audit } = require('./audit.service');
const { notFound, forbidden } = require('../utils/errors');
const { storeUpload, deleteFileRows, removeStoredFiles } = require('./file.service');
const { notifyUsers } = require('./notification.service');

// ---------------------------------------------------------------- profile read

async function loadProfileParts(residentId) {
  const [profile, skills, education, experience, certifications, categories] = await Promise.all([
    query(
      `SELECT rp.user_id AS id, rp.first_name, rp.middle_name, rp.last_name, rp.suffix, rp.birth_date, rp.sex,
              rp.barangay_id, b.name AS barangay_name, rp.street_address, rp.employment_status,
              rp.education_level_id, el.name AS education_level_name, rp.headline, rp.preferred_location,
              rp.expected_salary_min, rp.work_arrangement, rp.preferred_employment_types, rp.open_to_work,
              rp.share_profile_with_employers, rp.updated_at,
              CASE WHEN u.email LIKE '%.invalid' THEN NULL ELSE u.email END AS email, u.phone, u.data_origin,
              (u.password_hash = '!assisted') AS staff_managed, u.privacy_consent_method,
              rp.assisted_by_user_id, ab.display_name AS assisted_by_name
         FROM resident_profiles rp
         JOIN users u ON u.id = rp.user_id AND u.deleted_at IS NULL
         LEFT JOIN users ab ON ab.id = rp.assisted_by_user_id
         LEFT JOIN barangays b ON b.id = rp.barangay_id
         LEFT JOIN education_levels el ON el.id = rp.education_level_id
        WHERE rp.user_id = $1`,
      [residentId]
    ),
    query(
      `SELECT rs.skill_id, s.name, sc.name AS category, rs.proficiency, rs.years_experience, rs.source
         FROM resident_skills rs JOIN skills s ON s.id = rs.skill_id
         LEFT JOIN skill_categories sc ON sc.id = s.category_id
        WHERE rs.resident_id = $1 ORDER BY rs.proficiency DESC, s.name`,
      [residentId]
    ),
    query(
      `SELECT eb.id, eb.education_level_id, el.name AS education_level_name, eb.school_name, eb.course,
              eb.year_started, eb.year_ended, eb.is_completed
         FROM educational_background eb JOIN education_levels el ON el.id = eb.education_level_id
        WHERE eb.resident_id = $1 ORDER BY el.rank DESC, eb.year_ended DESC NULLS FIRST`,
      [residentId]
    ),
    query(
      `SELECT we.id, we.job_title, we.employer_name, we.category_id, jc.name AS category_name,
              we.start_date, we.end_date, we.is_current, we.description,
              ((COALESCE(we.end_date, CURRENT_DATE) - we.start_date) / 30)::int AS months
         FROM work_experiences we LEFT JOIN job_categories jc ON jc.id = we.category_id
        WHERE we.resident_id = $1 ORDER BY we.is_current DESC, we.start_date DESC`,
      [residentId]
    ),
    query(
      `SELECT c.id, c.name, c.issuing_body, c.credential_number, c.issued_date, c.expiry_date, c.verification_status,
              c.verified_at, f.id AS file_id, f.original_name AS file_name, f.mime_type AS file_type
         FROM certifications c LEFT JOIN files f ON f.id = c.file_id AND f.deleted_at IS NULL
        WHERE c.resident_id = $1 ORDER BY c.issued_date DESC NULLS LAST, c.name`,
      [residentId]
    ),
    query(
      `SELECT jc.id, jc.name FROM resident_preferred_categories rpc
         JOIN job_categories jc ON jc.id = rpc.category_id
        WHERE rpc.resident_id = $1 ORDER BY jc.name`,
      [residentId]
    ),
  ]);
  if (!profile.rows[0]) return null;
  const result = {
    profile: profile.rows[0],
    skills: skills.rows,
    education: education.rows,
    experience: experience.rows,
    certifications: certifications.rows,
    preferredCategories: categories.rows,
  };
  result.experienceMonthsTotal = experience.rows.reduce((sum, e) => sum + Math.max(0, e.months || 0), 0);
  result.completeness = computeCompleteness(result);
  return result;
}

/**
 * Profile completeness: ten equally weighted checks, each with a plain-language hint.
 * Work experience counts informal work, so residents without a formal job history can still complete it.
 */
function computeCompleteness({ profile: p, skills, education, experience, preferredCategories }) {
  const checks = [
    ['personal', 'Add your birth date', Boolean(p.first_name && p.last_name && p.birth_date)],
    ['contact', 'Add a mobile number so employers and PESO can reach you', Boolean(p.phone)],
    ['barangay', 'Select your barangay', Boolean(p.barangay_id)],
    ['education_level', 'Select your highest educational attainment', Boolean(p.education_level_id)],
    ['headline', 'Write a short headline describing what you can do', Boolean(p.headline)],
    ['skills', 'Add at least 3 skills', skills.length >= 3],
    ['education', 'Add at least one school you attended', education.length >= 1],
    ['experience', 'Add any work experience, including informal or family work', experience.length >= 1],
    ['preferred_categories', 'Choose the kinds of work you are interested in', preferredCategories.length >= 1],
    ['expected_salary', 'Enter your expected minimum monthly salary', p.expected_salary_min != null],
  ];
  const done = checks.filter((c) => c[2]).length;
  return {
    percent: Math.round((done / checks.length) * 100),
    missing: checks.filter((c) => !c[2]).map(([key, hint]) => ({ key, hint })),
  };
}

async function getOwnProfile(residentId) {
  const result = await loadProfileParts(residentId);
  if (!result) throw notFound('Resident profile not found');
  return result;
}

// ---------------------------------------------------------------- profile write

const PROFILE_COLUMNS = {
  firstName: 'first_name', middleName: 'middle_name', lastName: 'last_name', suffix: 'suffix',
  birthDate: 'birth_date', sex: 'sex', barangayId: 'barangay_id', streetAddress: 'street_address',
  employmentStatus: 'employment_status', educationLevelId: 'education_level_id', headline: 'headline',
  preferredLocation: 'preferred_location', expectedSalaryMin: 'expected_salary_min',
  workArrangement: 'work_arrangement', preferredEmploymentTypes: 'preferred_employment_types',
  openToWork: 'open_to_work', shareProfileWithEmployers: 'share_profile_with_employers',
};

/** Full replacement of the editable profile fields (PUT semantics; the validator requires all core fields). */
async function updateProfile(residentId, data) {
  await withTransaction(async (client) => {
    const cols = Object.entries(PROFILE_COLUMNS);
    const sets = cols.map(([, col], i) => `${col} = $${i + 2}`);
    const values = cols.map(([k]) => data[k] ?? null);
    const { rowCount } = await client.query(
      `UPDATE resident_profiles SET ${sets.join(', ')} WHERE user_id = $1`,
      [residentId, ...values]
    );
    if (!rowCount) throw notFound('Resident profile not found');
    await client.query(
      `UPDATE users SET phone = $2, display_name = $3 WHERE id = $1`,
      [residentId, data.phone ?? null, `${data.firstName} ${data.lastName}`.trim()]
    );
  });
  return getOwnProfile(residentId);
}

/** Replace the resident's skill list. Skills earned through training/certification keep their source. */
async function replaceSkills(residentId, skills) {
  await withTransaction(async (client) => {
    const ids = skills.map((s) => s.skillId);
    await client.query('DELETE FROM resident_skills WHERE resident_id = $1 AND NOT (skill_id = ANY($2::int[]))', [residentId, ids]);
    for (const s of skills) {
      await client.query(
        `INSERT INTO resident_skills (resident_id, skill_id, proficiency, years_experience)
         VALUES ($1, $2, $3, $4)
         ON CONFLICT (resident_id, skill_id)
         DO UPDATE SET proficiency = EXCLUDED.proficiency, years_experience = EXCLUDED.years_experience`,
        [residentId, s.skillId, s.proficiency, s.yearsExperience ?? null]
      );
    }
  });
  return getOwnProfile(residentId);
}

async function replacePreferredCategories(residentId, categoryIds) {
  await withTransaction(async (client) => {
    await client.query('DELETE FROM resident_preferred_categories WHERE resident_id = $1', [residentId]);
    for (const id of categoryIds) {
      await client.query('INSERT INTO resident_preferred_categories (resident_id, category_id) VALUES ($1, $2)', [residentId, id]);
    }
  });
  return getOwnProfile(residentId);
}

// ---------------------------------------------------------------- owned child records

const CHILD_TABLES = {
  education: {
    table: 'educational_background',
    columns: { educationLevelId: 'education_level_id', schoolName: 'school_name', course: 'course',
      yearStarted: 'year_started', yearEnded: 'year_ended', isCompleted: 'is_completed' },
  },
  experience: {
    table: 'work_experiences',
    columns: { jobTitle: 'job_title', employerName: 'employer_name', categoryId: 'category_id',
      startDate: 'start_date', endDate: 'end_date', isCurrent: 'is_current', description: 'description' },
  },
  certifications: {
    table: 'certifications',
    columns: { name: 'name', issuingBody: 'issuing_body', credentialNumber: 'credential_number',
      issuedDate: 'issued_date', expiryDate: 'expiry_date' },
    // Any edit invalidates a previous verification.
    onUpdate: `, verification_status = 'pending', verified_by = NULL, verified_at = NULL`,
  },
};

const MAX_CHILD_ROWS = 30;

async function createChild(kind, residentId, data) {
  const { table, columns } = CHILD_TABLES[kind];
  const { rows: countRows } = await query(`SELECT count(*) AS n FROM ${table} WHERE resident_id = $1`, [residentId]);
  if (countRows[0].n >= MAX_CHILD_ROWS) throw forbidden(`You can add up to ${MAX_CHILD_ROWS} entries`);
  const entries = Object.entries(columns);
  await query(
    `INSERT INTO ${table} (resident_id, ${entries.map(([, c]) => c).join(', ')})
     VALUES ($1, ${entries.map((_, i) => `$${i + 2}`).join(', ')})`,
    [residentId, ...entries.map(([k]) => data[k] ?? null)]
  );
  return getOwnProfile(residentId);
}

async function updateChild(kind, residentId, id, data) {
  const { table, columns, onUpdate = '' } = CHILD_TABLES[kind];
  const entries = Object.entries(columns);
  const { rowCount } = await query(
    `UPDATE ${table} SET ${entries.map(([, c], i) => `${c} = $${i + 3}`).join(', ')}${onUpdate}
      WHERE id = $1 AND resident_id = $2`,
    [id, residentId, ...entries.map(([k]) => data[k] ?? null)]
  );
  if (!rowCount) throw notFound();
  return getOwnProfile(residentId);
}

async function deleteChild(kind, residentId, id) {
  const { table } = CHILD_TABLES[kind];
  // A certification's uploaded file goes with it (row now, file on disk after commit).
  const removed = await withTransaction(async (client) => {
    const { rows } = await client.query(
      `DELETE FROM ${table} WHERE id = $1 AND resident_id = $2 RETURNING ${kind === 'certifications' ? 'file_id' : 'NULL AS file_id'}`,
      [id, residentId]);
    if (!rows[0]) throw notFound();
    return deleteFileRows(client, [rows[0].file_id]);
  });
  await removeStoredFiles(removed);
  return getOwnProfile(residentId);
}

// ---------------------------------------------------------------- staff access (scoped)

/** null = unrestricted (PESO, super admin); array = barangay ids the staff member may access. */
async function staffBarangayScope(user) {
  if (user.role === 'peso_officer' || user.role === 'super_admin') return null;
  if (user.role === 'barangay_staff') {
    const { rows } = await query('SELECT barangay_id FROM barangay_staff_assignments WHERE user_id = $1', [user.id]);
    return rows.map((r) => r.barangay_id);
  }
  return [];
}

async function listResidentsForStaff(user, { q, barangayId, employmentStatus, page, pageSize }) {
  const scope = await staffBarangayScope(user);
  const where = ['u.deleted_at IS NULL'];
  const params = [];
  const add = (sql, value) => {
    params.push(value);
    where.push(sql.replace('?', `$${params.length}`));
  };
  if (scope) add('rp.barangay_id = ANY(?::int[])', scope);
  if (barangayId) add('rp.barangay_id = ?', barangayId);
  if (employmentStatus) add('rp.employment_status = ?', employmentStatus);
  if (q) add(`(rp.first_name || ' ' || rp.last_name) ILIKE ?`, `%${q.replace(/[%_\\]/g, '\\$&')}%`);
  params.push(pageSize, (page - 1) * pageSize);

  const { rows } = await query(
    `SELECT rp.user_id AS id, rp.first_name, rp.last_name, b.name AS barangay_name, rp.employment_status,
            el.name AS education_level_name, rp.open_to_work, u.data_origin, rp.updated_at,
            (u.password_hash = '!assisted') AS staff_managed,
            (SELECT count(*) FROM resident_skills rs WHERE rs.resident_id = rp.user_id) AS skill_count,
            count(*) OVER () AS total
       FROM resident_profiles rp
       JOIN users u ON u.id = rp.user_id
       LEFT JOIN barangays b ON b.id = rp.barangay_id
       LEFT JOIN education_levels el ON el.id = rp.education_level_id
      WHERE ${where.join(' AND ')}
      ORDER BY rp.last_name, rp.first_name
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  const total = rows[0]?.total ?? 0;
  return { data: rows.map(({ total: _t, ...r }) => r), page, pageSize, total, scope: scope ? 'assigned_barangays' : 'citywide' };
}

/** Staff view of one resident. Every access is audit-logged (personal data access trail). */
async function getResidentForStaff(user, residentId, req) {
  const result = await loadProfileParts(residentId);
  if (!result) throw notFound('Resident not found');
  const scope = await staffBarangayScope(user);
  if (scope && !scope.includes(result.profile.barangay_id)) throw notFound('Resident not found');
  await audit({ actorId: user.id, action: 'resident.view', entityType: 'resident', entityId: residentId, req });
  return result;
}

// ---------------------------------------------------------------- certificate files and verification

/**
 * Attach (or replace) the scanned copy of a certificate. Only PDF, JPG and PNG, checked from the file's bytes.
 * The file belongs to the resident (so account erasure removes it), and any earlier verification is reset.
 */
async function attachCertificateFile(residentId, certId, file) {
  const old = await withTransaction(async (client) => {
    const { rows: [c] } = await client.query(
      'SELECT file_id FROM certifications WHERE id = $1 AND resident_id = $2 FOR UPDATE', [certId, residentId]);
    if (!c) throw notFound('Certification not found');
    const stored = await storeUpload(client, { file, ownerUserId: residentId, purpose: 'certificate' });
    await client.query(
      `UPDATE certifications SET file_id = $2, verification_status = 'pending', verified_by = NULL, verified_at = NULL WHERE id = $1`,
      [certId, stored.id]);
    return deleteFileRows(client, [c.file_id]);
  });
  await removeStoredFiles(old);
  return getOwnProfile(residentId);
}

async function removeCertificateFile(residentId, certId) {
  const old = await withTransaction(async (client) => {
    const { rows: [c] } = await client.query(
      'SELECT file_id FROM certifications WHERE id = $1 AND resident_id = $2 FOR UPDATE', [certId, residentId]);
    if (!c) throw notFound('Certification not found');
    if (!c.file_id) throw notFound('No file is attached to this certification');
    await client.query(
      `UPDATE certifications SET file_id = NULL, verification_status = 'pending', verified_by = NULL, verified_at = NULL WHERE id = $1`,
      [certId]);
    return deleteFileRows(client, [c.file_id]);
  });
  await removeStoredFiles(old);
  return getOwnProfile(residentId);
}

/** PESO marks a certificate verified (checked against the original or the issuer) or not verified. Resident is notified. */
async function decideCertificate(user, residentId, certId, { decision, note }, req) {
  const scope = await staffBarangayScope(user);
  await withTransaction(async (client) => {
    const { rows: [c] } = await client.query(
      `SELECT c.name, rp.barangay_id FROM certifications c JOIN resident_profiles rp ON rp.user_id = c.resident_id
         JOIN users u ON u.id = rp.user_id AND u.deleted_at IS NULL
        WHERE c.id = $1 AND c.resident_id = $2 FOR UPDATE OF c`, [certId, residentId]);
    if (!c || (scope && !scope.includes(c.barangay_id))) throw notFound('Certification not found');
    await client.query(
      'UPDATE certifications SET verification_status = $2, verified_by = $3, verified_at = now() WHERE id = $1',
      [certId, decision, user.id]);
    const verified = decision === 'verified';
    await notifyUsers([residentId], {
      type: 'certificate_review',
      title: verified ? 'Certificate verified' : 'Certificate not verified',
      body: verified
        ? `PESO verified your certificate "${c.name}".`
        : `PESO could not verify your certificate "${c.name}".${note ? ` Reason: ${note}` : ''} Check the details or upload a clearer copy.`,
      link: '/app/profile',
      data: { certification_id: certId },
    }, client);
    await audit({ actorId: user.id, action: `certificate.${decision}`, entityType: 'resident', entityId: residentId, req,
      details: { certification_id: certId, ...(note ? { note } : {}) } }, client);
  });
  return loadProfileParts(residentId);
}

module.exports = {
  getOwnProfile, updateProfile, replaceSkills, replacePreferredCategories,
  createChild, updateChild, deleteChild, attachCertificateFile, removeCertificateFile, decideCertificate, listResidentsForStaff, getResidentForStaff, computeCompleteness, staffBarangayScope,
};
