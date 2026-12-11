'use strict';
/**
 * Training enrollments: residents apply to public programmes; the provider moves them through the workflow.
 * Completing a programme records the taught skills on the resident's profile (source 'training_completed')
 * and an outcome row of type 'training_completed'.
 */
const { query, withTransaction } = require('../db/pool');
const { audit } = require('./audit.service');
const { notifyUsers } = require('./notification.service');
const { memberIds } = require('./orgStaff.service');
const { PUBLIC_VISIBLE, isProviderMemberOfProgram } = require('./trainingProgram.service');
const { linkOnApply, syncOnApplicationStatus } = require('./referralLink.service');
const { TRAINING_ENROLLMENT, canTransition } = require('../utils/workflows');
const { storeUpload, deleteFileRows, removeStoredFiles } = require('./file.service');
const { notFound, conflict, unprocessable } = require('../utils/errors');

const STATUS_LABELS = {
  applied: 'Applied', under_review: 'Under review', waitlisted: 'On the waiting list', accepted: 'Accepted', rejected: 'Not accepted',
  enrolled: 'Enrolled', completed: 'Completed', dropped: 'Dropped', withdrawn: 'Withdrawn',
};

// Place on the programme's waiting list (1 = next in line), for an enrollment aliased e; null when not waiting.
const WAITLIST_POSITION = `CASE WHEN e.status = 'waitlisted' THEN 1 + (
    SELECT count(*)::int FROM training_enrollments w
     WHERE w.program_id = e.program_id AND w.status = 'waitlisted' AND (w.waitlisted_at, w.id) < (e.waitlisted_at, e.id)) END`;

// Completion certificate uploaded by the provider (alias cf = files).
const CERTIFICATE_COLUMNS = 'cf.id AS certificate_file_id, cf.original_name AS certificate_name, cf.mime_type AS certificate_type, cf.created_at AS certificate_uploaded_at';

async function recordHistory(client, enrollmentId, from, to, userId, note) {
  await client.query(
    `INSERT INTO application_status_history (application_type, application_id, from_status, to_status, changed_by, note)
     VALUES ('training', $1, $2, $3, $4, $5)`,
    [enrollmentId, from, to, userId, note ?? null]
  );
}

async function history(enrollmentId) {
  const { rows } = await query(
    `SELECT from_status, to_status, note, changed_at FROM application_status_history
      WHERE application_type = 'training' AND application_id = $1 ORDER BY changed_at, id`,
    [enrollmentId]
  );
  return rows;
}

// ---------------------------------------------------------------- resident

async function apply(user, programId, { motivation }) {
  const enrollmentId = await withTransaction(async (client) => {
    const { rows } = await client.query(
      `SELECT tp.id, tp.title, tp.provider_id FROM training_programs tp JOIN training_providers pr ON pr.id = tp.provider_id
        WHERE tp.id = $1 AND ${PUBLIC_VISIBLE} FOR SHARE OF tp`,
      [programId]
    );
    const p = rows[0];
    if (!p) throw notFound('This training programme is no longer accepting applications');
    const existing = await client.query('SELECT 1 FROM training_enrollments WHERE program_id = $1 AND resident_id = $2', [programId, user.id]);
    if (existing.rowCount) throw conflict('You have already applied to this training programme');
    const { rows: created } = await client.query(
      'INSERT INTO training_enrollments (program_id, resident_id, motivation) VALUES ($1, $2, $3) RETURNING id',
      [programId, user.id, motivation ?? null]
    );
    const id = created[0].id;
    await recordHistory(client, id, null, 'applied', user.id, null);
    await linkOnApply(client, 'training', { residentId: user.id, targetId: programId, applicationId: id, title: p.title });
    await notifyUsers(await memberIds(client, 'training_provider', p.provider_id), {
      type: 'new_enrollment', title: 'New training applicant',
      body: `Someone applied for "${p.title}".`, link: `/app/programs/${programId}/enrollees`,
      data: { training_program_id: programId, enrollment_id: id },
    }, client);
    return id;
  });
  return getEnrollment(user, enrollmentId);
}

