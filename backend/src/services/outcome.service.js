'use strict';
/**
 * Employment and livelihood outcomes. Rows come from: employers marking an applicant hired, training providers marking a
 * course completed, PESO recording livelihood assistance, residents reporting their own outcome, and PESO recording one
 * directly. PESO (outcomes.manage) confirms or rejects reported outcomes; only confirmed outcomes should be counted in
 * official figures. Outcomes recorded by PESO itself are confirmed at once.
 */
const { query, withTransaction } = require('../db/pool');
const { audit } = require('./audit.service');
const { notifyUsers, notifyPermissionHolders } = require('./notification.service');
const { REFERRAL } = require('../utils/workflows');
const { notFound, unprocessable } = require('../utils/errors');

const TYPE_LABELS = {
  hired: 'Hired', self_employed: 'Self-employed', livelihood_started: 'Livelihood started', training_completed: 'Training completed', other: 'Other',
};

const COLUMNS = `eo.id, eo.outcome_type, eo.review_status, eo.position_title, eo.start_date, eo.notes, eo.review_note,
  eo.created_at, eo.confirmed_at, eo.job_application_id, eo.referral_id,
  COALESCE(b.trade_name, b.name, eo.employer_name) AS employer,
  rep.display_name AS reported_by_name, repr.code AS reported_by_role, (eo.reported_by = eo.resident_id) AS self_reported,
  ref.reference_no AS referral_reference`;
const FROM = `
  FROM employment_outcomes eo
  LEFT JOIN businesses b ON b.id = eo.business_id
  JOIN users rep ON rep.id = eo.reported_by
  JOIN roles repr ON repr.id = rep.role_id
  LEFT JOIN referrals ref ON ref.id = eo.referral_id`;

// ---------------------------------------------------------------- resident

async function listMine(userId) {
  const { rows } = await query(`SELECT ${COLUMNS} ${FROM} WHERE eo.resident_id = $1 ORDER BY eo.created_at DESC`, [userId]);
  return { data: rows };
}

async function reportOwn(user, { outcomeType, positionTitle, employerName, startDate, notes }, req) {
  const id = await withTransaction(async (client) => {
    const { rows } = await client.query(
      `INSERT INTO employment_outcomes (resident_id, outcome_type, position_title, employer_name, start_date, notes, reported_by)
       VALUES ($1, $2, $3, $4, $5, $6, $1) RETURNING id`,
      [user.id, outcomeType, positionTitle ?? null, employerName ?? null, startDate ?? null, notes ?? null]
    );
    await audit({ actorId: user.id, action: 'outcome.self_report', entityType: 'employment_outcome', entityId: rows[0].id, req,
      details: { outcome_type: outcomeType } }, client);
    await notifyPermissionHolders('outcomes.manage', {
      type: 'outcome_reported', title: 'Outcome reported by a resident',
      body: `A resident reported: ${TYPE_LABELS[outcomeType]}. Please review it.`, link: '/app/outcomes?status=pending',
      data: { outcome_id: rows[0].id },
    }, client);
    return rows[0].id;
  });
  const { rows } = await query(`SELECT ${COLUMNS} ${FROM} WHERE eo.id = $1`, [id]);
  return rows[0];
}

// ---------------------------------------------------------------- PESO

async function listForStaff({ reviewStatus, outcomeType, barangayId, q, page, pageSize }) {
  const where = [];
  const params = [];
  const add = (sql, value) => {
    params.push(value);
    where.push(sql.replace('?', `$${params.length}`));
  };
  if (outcomeType) add('eo.outcome_type = ?', outcomeType);
  if (barangayId) add('rp.barangay_id = ?', barangayId);
  if (q) add(`(rp.first_name || ' ' || rp.last_name) ILIKE ?`, `%${q.replace(/[%_\\]/g, '\\$&')}%`);
  const base = where.length ? where.join(' AND ') : 'true';
  const FROM_RES = `${FROM} JOIN resident_profiles rp ON rp.user_id = eo.resident_id LEFT JOIN barangays br ON br.id = rp.barangay_id`;
  const { rows: countRows } = await query(`SELECT eo.review_status, count(*)::int AS n ${FROM_RES} WHERE ${base} GROUP BY eo.review_status`, params);
  const listParams = [...params];
  let statusFilter = '';
  if (reviewStatus) {
    listParams.push(reviewStatus);
    statusFilter = `AND eo.review_status = $${listParams.length}`;
  }
  listParams.push(pageSize, (page - 1) * pageSize);
  const { rows } = await query(
    `SELECT count(*) OVER () AS total, ${COLUMNS}, eo.resident_id, rp.first_name, rp.last_name, br.name AS barangay_name
       ${FROM_RES}
      WHERE ${base} ${statusFilter}
      ORDER BY (eo.review_status = 'pending') DESC, eo.created_at DESC
      LIMIT $${listParams.length - 1} OFFSET $${listParams.length}`,
    listParams
  );
  return {
    data: rows.map(({ total: _t, ...r }) => r), total: rows[0]?.total ?? 0, page, pageSize,
    counts: Object.fromEntries(countRows.map((c) => [c.review_status, c.n])),
  };
}

