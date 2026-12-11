'use strict';
/**
 * Account erasure (RA 10173 right to erasure / account closure).
 *
 * The person's identifying data is removed, but the anonymous facts other records depend on are kept so that
 * statistics and other people's records stay correct (e.g. "a resident of Barangay X was hired by Y on date Z"):
 *  - the users row stays as a tombstone (no e-mail, name, phone or password; status deactivated, deleted_at set);
 *  - the resident profile keeps only barangay and employment situation; names, birth date, sex, address, headline,
 *    salary expectation, skills, education, work history, certifications and recommendations are deleted;
 *  - open applications, enrollments and referrals are withdrawn / cancelled, and every free-text note written by or about
 *    the person in them is cleared; outcomes awaiting review are rejected;
 *  - every file the person uploaded is deleted from the database and from disk;
 *  - sessions, notifications, notification settings and barangay assignments are deleted;
 *  - open listings of a business / training provider the person owns are closed (the organisation record stays).
 * The audit trail keeps who did what and when (audit entries never contain personal data beyond the account id).
 */
const bcrypt = require('bcryptjs');
const { query, withTransaction } = require('../db/pool');
const { audit } = require('./audit.service');
const { removeStoredFiles } = require('./file.service');
const { handOverOnErasure } = require('./orgStaff.service');
const { notFound, forbidden, unprocessable, badRequest } = require('../utils/errors');

const SELF_ERASABLE = ['resident', 'employer', 'training_provider'];

async function activeAdminCount(client, exceptId) {
  const { rows } = await client.query(
    `SELECT count(*)::int n FROM users u JOIN roles r ON r.id = u.role_id
      WHERE r.code = 'super_admin' AND u.status = 'active' AND u.deleted_at IS NULL AND u.id <> $1`,
    [exceptId]
  );
  return rows[0].n;
}