async function listMine(userId, { status, page, pageSize }) {
  const params = [userId];
  let filter = '';
  if (status) {
    params.push(status);
    filter = `AND e.status = $${params.length}`;
  }
  params.push(pageSize, (page - 1) * pageSize);
  const { rows } = await query(
    `SELECT count(*) OVER () AS total, e.id, e.status, e.applied_at, e.updated_at, e.completed_at,
            (e.certificate_file_id IS NOT NULL) AS has_certificate, ${WAITLIST_POSITION} AS waitlist_position,
            tp.id AS program_id, tp.title, tp.start_date, tp.end_date, tp.status AS program_status, pr.name AS provider_name
       FROM training_enrollments e
       JOIN training_programs tp ON tp.id = e.program_id
       JOIN training_providers pr ON pr.id = tp.provider_id
      WHERE e.resident_id = $1 ${filter}
      ORDER BY e.updated_at DESC
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  return { data: rows.map(({ total: _t, ...r }) => r), total: rows[0]?.total ?? 0, page, pageSize };
}

/** The applicant or the provider owner may view an enrollment. */
async function getEnrollment(user, enrollmentId) {
  const { rows } = await query(
    `SELECT e.id, e.status, e.motivation, e.applied_at, e.updated_at, e.completed_at, e.resident_id,
            ${WAITLIST_POSITION} AS waitlist_position,
            tp.id AS program_id, tp.title, tp.start_date, tp.end_date, tp.schedule_text, tp.delivery_mode,
            pr.name AS provider_name, pr.contact_email AS provider_contact_email, pr.contact_phone AS provider_contact_phone,
            ${CERTIFICATE_COLUMNS}
       FROM training_enrollments e JOIN training_programs tp ON tp.id = e.program_id JOIN training_providers pr ON pr.id = tp.provider_id
       LEFT JOIN files cf ON cf.id = e.certificate_file_id AND cf.deleted_at IS NULL
      WHERE e.id = $1`,
    [enrollmentId]
  );
  const e = rows[0];
  if (!e) throw notFound('Enrollment not found');
  const allowed = e.resident_id === user.id || (await isProviderMemberOfProgram(user.id, e.program_id));
  if (!allowed) throw notFound('Enrollment not found');
  return { ...e, history: await history(enrollmentId) };
}

async function withdraw(user, enrollmentId) {
  await withTransaction(async (client) => {
    const { rows } = await client.query(
      `SELECT e.status, tp.title, tp.provider_id, tp.id AS program_id FROM training_enrollments e
         JOIN training_programs tp ON tp.id = e.program_id JOIN training_providers pr ON pr.id = tp.provider_id
        WHERE e.id = $1 AND e.resident_id = $2 FOR UPDATE OF e`,
      [enrollmentId, user.id]
    );
    const e = rows[0];
    if (!e) throw notFound('Enrollment not found');
    if (!TRAINING_ENROLLMENT.withdrawableFrom.includes(e.status)) {
      throw unprocessable('This application can no longer be withdrawn. Please contact the training provider.');
    }
    await client.query(`UPDATE training_enrollments SET status = 'withdrawn', waitlisted_at = NULL WHERE id = $1`, [enrollmentId]);
    await recordHistory(client, enrollmentId, e.status, 'withdrawn', user.id, null);
    await syncOnApplicationStatus(client, 'training', { applicationId: enrollmentId, status: 'withdrawn', statusLabel: STATUS_LABELS.withdrawn, title: e.title });
    await notifyUsers(await memberIds(client, 'training_provider', e.provider_id), {
      type: 'enrollment_status', title: 'Training application withdrawn', body: `An applicant withdrew from "${e.title}".`,
      link: `/app/programs/${e.program_id}/enrollees`,
    }, client);
  });
  return getEnrollment(user, enrollmentId);
}

// ---------------------------------------------------------------- provider

/**
 * Enrollees of a programme. Residents are told when applying that the provider receives their name and contact
 * details; birth date, sex and street address are never shared.
 */
async function listForProgram(user, programId, { status, page, pageSize }) {
  if (!(await isProviderMemberOfProgram(user.id, programId))) throw notFound('Training programme not found');
  const params = [programId];
  let filter = '';
  if (status) {
    params.push(status);
    filter = `AND e.status = $${params.length}`;
  }
  params.push(pageSize, (page - 1) * pageSize);
  const { rows } = await query(
    `SELECT count(*) OVER () AS total, e.id, e.status, e.motivation, e.applied_at, e.updated_at, e.completed_at, (e.referral_id IS NOT NULL) AS referred,
            ${WAITLIST_POSITION} AS waitlist_position,
            rp.first_name, rp.last_name, br.name AS barangay_name, u.email, u.phone, el.name AS education_level_name,
            ${CERTIFICATE_COLUMNS}
       FROM training_enrollments e
       LEFT JOIN files cf ON cf.id = e.certificate_file_id AND cf.deleted_at IS NULL
       JOIN resident_profiles rp ON rp.user_id = e.resident_id
       JOIN users u ON u.id = e.resident_id
       LEFT JOIN barangays br ON br.id = rp.barangay_id
       LEFT JOIN education_levels el ON el.id = rp.education_level_id
      WHERE e.program_id = $1 ${filter}
      ORDER BY (e.status = 'applied') DESC, (e.status = 'waitlisted') DESC, e.waitlisted_at ASC NULLS LAST, e.applied_at ASC
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  const { rows: cap } = await query(
    `SELECT tp.slots, (SELECT count(*)::int FROM training_enrollments x WHERE x.program_id = tp.id AND x.status = ANY($2)) AS slots_taken,
            (SELECT count(*)::int FROM training_enrollments x WHERE x.program_id = tp.id AND x.status = 'waitlisted') AS waitlist_count
       FROM training_programs tp WHERE tp.id = $1`,
    [programId, TRAINING_ENROLLMENT.occupiesSlot]
  );
  return { data: rows.map(({ total: _t, ...r }) => r), total: rows[0]?.total ?? 0, page, pageSize, ...cap[0] };
}

async function changeStatus(user, enrollmentId, { status, note }, req) {
  await withTransaction(async (client) => {
    const { rows } = await client.query(
      `SELECT e.status, e.resident_id, e.program_id, tp.title, pr.id AS provider_id
         FROM training_enrollments e JOIN training_programs tp ON tp.id = e.program_id JOIN training_providers pr ON pr.id = tp.provider_id
        WHERE e.id = $1 FOR UPDATE OF e`,
      [enrollmentId]
    );
    const e = rows[0];
    if (!e || !(await isProviderMemberOfProgram(user.id, e.program_id, client))) throw notFound('Enrollment not found');
    if (!canTransition(TRAINING_ENROLLMENT.provider, e.status, status)) {
      throw unprocessable(`Cannot change an enrollment from "${STATUS_LABELS[e.status]}" to "${STATUS_LABELS[status]}"`);
    }
    if (status === 'accepted') {
      // Lock the programme row so concurrent acceptances cannot exceed the slots.
      const { rows: cap } = await client.query(
        `SELECT tp.slots, (SELECT count(*)::int FROM training_enrollments x WHERE x.program_id = tp.id AND x.status = ANY($2)) AS taken
           FROM training_programs tp WHERE tp.id = $1 FOR UPDATE OF tp`,
        [e.program_id, TRAINING_ENROLLMENT.occupiesSlot]
      );
      if (cap[0].taken >= cap[0].slots) throw conflict(`All ${cap[0].slots} slots are already filled`);
    }
    await client.query(
      `UPDATE training_enrollments SET status = $2::text,
              completed_at = CASE WHEN $2::text = 'completed' THEN (now() AT TIME ZONE 'Asia/Manila')::date ELSE completed_at END,
              waitlisted_at = CASE WHEN $2::text = 'waitlisted' THEN now() ELSE NULL END
        WHERE id = $1`,
      [enrollmentId, status]
    );
    await recordHistory(client, enrollmentId, e.status, status, user.id, note);
    await syncOnApplicationStatus(client, 'training', { applicationId: enrollmentId, status, statusLabel: STATUS_LABELS[status], title: e.title });

    let skillsAdded = 0;
    if (status === 'completed') {
      // Add taught skills the resident does not list yet, at beginner level; existing entries are left as they are.
      const { rowCount } = await client.query(
        `INSERT INTO resident_skills (resident_id, skill_id, proficiency, source)
         SELECT $1, ps.skill_id, 1, 'training_completed' FROM training_program_skills ps WHERE ps.program_id = $2
         ON CONFLICT (resident_id, skill_id) DO NOTHING`,
        [e.resident_id, e.program_id]
      );
      skillsAdded = rowCount;
      await client.query(
        `INSERT INTO employment_outcomes (resident_id, outcome_type, position_title, start_date, reported_by, notes, referral_id)
         VALUES ($1, 'training_completed', $2, (now() AT TIME ZONE 'Asia/Manila')::date, $3, $4,
                 (SELECT referral_id FROM training_enrollments WHERE id = $5))`,
        [e.resident_id, e.title.slice(0, 160), user.id, `Reported by the training provider (enrollment ${enrollmentId})`, enrollmentId]
      );
    }
    await audit({ actorId: user.id, action: 'enrollment.status_change', entityType: 'training_enrollment', entityId: enrollmentId, req,
      details: { from: e.status, to: status, ...(status === 'completed' ? { skills_added: skillsAdded } : {}) } }, client);
    let extra = status === 'completed' && skillsAdded
      ? ` ${skillsAdded} skill${skillsAdded === 1 ? '' : 's'} from this course ${skillsAdded === 1 ? 'was' : 'were'} added to your profile at beginner level. You can update the level.`
      : '';
    if (status === 'waitlisted') {
      const { rows: [w] } = await client.query(
        `SELECT count(*)::int AS n FROM training_enrollments WHERE program_id = $1 AND status = 'waitlisted'`, [e.program_id]);
      extra = ` All slots are taken for now. You are number ${w.n} on the waiting list; the provider will contact you if a slot opens.`;
    }
    // A slot opened: tell the provider's staff who is waiting, so they can offer it to the next person.
    if (status === 'dropped' && TRAINING_ENROLLMENT.occupiesSlot.includes(e.status)) {
      const { rows: waiting } = await client.query(
        `SELECT rp.first_name, rp.last_name, count(*) OVER ()::int AS n FROM training_enrollments w
           JOIN resident_profiles rp ON rp.user_id = w.resident_id
          WHERE w.program_id = $1 AND w.status = 'waitlisted' ORDER BY w.waitlisted_at, w.id LIMIT 1`, [e.program_id]);
      if (waiting[0]) {
        await notifyUsers(await memberIds(client, 'training_provider', e.provider_id), {
          type: 'training_waitlist', title: `A slot opened in "${e.title}"`,
          body: `${waiting[0].n} ${waiting[0].n === 1 ? 'person is' : 'people are'} on the waiting list. Next in line: ${waiting[0].first_name} ${waiting[0].last_name}.`,
          link: `/app/programs/${e.program_id}/enrollees`, data: { training_program_id: e.program_id },
        }, client);
      }
    }
    await notifyUsers([e.resident_id], {
      type: 'enrollment_status',
      title: `Training update: ${STATUS_LABELS[status]}`,
      body: `Your application for "${e.title}" is now: ${STATUS_LABELS[status]}.${note ? ` Note from the provider: ${note}` : ''}${extra}`,
      link: `/app/trainings/${enrollmentId}`,
      data: { enrollment_id: enrollmentId, status },
    }, client);
  });
  return getEnrollment(user, enrollmentId);
}

// ---------------------------------------------------------------- completion certificates

async function lockForCertificate(client, user, enrollmentId) {
  const { rows: [e] } = await client.query(
    `SELECT e.status, e.resident_id, e.program_id, e.certificate_file_id, tp.title
       FROM training_enrollments e JOIN training_programs tp ON tp.id = e.program_id
      WHERE e.id = $1 FOR UPDATE OF e`, [enrollmentId]);
  if (!e || !(await isProviderMemberOfProgram(user.id, e.program_id, client))) throw notFound('Enrollment not found');
  return e;
}

/**
 * The provider uploads (or replaces) the completion certificate of a completed enrollee. The file belongs to the
 * resident (it is their personal document, removed if they erase their account); the provider can still manage it.
 */
async function attachCertificate(user, enrollmentId, file, req) {
  const old = await withTransaction(async (client) => {
    const e = await lockForCertificate(client, user, enrollmentId);
    if (e.status !== 'completed') {
      throw conflict('Upload the certificate after marking the training as completed.');
    }
    const stored = await storeUpload(client, { file, ownerUserId: e.resident_id, purpose: 'certificate' });
    await client.query('UPDATE training_enrollments SET certificate_file_id = $2 WHERE id = $1', [enrollmentId, stored.id]);
    await notifyUsers([e.resident_id], {
      type: 'enrollment_certificate',
      title: e.certificate_file_id ? 'Training certificate updated' : 'Training certificate available',
      body: `Your certificate of completion for "${e.title}" is ready. Open the training to download it.`,
      link: `/app/trainings/${enrollmentId}`,
      data: { enrollment_id: enrollmentId },
    }, client);
    await audit({ actorId: user.id, action: 'enrollment.certificate_upload', entityType: 'training_enrollment', entityId: enrollmentId, req,
      details: { replaced: Boolean(e.certificate_file_id) } }, client);
    return deleteFileRows(client, [e.certificate_file_id]);
  });
  await removeStoredFiles(old);
  return getEnrollment(user, enrollmentId);
}

async function removeCertificate(user, enrollmentId, req) {
  const old = await withTransaction(async (client) => {
    const e = await lockForCertificate(client, user, enrollmentId);
    if (!e.certificate_file_id) throw notFound('No certificate is attached to this enrollment');
    await client.query('UPDATE training_enrollments SET certificate_file_id = NULL WHERE id = $1', [enrollmentId]);
    await audit({ actorId: user.id, action: 'enrollment.certificate_remove', entityType: 'training_enrollment', entityId: enrollmentId, req }, client);
    return deleteFileRows(client, [e.certificate_file_id]);
  });
  await removeStoredFiles(old);
  return getEnrollment(user, enrollmentId);
}

module.exports = {
  apply, listMine, getEnrollment, withdraw, listForProgram, changeStatus, attachCertificate, removeCertificate, STATUS_LABELS,
};
