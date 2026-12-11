'use strict';
/**
 * PESO's certificate lists (certificates.verify): residents' own certifications to check, and training completion
 * certificates uploaded by providers. Read-only lists limited to the staff member's barangay scope; decisions use
 * resident.service.decideCertificate, downloads go through the audited file download. Erased accounts are left out.
 */
const { query } = require('../db/pool');
const { staffBarangayScope } = require('./resident.service');

const like = (q) => `%${q.replace(/[%_\\]/g, '\\$&')}%`;

function whereBuilder() {
  const where = ['u.deleted_at IS NULL'];
  const params = [];
  const add = (sql, value) => {
    params.push(value);
    where.push(sql.replaceAll('?', `$${params.length}`));
  };
  return { where, params, add };
}

/**
 * Residents' certifications. Pending ones list copies first, oldest first (a queue); decided ones newest decision first.
 * `counts` gives the number per status for the same search, barangay and copy filters.
 */
async function listResidentCertificates(user, { status, q, barangayId, withCopy, page, pageSize }) {
  const scope = await staffBarangayScope(user);
  const { where, params, add } = whereBuilder();
  if (scope) add('rp.barangay_id = ANY(?::int[])', scope);
  if (barangayId) add('rp.barangay_id = ?', barangayId);
  if (withCopy) where.push('c.file_id IS NOT NULL');
  if (q) add(`((rp.first_name || ' ' || rp.last_name) ILIKE ? OR c.name ILIKE ? OR c.issuing_body ILIKE ?)`, like(q));

  const from = `FROM certifications c
    JOIN resident_profiles rp ON rp.user_id = c.resident_id
    JOIN users u ON u.id = rp.user_id
    LEFT JOIN barangays b ON b.id = rp.barangay_id
    LEFT JOIN files f ON f.id = c.file_id AND f.deleted_at IS NULL
    LEFT JOIN users vb ON vb.id = c.verified_by`;

  const { rows: countRows } = await query(
    `SELECT c.verification_status AS status, count(*)::int AS n ${from} WHERE ${where.join(' AND ')} GROUP BY 1`, params);
  const counts = Object.fromEntries(countRows.map((r) => [r.status, r.n]));

  const listParams = [...params, status, pageSize, (page - 1) * pageSize];
  const n = listParams.length;
  const { rows } = await query(
    `SELECT c.id, c.resident_id, rp.first_name, rp.last_name, b.name AS barangay_name, (u.password_hash = '!assisted') AS staff_managed,
            c.name, c.issuing_body, c.credential_number, c.issued_date, c.expiry_date, c.verification_status, c.verified_at,
            vb.display_name AS verified_by_name, c.created_at,
            f.id AS file_id, f.original_name AS file_name, f.mime_type AS file_type, f.created_at AS file_uploaded_at,
            count(*) OVER () AS total
       ${from}
      WHERE ${where.join(' AND ')} AND c.verification_status = $${n - 2}
      ORDER BY CASE WHEN c.verification_status = 'pending' THEN (f.id IS NULL)::int END,
               CASE WHEN c.verification_status = 'pending' THEN coalesce(f.created_at, c.created_at) END ASC,
               c.verified_at DESC NULLS LAST, c.created_at DESC
      LIMIT $${n - 1} OFFSET $${n}`,
    listParams);
  return {
    data: rows.map(({ total: _t, ...r }) => r), total: rows[0]?.total ?? 0, page, pageSize, counts,
    scope: scope ? 'assigned_barangays' : 'citywide',
  };
}

/** Completion certificates providers uploaded for completed trainings, newest first. */
async function listTrainingCertificates(user, { q, barangayId, page, pageSize }) {
  const scope = await staffBarangayScope(user);
  const { where, params, add } = whereBuilder();
  where.push('e.certificate_file_id IS NOT NULL');
  if (scope) add('rp.barangay_id = ANY(?::int[])', scope);
  if (barangayId) add('rp.barangay_id = ?', barangayId);
  if (q) add(`((rp.first_name || ' ' || rp.last_name) ILIKE ? OR tp.title ILIKE ? OR pr.name ILIKE ?)`, like(q));
  params.push(pageSize, (page - 1) * pageSize);
  const { rows } = await query(
    `SELECT e.id, e.resident_id, rp.first_name, rp.last_name, b.name AS barangay_name, e.completed_at,
            tp.id AS program_id, tp.title AS program_title, pr.name AS provider_name,
            f.id AS file_id, f.original_name AS file_name, f.mime_type AS file_type, f.created_at AS file_uploaded_at,
            count(*) OVER () AS total
       FROM training_enrollments e
       JOIN files f ON f.id = e.certificate_file_id AND f.deleted_at IS NULL
       JOIN training_programs tp ON tp.id = e.program_id
       JOIN training_providers pr ON pr.id = tp.provider_id
       JOIN resident_profiles rp ON rp.user_id = e.resident_id
       JOIN users u ON u.id = rp.user_id
       LEFT JOIN barangays b ON b.id = rp.barangay_id
      WHERE ${where.join(' AND ')}
      ORDER BY f.created_at DESC
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params);
  return { data: rows.map(({ total: _t, ...r }) => r), total: rows[0]?.total ?? 0, page, pageSize, scope: scope ? 'assigned_barangays' : 'citywide' };
}

module.exports = { listResidentCertificates, listTrainingCertificates };
