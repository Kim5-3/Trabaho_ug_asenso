'use strict';
/**
 * Livelihood applications: residents apply to published programmes; PESO livelihood officers assess them, refer them to the
 * provider agency if needed, record the decision and the assistance given. Receiving assistance is recorded as a
 * 'livelihood_started' outcome. Officers' assessment notes are never shown to the resident.
 */
const { query, withTransaction } = require('../db/pool');
const { audit } = require('./audit.service');
const { notifyUsers, notifyPermissionHolders } = require('./notification.service');
const { PUBLIC_VISIBLE } = require('./livelihood.service');
const { linkOnApply, syncOnApplicationStatus } = require('./referralLink.service');
const { LIVELIHOOD_APPLICATION, canTransition } = require('../utils/workflows');
const { storeUpload, deleteFileRows, removeStoredFiles } = require('./file.service');
const { notFound, conflict, unprocessable } = require('../utils/errors');

const STATUS_LABELS = {
  submitted: 'Submitted', under_review: 'Under review', eligibility_assessment: 'Eligibility assessment',
  referred: 'Referred to the provider', approved: 'Approved', rejected: 'Not approved',
  assistance_received: 'Assistance received', completed: 'Completed', withdrawn: 'Withdrawn',
};

async function recordHistory(client, id, from, to, userId, note) {
  await client.query(
    `INSERT INTO application_status_history (application_type, application_id, from_status, to_status, changed_by, note)
     VALUES ('livelihood', $1, $2, $3, $4, $5)`,
    [id, from, to, userId, note ?? null]
  );
}

async function history(id) {
  const { rows } = await query(
    `SELECT from_status, to_status, note, changed_at FROM application_status_history
      WHERE application_type = 'livelihood' AND application_id = $1 ORDER BY changed_at, id`,
    [id]
  );
  return rows;
}

// ---------------------------------------------------------------- resident

/**
 * Creates an application for `residentId`. `actorId` is the resident, or the staff member applying for a staff-managed
 * resident (`assisted`), who is then recorded in the history and named in the officers' notification.
 */
async function createApplication(client, { residentId, actorId, programId, businessIdea, assisted }) {
  const { rows } = await client.query(
    `SELECT lp.id, lp.title FROM livelihood_programs lp JOIN livelihood_providers pv ON pv.id = lp.provider_id
      WHERE lp.id = $1 AND ${PUBLIC_VISIBLE} FOR SHARE OF lp`,
    [programId]
  );
  const p = rows[0];
  if (!p) throw notFound('This livelihood programme is no longer accepting applications');
  const dup = await client.query('SELECT 1 FROM livelihood_applications WHERE program_id = $1 AND resident_id = $2', [programId, residentId]);
  if (dup.rowCount) throw conflict(assisted ? 'This resident has already applied to this programme' : 'You have already applied to this programme');
  const { rows: created } = await client.query(
    'INSERT INTO livelihood_applications (program_id, resident_id, business_idea) VALUES ($1, $2, $3) RETURNING id',
    [programId, residentId, businessIdea ?? null]
  );
  await recordHistory(client, created[0].id, null, 'submitted', actorId, assisted ? 'Submitted by staff for the resident' : null);
  await linkOnApply(client, 'livelihood', { residentId, targetId: programId, applicationId: created[0].id, title: p.title });
  await notifyPermissionHolders('livelihood.manage', {
    type: 'new_livelihood_application', title: 'New livelihood application',
    body: assisted ? `Staff applied for "${p.title}" on behalf of a resident without online access.` : `A resident applied for "${p.title}".`,
    link: `/app/livelihood/programs/${programId}/applications`,
    data: { livelihood_program_id: programId, application_id: created[0].id },
  }, client);
  return created[0].id;
}

async function apply(user, programId, { businessIdea }) {
  const id = await withTransaction((client) => createApplication(client, { residentId: user.id, actorId: user.id, programId, businessIdea }));
  return getApplication(user, id);
}

