'use strict';
/**
 * Referrals: PESO or barangay staff refer a resident to a job, training, livelihood programme or service office and give a
 * slip with a reference code. When the resident applies to that opportunity the application is linked and the referral is
 * tracked until the application ends (see referralLink.service). Staff close other referrals by hand with a result note.
 *
 * Access: the resident (own); PESO with referrals.manage (all); the referring staff member; barangay staff for residents of
 * their assigned barangays. The public slip check reveals only the opportunity, the dates, the status and initials.
 */
const crypto = require('node:crypto');
const { query, withTransaction } = require('../db/pool');
const { audit } = require('./audit.service');
const { notifyUsers } = require('./notification.service');
const { staffBarangayScope } = require('./resident.service');
const { REFERRAL, canTransition } = require('../utils/workflows');
const { notFound, conflict, unprocessable } = require('../utils/errors');

const STATUS_LABELS = {
  open: 'Open', acknowledged: 'Acknowledged by the resident', in_progress: 'In progress (applied)',
  closed_success: 'Closed — successful', closed_unsuccessful: 'Closed — not successful', cancelled: 'Cancelled',
};
const TYPE_LABELS = { job: 'Job vacancy', training: 'Training programme', livelihood: 'Livelihood programme', service: 'Service office' };

// No 0/O/1/I to avoid misreading a printed slip.
const ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
function newReference() {
  const bytes = crypto.randomBytes(10);
  return Array.from(bytes, (b) => ALPHABET[b % ALPHABET.length]).join('');
}

const FROM = `
  FROM referrals r
  JOIN resident_profiles rp ON rp.user_id = r.resident_id
  JOIN users ru ON ru.id = r.resident_id
  LEFT JOIN barangays br ON br.id = rp.barangay_id
  JOIN users rb ON rb.id = r.referred_by
  JOIN roles rbr ON rbr.id = rb.role_id
  LEFT JOIN job_vacancies v ON v.id = r.vacancy_id
  LEFT JOIN businesses b ON b.id = v.business_id
  LEFT JOIN training_programs tp ON tp.id = r.training_program_id
  LEFT JOIN training_providers pr ON pr.id = tp.provider_id
  LEFT JOIN livelihood_programs lp ON lp.id = r.livelihood_program_id
  LEFT JOIN livelihood_providers pv ON pv.id = lp.provider_id
  LEFT JOIN service_locations sl ON sl.id = r.service_location_id
  LEFT JOIN job_applications ja ON ja.referral_id = r.id
  LEFT JOIN training_enrollments te ON te.referral_id = r.id
  LEFT JOIN livelihood_applications la ON la.referral_id = r.id`;

const SUMMARY = `r.id, r.reference_no, r.referral_type, r.status, r.created_at, r.updated_at, r.closed_at,
  r.vacancy_id, r.training_program_id, r.livelihood_program_id, r.service_location_id,
  COALESCE(v.title, tp.title, lp.title, sl.name) AS target_title,
  COALESCE(b.trade_name, b.name, pr.name, pv.name) AS target_org,
  COALESCE(ja.status, te.status, la.status) AS application_status,
  COALESCE(ja.id, te.id, la.id) AS application_id`;

const DETAIL = `${SUMMARY}, r.reason, r.slip_note, r.outcome_notes, r.acknowledged_at, r.resident_id, r.referred_by,
  rb.display_name AS referred_by_name, rbr.code AS referred_by_role,
  rp.first_name, rp.middle_name, rp.last_name, rp.suffix, rp.barangay_id, br.name AS barangay_name,
  COALESCE(v.address, b.address, tp.address, pr.address, pv.address, sl.address) AS target_address,
  sl.office_hours, sl.contact_info AS office_contact,
  COALESCE(v.application_deadline, tp.application_deadline, lp.application_deadline) AS target_deadline`;