/** PESO records an outcome it has checked itself (e.g. reported at the office); confirmed at once. Can close a referral. */
async function record(user, { residentId, outcomeType, positionTitle, employerName, startDate, notes, referralId }, req) {
  const id = await withTransaction(async (client) => {
    const { rows: res } = await client.query(
      'SELECT 1 FROM resident_profiles rp JOIN users u ON u.id = rp.user_id WHERE rp.user_id = $1 AND u.deleted_at IS NULL',
      [residentId]
    );
    if (!res[0]) throw notFound('Resident not found');
    if (referralId) {
      const { rows: ref } = await client.query('SELECT status FROM referrals WHERE id = $1 AND resident_id = $2 FOR UPDATE', [referralId, residentId]);
      if (!ref[0]) throw unprocessable('That referral does not belong to this resident');
      if (REFERRAL.active.includes(ref[0].status)) {
        await client.query(
          `UPDATE referrals SET status = 'closed_success', closed_at = now(), closed_by = $2,
                  outcome_notes = COALESCE(outcome_notes, $3) WHERE id = $1`,
          [referralId, user.id, `Outcome recorded by PESO: ${TYPE_LABELS[outcomeType]}${positionTitle ? ` — ${positionTitle}` : ''}.`]
        );
      }
    }
    const { rows } = await client.query(
      `INSERT INTO employment_outcomes (resident_id, outcome_type, position_title, employer_name, start_date, notes, reported_by,
                                        referral_id, review_status, confirmed_by, confirmed_at)
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, 'confirmed', $7, now()) RETURNING id`,
      [residentId, outcomeType, positionTitle ?? null, employerName ?? null, startDate ?? null, notes ?? null, user.id, referralId ?? null]
    );
    await audit({ actorId: user.id, action: 'outcome.record', entityType: 'employment_outcome', entityId: rows[0].id, req,
      details: { outcome_type: outcomeType, resident_id: residentId, referral_id: referralId ?? null } }, client);
    return rows[0].id;
  });
  const { rows } = await query(`SELECT ${COLUMNS} ${FROM} WHERE eo.id = $1`, [id]);
  return rows[0];
}

async function review(user, id, { decision, note }, req) {
  await withTransaction(async (client) => {
    const { rows } = await client.query(
      'SELECT review_status, resident_id, reported_by, outcome_type FROM employment_outcomes WHERE id = $1 FOR UPDATE',
      [id]
    );
    const o = rows[0];
    if (!o) throw notFound('Outcome not found');
    if (o.review_status !== 'pending') throw unprocessable('This outcome was already reviewed');
    await client.query(
      `UPDATE employment_outcomes SET review_status = $2, review_note = $3, confirmed_by = $4, confirmed_at = now() WHERE id = $1`,
      [id, decision, note ?? null, user.id]
    );
    await audit({ actorId: user.id, action: 'outcome.review', entityType: 'employment_outcome', entityId: id, req,
      details: { decision } }, client);
    if (o.reported_by === o.resident_id) {
      await notifyUsers([o.resident_id], {
        type: 'outcome_review',
        title: decision === 'confirmed' ? 'Your reported outcome was confirmed' : 'Your reported outcome was not confirmed',
        body: `PESO reviewed your report (${TYPE_LABELS[o.outcome_type]}).${note ? ` Note: ${note}` : ''}`,
        link: '/app/my-referrals?tab=outcomes', data: { outcome_id: id, decision },
      }, client);
    }
  });
  const { rows } = await query(`SELECT ${COLUMNS} ${FROM} WHERE eo.id = $1`, [id]);
  return rows[0];
}

module.exports = { listMine, reportOwn, listForStaff, record, review, TYPE_LABELS };