async function eraseInTransaction(client, userId, { actorId, reason, self, req }) {
  const { rows } = await client.query(
    `SELECT u.id, r.code AS role FROM users u JOIN roles r ON r.id = u.role_id WHERE u.id = $1 AND u.deleted_at IS NULL FOR UPDATE OF u`,
    [userId]
  );
  const user = rows[0];
  if (!user) throw notFound('Account not found');
  if (user.role === 'super_admin' && (await activeAdminCount(client, userId)) === 0) {
    throw unprocessable('This is the only active administrator. Add another administrator first.');
  }

  // Files: rows now, bytes on disk after commit.
  const files = (await client.query('DELETE FROM files WHERE owner_user_id = $1 RETURNING stored_name', [userId])).rows;

  const counts = {};
  const isResident = (await client.query('SELECT 1 FROM resident_profiles WHERE user_id = $1', [userId])).rowCount > 0;
  if (isResident) {
    const history = async (type, table, from, to) => {
      const r = await client.query(
        `WITH changed AS (
           UPDATE ${table} t SET status = $3 FROM (SELECT id, status AS old FROM ${table} WHERE resident_id = $1 AND status = ANY($2::text[]) FOR UPDATE) o
            WHERE t.id = o.id RETURNING t.id, o.old)
         INSERT INTO application_status_history (application_type, application_id, from_status, to_status, changed_by, note)
         SELECT $4, id, old, $3, $5, 'Account erased' FROM changed`,
        [userId, from, to, type, actorId]
      );
      return r.rowCount;
    };
    counts.jobApplicationsWithdrawn = await history('job', 'job_applications', ['submitted', 'under_review', 'shortlisted', 'interview'], 'withdrawn');
    counts.enrollmentsWithdrawn = await history('training', 'training_enrollments', ['applied', 'under_review', 'waitlisted', 'accepted'], 'withdrawn');
    counts.enrollmentsDropped = await history('training', 'training_enrollments', ['enrolled'], 'dropped');
    counts.livelihoodWithdrawn = await history('livelihood', 'livelihood_applications',
      ['submitted', 'under_review', 'eligibility_assessment', 'referred'], 'withdrawn');
    await client.query('UPDATE job_applications SET cover_note = NULL WHERE resident_id = $1', [userId]);
    await client.query('UPDATE training_enrollments SET motivation = NULL WHERE resident_id = $1', [userId]);
    await client.query(`UPDATE livelihood_applications SET business_idea = NULL, assessment_notes = NULL, assistance_details = NULL
      WHERE resident_id = $1`, [userId]);
    counts.referralsCancelled = (await client.query(
      `UPDATE referrals SET status = 'cancelled', closed_at = now(), closed_by = $2
        WHERE resident_id = $1 AND status IN ('open', 'acknowledged', 'in_progress')`, [userId, actorId])).rowCount;
    await client.query(`UPDATE referrals SET reason = 'Removed (account erased)', slip_note = NULL, outcome_notes = NULL WHERE resident_id = $1`, [userId]);
    await client.query(`UPDATE employment_outcomes SET review_status = 'rejected', review_note = 'Account erased before review'
      WHERE resident_id = $1 AND review_status = 'pending'`, [userId]);
    await client.query(`UPDATE employment_outcomes SET notes = NULL WHERE resident_id = $1`, [userId]);
    for (const table of ['resident_skills', 'resident_preferred_categories', 'educational_background', 'work_experiences', 'certifications', 'recommendations']) {
      await client.query(`DELETE FROM ${table} WHERE resident_id = $1`, [userId]);
    }
    await client.query(
      `UPDATE resident_profiles SET first_name = 'Erased', middle_name = NULL, last_name = 'account', suffix = NULL, birth_date = NULL, sex = NULL,
              street_address = NULL, education_level_id = NULL, headline = NULL, expected_salary_min = NULL, preferred_employment_types = '{}',
              open_to_work = false, share_profile_with_employers = false
        WHERE user_id = $1`, [userId]);
  }

  // Organisations the person owns pass to their longest-serving staff member. Those left with nobody stop their open
  // listings (the organisation record itself is not personal data).
  const orphaned = await handOverOnErasure(client, userId);
  counts.vacanciesClosed = (await client.query(
    `UPDATE job_vacancies SET status = 'closed' WHERE status IN ('draft', 'pending_approval', 'approved') AND deleted_at IS NULL
        AND business_id = ANY($1::uuid[])`, [orphaned.business])).rowCount;
  counts.programmesClosed = (await client.query(
    `UPDATE training_programs SET status = 'closed' WHERE status IN ('draft', 'pending_approval', 'approved') AND deleted_at IS NULL
        AND provider_id = ANY($1::uuid[])`, [orphaned.training_provider])).rowCount;

  for (const table of ['auth_tokens', 'notifications', 'user_notification_settings', 'barangay_staff_assignments', 'employer_members', 'provider_members']) {
    await client.query(`DELETE FROM ${table} WHERE user_id = $1`, [userId]);
  }
  await client.query(
    `UPDATE users SET email = 'erased-' || id || '@erased.invalid', phone = NULL, display_name = 'Erased account',
            password_hash = '!erased', status = 'deactivated', email_verified_at = NULL, last_login_at = NULL,
            failed_login_count = 0, locked_until = NULL, deleted_at = now()
      WHERE id = $1`, [userId]);

  await audit({ actorId: self ? null : actorId, action: self ? 'user.erased_self' : 'user.erased', entityType: 'user', entityId: userId, req,
    details: { role: user.role, files_deleted: files.length, ...counts, ...(reason ? { reason } : {}) } }, client);
  return { role: user.role, files: files.map((f) => f.stored_name), counts };
}

/** Erasure requested by an administrator (users.manage). */
async function eraseByAdmin(actor, userId, reason, req) {
  if (actor.id === userId) throw forbidden('Use "Delete my account" on your own Account page instead.');
  const result = await withTransaction((client) => eraseInTransaction(client, userId, { actorId: actor.id, reason, self: false, req }));
  const filesNotRemoved = await removeStoredFiles(result.files);
  return { erased: true, filesDeleted: result.files.length - filesNotRemoved, filesNotRemoved, ...result.counts };
}

/** A resident / employer / training provider deletes their own account (password re-entered). */
async function eraseOwn(user, password, req) {
  if (!SELF_ERASABLE.includes(user.role)) {
    throw forbidden('Staff accounts are closed by the system administrator, so the record of official actions stays accountable.');
  }
  const { rows } = await query('SELECT password_hash FROM users WHERE id = $1', [user.id]);
  if (!rows[0] || !(await bcrypt.compare(password, rows[0].password_hash))) throw badRequest('Password is incorrect');
  const result = await withTransaction((client) => eraseInTransaction(client, user.id, { actorId: user.id, self: true, req }));
  const filesNotRemoved = await removeStoredFiles(result.files);
  return { erased: true, filesDeleted: result.files.length - filesNotRemoved };
}

module.exports = { eraseByAdmin, eraseOwn, activeAdminCount, SELF_ERASABLE };
