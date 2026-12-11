'use strict';
/**
 * Links residents' applications to the referral that led to them, and closes the referral when the application ends.
 * Used inside the application / enrollment / livelihood transactions; has no dependencies on those services.
 */
const { notifyUsers } = require('./notification.service');
const { REFERRAL } = require('../utils/workflows');

const KINDS = {
  job: { column: 'vacancy_id', table: 'job_applications' },
  training: { column: 'training_program_id', table: 'training_enrollments' },
  livelihood: { column: 'livelihood_program_id', table: 'livelihood_applications' },
};

/** When a resident applies to something they were referred to: link the application and mark the referral in progress. */
async function linkOnApply(client, kind, { residentId, targetId, applicationId, title }) {
  const k = KINDS[kind];
  const { rows } = await client.query(
    `UPDATE referrals SET status = 'in_progress'
      WHERE resident_id = $1 AND ${k.column} = $2 AND status = ANY($3)
      RETURNING id, referred_by, reference_no`,
    [residentId, targetId, REFERRAL.active]
  );
  const r = rows[0];
  if (!r) return null;
  await client.query(`UPDATE ${k.table} SET referral_id = $2 WHERE id = $1`, [applicationId, r.id]);
  await notifyUsers([r.referred_by], {
    type: 'referral_update', title: 'Referred resident applied',
    body: `The resident you referred (slip ${r.reference_no}) has applied for "${title}".`,
    link: `/app/referrals/${r.id}`, data: { referral_id: r.id },
  }, client);
  return r.id;
}

/** After an application status change: close a linked, still-active referral if the new status ends it. */
async function syncOnApplicationStatus(client, kind, { applicationId, status, statusLabel, title }) {
  const to = REFERRAL.closesOn[kind][status];
  if (!to) return;
  const k = KINDS[kind];
  const { rows } = await client.query(
    `UPDATE referrals r SET status = $2, closed_at = now(),
            outcome_notes = COALESCE(r.outcome_notes, $4)
       FROM ${k.table} a
      WHERE a.id = $1 AND r.id = a.referral_id AND r.status = ANY($3)
      RETURNING r.id, r.referred_by, r.reference_no`,
    [applicationId, to, REFERRAL.active, `Closed automatically: the application was marked "${statusLabel}".`]
  );
  const r = rows[0];
  if (!r) return;
  await notifyUsers([r.referred_by], {
    type: 'referral_update', title: to === 'closed_success' ? 'Referral successful' : 'Referral closed',
    body: `Referral ${r.reference_no} for "${title}" was closed: the application was marked "${statusLabel}".`,
    link: `/app/referrals/${r.id}`, data: { referral_id: r.id, status: to },
  }, client);
}

module.exports = { linkOnApply, syncOnApplicationStatus };