async function listMine(userId, { status, page, pageSize }) {
  const params = [userId];
  let filter = '';
  if (status) {
    params.push(status);
    filter = `AND a.status = $${params.length}`;
  }
  params.push(pageSize, (page - 1) * pageSize);
  const { rows } = await query(
    `SELECT count(*) OVER () AS total, a.id, a.status, a.submitted_at, a.updated_at,
            lp.id AS program_id, lp.title, lp.assistance_type, pv.name AS provider_name
       FROM livelihood_applications a
       JOIN livelihood_programs lp ON lp.id = a.program_id
       JOIN livelihood_providers pv ON pv.id = lp.provider_id
      WHERE a.resident_id = $1 ${filter}
      ORDER BY a.updated_at DESC
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  return { data: rows.map(({ total: _t, ...r }) => r), total: rows[0]?.total ?? 0, page, pageSize };
}

/** The application with documents and history; assessment notes only when `officer`. Null if missing. */
async function loadApplication(id, { officer }) {
  const { rows } = await query(
    `SELECT a.id, a.status, a.business_idea, a.assessment_notes, a.decided_by_provider, a.assistance_details,
            a.submitted_at, a.updated_at, a.resident_id,
            lp.id AS program_id, lp.title, lp.assistance_type, lp.required_documents,
            pv.name AS provider_name, pv.contact_email AS provider_contact_email, pv.contact_phone AS provider_contact_phone
       FROM livelihood_applications a
       JOIN livelihood_programs lp ON lp.id = a.program_id
       JOIN livelihood_providers pv ON pv.id = lp.provider_id
      WHERE a.id = $1`,
    [id]
  );
  const a = rows[0];
  if (!a) return null;
  const { assessment_notes: notes, ...rest } = a;
  return { ...rest, ...(officer ? { assessment_notes: notes } : {}), documents: await documents(id), history: await history(id) };
}

/** The applicant or a livelihood officer. Assessment notes are included for officers only. */
async function getApplication(user, id) {
  const officer = user.permissions.has('livelihood.manage');
  const a = await loadApplication(id, { officer });
  if (!a || !(officer || a.resident_id === user.id)) throw notFound('Application not found');
  return a;
}

/** Withdraws the application of `residentId`; `actorId` is the resident or the staff member acting for them. */
async function withdrawFor(residentId, actorId, id, note = null) {
  await withTransaction(async (client) => {
    const { rows } = await client.query(
      `SELECT a.status, lp.title FROM livelihood_applications a JOIN livelihood_programs lp ON lp.id = a.program_id
        WHERE a.id = $1 AND a.resident_id = $2 FOR UPDATE OF a`,
      [id, residentId]
    );
    if (!rows[0]) throw notFound('Application not found');
    if (!LIVELIHOOD_APPLICATION.withdrawableFrom.includes(rows[0].status)) {
      throw unprocessable('This application can no longer be withdrawn. Please contact the PESO office.');
    }
    await client.query(`UPDATE livelihood_applications SET status = 'withdrawn' WHERE id = $1`, [id]);
    await recordHistory(client, id, rows[0].status, 'withdrawn', actorId, note);
    await syncOnApplicationStatus(client, 'livelihood', { applicationId: id, status: 'withdrawn', statusLabel: STATUS_LABELS.withdrawn, title: rows[0].title });
  });
}

async function withdraw(user, id) {
  await withdrawFor(user.id, user.id, id);
  return getApplication(user, id);
}

// ---------------------------------------------------------------- officers

/**
 * Applicants of a programme with what officers need to assess them. Birth date, sex and street address are not
 * included; officers who need more open the resident record (separately permissioned and audited).
 */
async function listForProgram(programId, { status, page, pageSize }) {
  const { rows: p } = await query(
    `SELECT lp.slots, (SELECT count(*)::int FROM livelihood_applications x WHERE x.program_id = lp.id AND x.status = ANY($2)) AS slots_taken
       FROM livelihood_programs lp WHERE lp.id = $1 AND lp.deleted_at IS NULL`,
    [programId, LIVELIHOOD_APPLICATION.occupiesSlot]
  );
  if (!p[0]) throw notFound('Livelihood programme not found');
  const params = [programId];
  let filter = '';
  if (status) {
    params.push(status);
    filter = `AND a.status = $${params.length}`;
  }
  params.push(pageSize, (page - 1) * pageSize);
  const { rows } = await query(
    `SELECT count(*) OVER () AS total, a.id, a.status, a.business_idea, a.assessment_notes, a.assistance_details, (a.referral_id IS NOT NULL) AS referred,
            a.submitted_at, a.updated_at, a.resident_id,
            (SELECT count(*)::int FROM livelihood_application_documents d WHERE d.application_id = a.id) AS document_count,
            rp.first_name, rp.last_name, rp.employment_status, br.name AS barangay_name,
            CASE WHEN u.email LIKE '%.invalid' THEN NULL ELSE u.email END AS email, u.phone, (u.password_hash = '!assisted') AS staff_managed
       FROM livelihood_applications a
       JOIN resident_profiles rp ON rp.user_id = a.resident_id
       JOIN users u ON u.id = a.resident_id
       LEFT JOIN barangays br ON br.id = rp.barangay_id
      WHERE a.program_id = $1 ${filter}
      ORDER BY (a.status = 'submitted') DESC, a.submitted_at ASC
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  return { data: rows.map(({ total: _t, ...r }) => r), total: rows[0]?.total ?? 0, page, pageSize, ...p[0] };
}

async function changeStatus(user, id, { status, note, assessmentNotes, assistanceDetails }, req) {
  await withTransaction(async (client) => {
    const { rows } = await client.query(
      `SELECT a.status, a.resident_id, a.program_id, lp.title, lp.provider_id
         FROM livelihood_applications a JOIN livelihood_programs lp ON lp.id = a.program_id
        WHERE a.id = $1 FOR UPDATE OF a`,
      [id]
    );
    const a = rows[0];
    if (!a) throw notFound('Application not found');
    if (!canTransition(LIVELIHOOD_APPLICATION.officer, a.status, status)) {
      throw unprocessable(`Cannot change an application from "${STATUS_LABELS[a.status]}" to "${STATUS_LABELS[status]}"`);
    }
    if (status === 'approved') {
      const { rows: cap } = await client.query(
        `SELECT lp.slots, (SELECT count(*)::int FROM livelihood_applications x WHERE x.program_id = lp.id AND x.status = ANY($2)) AS taken
           FROM livelihood_programs lp WHERE lp.id = $1 FOR UPDATE OF lp`,
        [a.program_id, LIVELIHOOD_APPLICATION.occupiesSlot]
      );
      if (cap[0].slots != null && cap[0].taken >= cap[0].slots) throw conflict(`All ${cap[0].slots} slots are already filled`);
    }
    await client.query(
      `UPDATE livelihood_applications SET status = $2::text,
              assessment_notes = COALESCE($3, assessment_notes),
              assistance_details = COALESCE($4, assistance_details),
              decided_by_provider = CASE WHEN $5::text = 'referred' AND $2::text IN ('approved', 'rejected') THEN true ELSE decided_by_provider END
        WHERE id = $1`,
      [id, status, assessmentNotes ?? null, assistanceDetails ?? null, a.status]
    );
    await recordHistory(client, id, a.status, status, user.id, note);
    await syncOnApplicationStatus(client, 'livelihood', { applicationId: id, status, statusLabel: STATUS_LABELS[status], title: a.title });
    if (status === 'assistance_received') {
      await client.query(
        // Recorded by PESO itself, so it is confirmed at once.
        `INSERT INTO employment_outcomes (resident_id, outcome_type, position_title, start_date, reported_by, notes, referral_id,
                                          review_status, confirmed_by, confirmed_at)
         VALUES ($1, 'livelihood_started', $2, (now() AT TIME ZONE 'Asia/Manila')::date, $3, $4,
                 (SELECT referral_id FROM livelihood_applications WHERE id = $5), 'confirmed', $3, now())`,
        [a.resident_id, a.title.slice(0, 160), user.id, `Livelihood assistance recorded by PESO (application ${id})`, id]
      );
    }
    await audit({ actorId: user.id, action: 'livelihood_application.status_change', entityType: 'livelihood_application', entityId: id, req,
      details: { from: a.status, to: status } }, client);
    await notifyUsers([a.resident_id], {
      type: 'livelihood_status',
      title: `Livelihood application: ${STATUS_LABELS[status]}`,
      body: `Your application for "${a.title}" is now: ${STATUS_LABELS[status]}.${note ? ` Message from PESO: ${note}` : ''}`,
      link: `/app/livelihood/applications/${id}`,
      data: { application_id: id, status },
    }, client);
  });
  return getApplication(user, id);
}

// ---------------------------------------------------------------- documents (requirements)

/** Residents can add or remove documents while the application is still being considered (incl. at the provider). */
const DOCUMENTS_EDITABLE = ['submitted', 'under_review', 'eligibility_assessment', 'referred'];
const MAX_DOCUMENTS = 10;

async function documents(applicationId) {
  const { rows } = await query(
    `SELECT d.id, d.document_label, d.created_at, f.id AS file_id, f.original_name, f.mime_type, f.size_bytes
       FROM livelihood_application_documents d JOIN files f ON f.id = d.file_id AND f.deleted_at IS NULL
      WHERE d.application_id = $1 ORDER BY d.created_at`,
    [applicationId]
  );
  return rows;
}

async function lockEditable(client, residentId, id) {
  const { rows: [a] } = await client.query(
    'SELECT id, status FROM livelihood_applications WHERE id = $1 AND resident_id = $2 FOR UPDATE', [id, residentId]);
  if (!a) throw notFound('Application not found');
  if (!DOCUMENTS_EDITABLE.includes(a.status)) {
    throw conflict(`Documents can no longer be changed: the application is ${STATUS_LABELS[a.status].toLowerCase()}.`);
  }
  return a;
}

/**
 * Adds a document to an application of `residentId`. The file always belongs to the resident (so account erasure
 * removes it), also when a staff member (`actor`) uploads it for a staff-managed resident.
 */
async function addDocumentFor(residentId, actor, id, { label, file }, req) {
  await withTransaction(async (client) => {
    await lockEditable(client, residentId, id);
    const { rows: [{ n }] } = await client.query(
      'SELECT count(*)::int AS n FROM livelihood_application_documents WHERE application_id = $1', [id]);
    if (n >= MAX_DOCUMENTS) throw unprocessable(`You can attach up to ${MAX_DOCUMENTS} documents. Remove one first.`);
    const stored = await storeUpload(client, { file, ownerUserId: residentId, purpose: 'requirement' });
    await client.query(
      'INSERT INTO livelihood_application_documents (application_id, file_id, document_label) VALUES ($1, $2, $3)',
      [id, stored.id, label]);
    await audit({ actorId: actor.id, action: 'livelihood.document_add', entityType: 'livelihood_application', entityId: id, req,
      details: { label, ...(actor.id !== residentId ? { for_resident: residentId } : {}) } }, client);
  });
}

async function removeDocumentFor(residentId, actor, id, docId, req) {
  const removed = await withTransaction(async (client) => {
    await lockEditable(client, residentId, id);
    const { rows: [d] } = await client.query(
      'DELETE FROM livelihood_application_documents WHERE id = $1 AND application_id = $2 RETURNING file_id, document_label',
      [docId, id]);
    if (!d) throw notFound('Document not found');
    await audit({ actorId: actor.id, action: 'livelihood.document_remove', entityType: 'livelihood_application', entityId: id, req,
      details: { label: d.document_label, ...(actor.id !== residentId ? { for_resident: residentId } : {}) } }, client);
    return deleteFileRows(client, [d.file_id]);
  });
  await removeStoredFiles(removed);
}

async function addDocument(user, id, data, req) {
  await addDocumentFor(user.id, user, id, data, req);
  return getApplication(user, id);
}

async function removeDocument(user, id, docId, req) {
  await removeDocumentFor(user.id, user, id, docId, req);
  return getApplication(user, id);
}

module.exports = {
  apply, listMine, getApplication, withdraw, listForProgram, changeStatus, addDocument, removeDocument, STATUS_LABELS,
  createApplication, loadApplication, withdrawFor, addDocumentFor, removeDocumentFor,
  DOCUMENTS_EDITABLE, MAX_DOCUMENTS,
};