async function load(id, runner = { query }) {
  const { rows } = await runner.query(`SELECT ${DETAIL} ${FROM} WHERE r.id = $1`, [id]);
  return rows[0] || null;
}

/** Staff may see a referral if they manage all referrals, made it, or the resident lives in one of their barangays. */
async function canStaffSee(user, r) {
  if (user.permissions.has('referrals.manage') || r.referred_by === user.id) return true;
  if (!user.permissions.has('referrals.create')) return false;
  const scope = await staffBarangayScope(user);
  return scope === null || scope.includes(r.barangay_id);
}

const fullName = (r) => [r.first_name, r.middle_name, r.last_name, r.suffix].filter(Boolean).join(' ');

// ---------------------------------------------------------------- staff

/** Checks that the opportunity is open to applicants (or the office is active) and returns its title. */
async function loadTarget(client, type, targetId) {
  const sql = {
    job: `SELECT v.title FROM job_vacancies v JOIN businesses b ON b.id = v.business_id WHERE v.id = $1 AND ${require('./vacancy.service').PUBLIC_VISIBLE}`,
    training: `SELECT tp.title FROM training_programs tp JOIN training_providers pr ON pr.id = tp.provider_id
                WHERE tp.id = $1 AND ${require('./trainingProgram.service').PUBLIC_VISIBLE}`,
    livelihood: `SELECT lp.title FROM livelihood_programs lp JOIN livelihood_providers pv ON pv.id = lp.provider_id
                  WHERE lp.id = $1 AND ${require('./livelihood.service').PUBLIC_VISIBLE}`,
    service: 'SELECT name AS title FROM service_locations WHERE id = $1 AND is_active',
  }[type];
  const { rows } = await client.query(sql, [targetId]);
  if (!rows[0]) {
    throw unprocessable(type === 'service' ? 'That office is not active' : 'That opportunity is not open for applications');
  }
  return rows[0].title;
}

const APPLIED_SQL = {
  job: 'SELECT 1 FROM job_applications WHERE resident_id = $1 AND vacancy_id = $2',
  training: 'SELECT 1 FROM training_enrollments WHERE resident_id = $1 AND program_id = $2',
  livelihood: 'SELECT 1 FROM livelihood_applications WHERE resident_id = $1 AND program_id = $2',
};
const TARGET_COLUMN = { job: 'vacancy_id', training: 'training_program_id', livelihood: 'livelihood_program_id', service: 'service_location_id' };

async function createReferral(user, { residentId, referralType, targetId, reason, slipNote }, req) {
  const id = await withTransaction(async (client) => {
    const { rows: res } = await client.query(
      `SELECT rp.barangay_id FROM resident_profiles rp JOIN users u ON u.id = rp.user_id
        WHERE rp.user_id = $1 AND u.deleted_at IS NULL AND u.status = 'active'`,
      [residentId]
    );
    if (!res[0]) throw notFound('Resident not found');
    const scope = await staffBarangayScope(user);
    if (scope && !scope.includes(res[0].barangay_id)) throw notFound('Resident not found');

    const title = targetId ? await loadTarget(client, referralType, targetId) : null;
    if (targetId && APPLIED_SQL[referralType]) {
      const applied = await client.query(APPLIED_SQL[referralType], [residentId, targetId]);
      if (applied.rowCount) throw conflict('This resident has already applied to this opportunity');
    }
    if (targetId) {
      const dup = await client.query(
        `SELECT reference_no FROM referrals WHERE resident_id = $1 AND ${TARGET_COLUMN[referralType]} = $2 AND status = ANY($3)`,
        [residentId, targetId, REFERRAL.active]
      );
      if (dup.rowCount) throw conflict(`This resident already has an active referral to it (slip ${dup.rows[0].reference_no})`);
    }

    const ref = newReference();
    const { rows } = await client.query(
      `INSERT INTO referrals (resident_id, referred_by, referral_type, ${TARGET_COLUMN[referralType]}, reason, slip_note, reference_no)
       VALUES ($1, $2, $3, $4, $5, $6, $7) RETURNING id`,
      [residentId, user.id, referralType, targetId ?? null, reason, slipNote ?? null, ref]
    );
    const newId = rows[0].id;
    await audit({ actorId: user.id, action: 'referral.create', entityType: 'referral', entityId: newId, req,
      details: { referral_type: referralType, target_id: targetId ?? null, resident_id: residentId } }, client);
    await notifyUsers([residentId], {
      type: 'referral_new', title: 'You have a new referral',
      body: title
        ? `You were referred to "${title}" (${TYPE_LABELS[referralType].toLowerCase()}). Open the referral to see the slip and next steps.`
        : 'You were referred to a service office. Open the referral to see the slip and next steps.',
      link: `/app/my-referrals/${newId}`, data: { referral_id: newId },
    }, client);
    return newId;
  }).catch((err) => {
    if (err.code === '23505' && /referrals_active_/.test(err.constraint || '')) throw conflict('This resident already has an active referral to it');
    throw err;
  });
  return load(id);
}

