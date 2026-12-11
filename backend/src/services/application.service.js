'use strict';
const { query, withTransaction } = require('../db/pool');
const { audit } = require('./audit.service');
const { notifyUsers } = require('./notification.service');
const { PUBLIC_VISIBLE, isMemberOfVacancy } = require('./vacancy.service');
const { linkOnApply, syncOnApplicationStatus } = require('./referralLink.service');
const { JOB_APPLICATION, canTransition } = require('../utils/workflows');
const { notFound, forbidden, conflict, unprocessable } = require('../utils/errors');

const STATUS_LABELS = {
  submitted: 'Submitted', under_review: 'Under review', shortlisted: 'Shortlisted', interview: 'Interview / assessment',
  hired: 'Hired', not_selected: 'Not selected', withdrawn: 'Withdrawn',
};

async function recordHistory(client, applicationId, from, to, userId, note) {
  await client.query(
    `INSERT INTO application_status_history (application_type, application_id, from_status, to_status, changed_by, note)
     VALUES ('job', $1, $2, $3, $4, $5)`,
    [applicationId, from, to, userId, note ?? null]
  );
}

async function history(applicationId) {
  const { rows } = await query(
    `SELECT from_status, to_status, note, changed_at FROM application_status_history
      WHERE application_type = 'job' AND application_id = $1 ORDER BY changed_at, id`,
    [applicationId]
  );
  return rows;
}

// ---------------------------------------------------------------- resident

async function apply(user, vacancyId, { coverNote }) {
  const applicationId = await withTransaction(async (client) => {
    const { rows } = await client.query(
      `SELECT v.id, v.title, v.business_id FROM job_vacancies v JOIN businesses b ON b.id = v.business_id
        WHERE v.id = $1 AND ${PUBLIC_VISIBLE} FOR SHARE OF v`,
      [vacancyId]
    );
    const v = rows[0];
    if (!v) throw notFound('This vacancy is no longer accepting applications');
    const existing = await client.query('SELECT 1 FROM job_applications WHERE vacancy_id = $1 AND resident_id = $2', [vacancyId, user.id]);
    if (existing.rowCount) throw conflict('You have already applied to this vacancy');

    const { rows: created } = await client.query(
      `INSERT INTO job_applications (vacancy_id, resident_id, cover_note) VALUES ($1, $2, $3) RETURNING id`,
      [vacancyId, user.id, coverNote ?? null]
    );
    const id = created[0].id;
    await recordHistory(client, id, null, 'submitted', user.id, null);
    await linkOnApply(client, 'job', { residentId: user.id, targetId: vacancyId, applicationId: id, title: v.title });
    const { rows: members } = await client.query('SELECT user_id FROM employer_members WHERE business_id = $1', [v.business_id]);
    await notifyUsers(members.map((m) => m.user_id), {
      type: 'new_application', title: 'New applicant',
      body: `Someone applied for "${v.title}".`, link: `/app/vacancies/${vacancyId}/applicants`,
      data: { vacancy_id: vacancyId, application_id: id },
    }, client);
    return id;
  });
  return getApplication(user, applicationId);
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
            v.id AS vacancy_id, v.title, v.application_deadline, v.status AS vacancy_status,
            COALESCE(b.trade_name, b.name) AS business_name
       FROM job_applications a
       JOIN job_vacancies v ON v.id = a.vacancy_id
       JOIN businesses b ON b.id = v.business_id
      WHERE a.resident_id = $1 ${filter}
      ORDER BY a.updated_at DESC
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  return { data: rows.map(({ total: _t, ...r }) => r), total: rows[0]?.total ?? 0, page, pageSize };
}

/** The applicant or a member of the hiring business may view an application. */
async function getApplication(user, applicationId) {
  const { rows } = await query(
    `SELECT a.id, a.status, a.cover_note, a.submitted_at, a.updated_at, a.resident_id,
            v.id AS vacancy_id, v.title, COALESCE(b.trade_name, b.name) AS business_name
       FROM job_applications a JOIN job_vacancies v ON v.id = a.vacancy_id JOIN businesses b ON b.id = v.business_id
      WHERE a.id = $1`,
    [applicationId]
  );
  const a = rows[0];
  if (!a) throw notFound('Application not found');
  const allowed = a.resident_id === user.id || (await isMemberOfVacancy(user.id, a.vacancy_id));
  if (!allowed) throw notFound('Application not found');
  return { ...a, history: await history(applicationId) };
}

async function withdraw(user, applicationId) {
  await withTransaction(async (client) => {
    const { rows } = await client.query(
      `SELECT a.status, v.title, v.business_id FROM job_applications a JOIN job_vacancies v ON v.id = a.vacancy_id
        WHERE a.id = $1 AND a.resident_id = $2 FOR UPDATE OF a`,
      [applicationId, user.id]
    );
    const a = rows[0];
    if (!a) throw notFound('Application not found');
    if (!JOB_APPLICATION.withdrawableFrom.includes(a.status)) throw unprocessable('This application can no longer be withdrawn');
    await client.query(`UPDATE job_applications SET status = 'withdrawn' WHERE id = $1`, [applicationId]);
    await recordHistory(client, applicationId, a.status, 'withdrawn', user.id, null);
    await syncOnApplicationStatus(client, 'job', { applicationId, status: 'withdrawn', statusLabel: STATUS_LABELS.withdrawn, title: a.title });
    const { rows: members } = await client.query('SELECT user_id FROM employer_members WHERE business_id = $1', [a.business_id]);
    await notifyUsers(members.map((m) => m.user_id), {
      type: 'application_status', title: 'Application withdrawn', body: `An applicant withdrew from "${a.title}".`,
      link: '/app/vacancies',
    }, client);
  });
  return getApplication(user, applicationId);
}

// ---------------------------------------------------------------- employer

async function listForVacancy(user, vacancyId, { status, page, pageSize }) {
  if (!(await isMemberOfVacancy(user.id, vacancyId))) throw notFound('Vacancy not found');
  const params = [vacancyId];
  let filter = '';
  if (status) {
    params.push(status);
    filter = `AND a.status = $${params.length}`;
  }
  params.push(pageSize, (page - 1) * pageSize);
  // Contact details and profile summary only when the resident allows sharing with employers they apply to.
  const { rows } = await query(
    `SELECT count(*) OVER () AS total, a.id, a.status, a.cover_note, a.submitted_at, a.updated_at, (a.referral_id IS NOT NULL) AS referred,
            rp.first_name, rp.last_name, br.name AS barangay_name, rp.share_profile_with_employers AS profile_shared,
            CASE WHEN rp.share_profile_with_employers THEN u.email END AS email,
            CASE WHEN rp.share_profile_with_employers THEN u.phone END AS phone,
            CASE WHEN rp.share_profile_with_employers THEN rp.headline END AS headline,
            CASE WHEN rp.share_profile_with_employers THEN el.name END AS education_level_name
       FROM job_applications a
       JOIN resident_profiles rp ON rp.user_id = a.resident_id
       JOIN users u ON u.id = a.resident_id
       LEFT JOIN barangays br ON br.id = rp.barangay_id
       LEFT JOIN education_levels el ON el.id = rp.education_level_id
      WHERE a.vacancy_id = $1 ${filter}
      ORDER BY (a.status = 'submitted') DESC, a.submitted_at ASC
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params
  );
  return { data: rows.map(({ total: _t, ...r }) => r), total: rows[0]?.total ?? 0, page, pageSize };
}

async function changeStatus(user, applicationId, { status, note }, req) {
  await withTransaction(async (client) => {
    const { rows } = await client.query(
      `SELECT a.status, a.resident_id, a.vacancy_id, v.title, v.business_id
         FROM job_applications a JOIN job_vacancies v ON v.id = a.vacancy_id
        WHERE a.id = $1 FOR UPDATE OF a`,
      [applicationId]
    );
    const a = rows[0];
    if (!a || !(await isMemberOfVacancy(user.id, a.vacancy_id, client))) throw notFound('Application not found');
    if (!canTransition(JOB_APPLICATION.employer, a.status, status)) {
      throw unprocessable(`Cannot change an application from "${STATUS_LABELS[a.status]}" to "${STATUS_LABELS[status]}"`);
    }
    await client.query('UPDATE job_applications SET status = $2 WHERE id = $1', [applicationId, status]);
    await recordHistory(client, applicationId, a.status, status, user.id, note);
    await syncOnApplicationStatus(client, 'job', { applicationId, status, statusLabel: STATUS_LABELS[status], title: a.title });
    if (status === 'hired') {
      // Employer-reported placement; pending until PESO confirms it.
      await client.query(
        `INSERT INTO employment_outcomes (resident_id, outcome_type, job_application_id, business_id, position_title, start_date, reported_by, referral_id)
         VALUES ($1, 'hired', $2, $3, $4, NULL, $5, (SELECT referral_id FROM job_applications WHERE id = $2))`,
        [a.resident_id, applicationId, a.business_id, a.title, user.id]
      );
    }
    await audit({ actorId: user.id, action: 'application.status_change', entityType: 'job_application', entityId: applicationId, req,
      details: { from: a.status, to: status } }, client);
    await notifyUsers([a.resident_id], {
      type: 'application_status',
      title: `Application update: ${STATUS_LABELS[status]}`,
      body: `Your application for "${a.title}" is now: ${STATUS_LABELS[status]}.${note ? ` Note from employer: ${note}` : ''}`,
      link: `/app/applications/${applicationId}`,
      data: { application_id: applicationId, status },
    }, client);
  });
  return getApplication(user, applicationId);
}

/** Applicant profile for the hiring employer, only if the resident allows sharing. Excludes sensitive fields. */
async function applicantProfile(user, applicationId, req) {
  const { rows } = await query(
    `SELECT a.resident_id, a.vacancy_id, rp.share_profile_with_employers FROM job_applications a
       JOIN resident_profiles rp ON rp.user_id = a.resident_id WHERE a.id = $1`,
    [applicationId]
  );
  const a = rows[0];
  if (!a || !(await isMemberOfVacancy(user.id, a.vacancy_id))) throw notFound('Application not found');
  if (!a.share_profile_with_employers) throw forbidden('This applicant chose not to share their full profile with employers');

  const { getOwnProfile } = require('./resident.service');
  const full = await getOwnProfile(a.resident_id);
  const {
    birth_date: _b, sex: _s, street_address: _a, data_origin: _o,
    staff_managed: _m, privacy_consent_method: _c, assisted_by_user_id: _ai, assisted_by_name: _an, ...profile
  } = full.profile;
  await audit({ actorId: user.id, action: 'application.applicant_view', entityType: 'job_application', entityId: applicationId, req });
  return {
    profile,
    skills: full.skills,
    education: full.education,
    experience: full.experience,
    // Employers see the certificate and its verification status, never the uploaded copy or its file name.
    certifications: full.certifications.map(({ file_id: _f, file_name: _n, file_type: _t, ...c }) => c),
    experienceMonthsTotal: full.experienceMonthsTotal,
  };
}

module.exports = { apply, listMine, getApplication, withdraw, listForVacancy, changeStatus, applicantProfile, STATUS_LABELS };