async function listForStaff(user, { status, active, referralType, barangayId, q, mine, page, pageSize }) {
  const where = [];
  const params = [];
  const add = (sql, value) => {
    params.push(value);
    where.push(sql.replaceAll('?', `$${params.length}`));
  };
  if (!user.permissions.has('referrals.manage')) {
    const scope = await staffBarangayScope(user);
    if (scope !== null) {
      params.push(user.id, scope);
      where.push(`(r.referred_by = $${params.length - 1} OR rp.barangay_id = ANY($${params.length}::int[]))`);
    }
  }
  if (mine) add('r.referred_by = ?', user.id);
  if (referralType) add('r.referral_type = ?', referralType);
  if (barangayId) add('rp.barangay_id = ?', barangayId);
  if (q) {
    const like = `%${q.replace(/[%_\\]/g, '\\$&')}%`;
    add(`((rp.first_name || ' ' || rp.last_name) ILIKE ? OR r.reference_no ILIKE replace(upper(?), '-', ''))`, like);
  }
  const scoped = where.length ? where.join(' AND ') : 'true';
  // Counts per status within the same filters (except the status filter itself).
  const { rows: countRows } = await query(`SELECT r.status, count(*)::int AS n ${FROM} WHERE ${scoped} GROUP BY r.status`, params);
  const listWhere = [scoped];
  const listParams = [...params];
  if (status) {
    listParams.push(status);
    listWhere.push(`r.status = $${listParams.length}`);
  } else if (active !== undefined) {
    listParams.push(REFERRAL.active);
    listWhere.push(`${active ? '' : 'NOT '}r.status = ANY($${listParams.length})`);
  }
  listParams.push(pageSize, (page - 1) * pageSize);
  const { rows } = await query(
    `SELECT count(*) OVER () AS total, ${SUMMARY}, rp.first_name, rp.last_name, br.name AS barangay_name, rb.display_name AS referred_by_name
       ${FROM}
      WHERE ${listWhere.join(' AND ')}
      ORDER BY (r.status = ANY('{open,acknowledged,in_progress}')) DESC, r.created_at DESC
      LIMIT $${listParams.length - 1} OFFSET $${listParams.length}`,
    listParams
  );
  return {
    data: rows.map(({ total: _t, ...r }) => r), total: rows[0]?.total ?? 0, page, pageSize,
    counts: Object.fromEntries(countRows.map((c) => [c.status, c.n])),
  };
}

/** Staff detail, with the resident's contact details. Audit-logged (personal data access). */
async function getForStaff(user, id, req) {
  const r = await load(id);
  if (!r || !(await canStaffSee(user, r))) throw notFound('Referral not found');
  const { rows } = await query('SELECT email, phone FROM users WHERE id = $1', [r.resident_id]);
  await audit({ actorId: user.id, action: 'referral.view', entityType: 'referral', entityId: id, req });
  return { ...r, resident_email: rows[0]?.email ?? null, resident_phone: rows[0]?.phone ?? null };
}

async function changeStatus(user, id, { status, note }, req) {
  await withTransaction(async (client) => {
    const { rows } = await client.query('SELECT status, referred_by, resident_id, reference_no FROM referrals WHERE id = $1 FOR UPDATE', [id]);
    const r = rows[0];
    // Only PESO (referrals.manage) or the person who made the referral may change it.
    if (!r || !(user.permissions.has('referrals.manage') || r.referred_by === user.id)) throw notFound('Referral not found');
    if (!canTransition(REFERRAL.staff, r.status, status)) {
      throw unprocessable(`Cannot change a referral from "${STATUS_LABELS[r.status]}" to "${STATUS_LABELS[status]}"`);
    }
    const closing = REFERRAL.final.includes(status);
    await client.query(
      `UPDATE referrals SET status = $2::text,
              acknowledged_at = CASE WHEN $2::text = 'acknowledged' THEN now() ELSE acknowledged_at END,
              closed_at = CASE WHEN $3 THEN now() ELSE closed_at END,
              closed_by = CASE WHEN $3 THEN $4::uuid ELSE closed_by END,
              outcome_notes = CASE WHEN $3 THEN $5 ELSE outcome_notes END
        WHERE id = $1`,
      [id, status, closing, user.id, note ?? null]
    );
    await audit({ actorId: user.id, action: 'referral.status_change', entityType: 'referral', entityId: id, req,
      details: { from: r.status, to: status } }, client);
    if (closing) {
      await notifyUsers([r.resident_id], {
        type: 'referral_update', title: `Referral ${STATUS_LABELS[status].toLowerCase()}`,
        body: `Your referral (slip ${r.reference_no}) is now: ${STATUS_LABELS[status]}.${note ? ` Note: ${note}` : ''}`,
        link: `/app/my-referrals/${id}`, data: { referral_id: id, status },
      }, client);
    }
  });
  return load(id);
}

// ---------------------------------------------------------------- resident

async function listMine(userId, { status, page, pageSize }) {
  const params = [userId];
  let filter = '';
  if (status) {
    params.push(status);
    filter = `AND r.status = $${params.length}`;
  }
  params.push(pageSize, (page - 1) * pageSize);
  const { rows } = await query(
    `SELECT count(*) OVER () AS total, ${SUMMARY} ${FROM}
      WHERE r.resident_id = $1 ${filter}
      ORDER BY r.created_at DESC
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  return { data: rows.map(({ total: _t, ...r }) => r), total: rows[0]?.total ?? 0, page, pageSize };
}

async function getMine(user, id) {
  const r = await load(id);
  if (!r || r.resident_id !== user.id) throw notFound('Referral not found');
  return r;
}

async function acknowledge(user, id) {
  const { rowCount } = await query(
    `UPDATE referrals SET status = 'acknowledged', acknowledged_at = now() WHERE id = $1 AND resident_id = $2 AND status = 'open'`,
    [id, user.id]
  );
  if (!rowCount) {
    await getMine(user, id); // 404 if not theirs
    throw unprocessable('This referral was already acknowledged or is closed');
  }
  return getMine(user, id);
}

// ---------------------------------------------------------------- slip

/** Printable slip: the resident's name and barangay only (no address, birth date or contact details). */
async function getSlip(user, id, req) {
  const r = await load(id);
  if (!r) throw notFound('Referral not found');
  const own = r.resident_id === user.id;
  if (!own && !(await canStaffSee(user, r))) throw notFound('Referral not found');
  if (!own) await audit({ actorId: user.id, action: 'referral.slip_view', entityType: 'referral', entityId: id, req });
  return {
    id: r.id, reference_no: r.reference_no, status: r.status, status_label: STATUS_LABELS[r.status], valid: REFERRAL.active.includes(r.status),
    issued_at: r.created_at, referral_type: r.referral_type, type_label: TYPE_LABELS[r.referral_type],
    resident_name: fullName(r), barangay_name: r.barangay_name,
    target_title: r.target_title, target_org: r.target_org, target_address: r.target_address,
    office_hours: r.office_hours, office_contact: r.office_contact, target_deadline: r.target_deadline,
    slip_note: r.slip_note, referred_by_name: r.referred_by_name, referred_by_role: r.referred_by_role,
  };
}

/** Public check of a slip code by the receiving employer or office. Initials only, no personal details. */
async function verifyReference(ref) {
  const { rows } = await query(
    `SELECT r.reference_no, r.status, r.referral_type, r.created_at, rp.first_name, rp.last_name,
            COALESCE(v.title, tp.title, lp.title, sl.name) AS target_title,
            COALESCE(b.trade_name, b.name, pr.name, pv.name) AS target_org
       ${FROM} WHERE r.reference_no = $1`,
    [ref]
  );
  const r = rows[0];
  if (!r) throw notFound('No referral slip with this reference');
  return {
    reference_no: r.reference_no, valid: REFERRAL.active.includes(r.status), status_label: STATUS_LABELS[r.status],
    type_label: TYPE_LABELS[r.referral_type], issued_on: r.created_at, target_title: r.target_title, target_org: r.target_org,
    holder_initials: `${r.first_name[0]}. ${r.last_name[0]}.`.toUpperCase(),
  };
}

// ---------------------------------------------------------------- reminders

/**
 * One reminder for referrals still open or acknowledged after `referrals.reminder_days` (system setting, default 14):
 * the resident is asked to act on it, the referrer to follow up. Run by the server timer.
 */
async function sendReminders() {
  const { rows: s } = await query(`SELECT value FROM system_settings WHERE key = 'referrals.reminder_days'`);
  const days = Number(s[0]?.value);
  const after = Number.isInteger(days) && days >= 1 ? days : 14;
  return withTransaction(async (client) => {
    const { rows } = await client.query(
      `UPDATE referrals r SET reminder_sent_at = now()
         FROM referrals x
         LEFT JOIN job_vacancies v ON v.id = x.vacancy_id
         LEFT JOIN training_programs tp ON tp.id = x.training_program_id
         LEFT JOIN livelihood_programs lp ON lp.id = x.livelihood_program_id
         LEFT JOIN service_locations sl ON sl.id = x.service_location_id
        WHERE r.id = x.id AND r.status IN ('open', 'acknowledged') AND r.reminder_sent_at IS NULL
          AND r.created_at < now() - make_interval(days => $1)
        RETURNING r.id, r.resident_id, r.referred_by, r.reference_no, COALESCE(v.title, tp.title, lp.title, sl.name) AS title`,
      [after]
    );
    for (const r of rows) {
      const what = r.title ? `"${r.title}"` : 'a service office';
      await notifyUsers([r.resident_id], {
        type: 'referral_reminder', title: 'Reminder: your referral is still open',
        body: `You were referred to ${what} ${after} or more days ago. If you are still interested, apply or visit soon; if not, please tell PESO.`,
        link: `/app/my-referrals/${r.id}`, data: { referral_id: r.id },
      }, client);
      await notifyUsers([r.referred_by], {
        type: 'referral_reminder', title: 'Referral needs follow-up',
        body: `Referral ${r.reference_no} to ${what} has had no application for ${after} or more days. Consider following up or closing it.`,
        link: `/app/referrals/${r.id}`, data: { referral_id: r.id },
      }, client);
    }
    return rows.length;
  });
}

module.exports = {
  sendReminders, createReferral, listForStaff, getForStaff, changeStatus, listMine, getMine, acknowledge, getSlip, verifyReference,
  STATUS_LABELS, TYPE_LABELS,
};
